-- Keep historical plans and the original aggregate tables. New actions use the single case RPC.
ALTER TABLE public.bgm_cases
  ADD COLUMN frozen boolean NOT NULL DEFAULT false,
  ADD COLUMN stopped boolean NOT NULL DEFAULT false,
  ADD COLUMN stop_reason text NOT NULL DEFAULT '',
  ADD COLUMN catalog_measure_id uuid REFERENCES public.measures(id) ON DELETE SET NULL;
ALTER TABLE public.bgm_case_surveys DROP CONSTRAINT bgm_case_surveys_case_id_fkey,
  ADD CONSTRAINT bgm_case_surveys_case_id_fkey FOREIGN KEY(case_id) REFERENCES public.bgm_cases(id) ON DELETE CASCADE;
ALTER TABLE public.bgm_case_invites DROP CONSTRAINT bgm_case_invites_survey_id_fkey,
  ADD CONSTRAINT bgm_case_invites_survey_id_fkey FOREIGN KEY(survey_id) REFERENCES public.bgm_case_surveys(id) ON DELETE CASCADE;
ALTER TABLE public.bgm_case_tallies DROP CONSTRAINT bgm_case_tallies_survey_id_fkey,
  ADD CONSTRAINT bgm_case_tallies_survey_id_fkey FOREIGN KEY(survey_id) REFERENCES public.bgm_case_surveys(id) ON DELETE CASCADE;
ALTER TABLE public.bgm_case_ideas DROP CONSTRAINT bgm_case_ideas_survey_id_fkey,
  ADD CONSTRAINT bgm_case_ideas_survey_id_fkey FOREIGN KEY(survey_id) REFERENCES public.bgm_case_surveys(id) ON DELETE CASCADE;

ALTER TABLE public.measure_assignments ADD COLUMN unified_budget numeric CHECK (unified_budget>=0),
  ADD COLUMN unified_message text NOT NULL DEFAULT '',
  ADD COLUMN unified_stop_reason text NOT NULL DEFAULT '',
  ADD COLUMN unified_checkpoints date[] NOT NULL DEFAULT '{}';

CREATE FUNCTION public.bgm_legacy_plan(a public.measure_assignments, m public.measures, private_fields boolean)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT jsonb_build_object('title',m.title,'measure',m.id,
    'start',coalesce(a.start_date,(a.created_at AT TIME ZONE 'Europe/Zurich')::date),
    'end',greatest(coalesce(a.start_date,(a.created_at AT TIME ZONE 'Europe/Zurich')::date),
      coalesce(a.end_date,a.follow_up_date,a.start_date,(a.created_at AT TIME ZONE 'Europe/Zurich')::date)),
    'steps',CASE WHEN btrim(a.custom_steps)<>'' THEN
      ARRAY(SELECT btrim(q) FROM regexp_split_to_table(a.custom_steps,E'\n') q WHERE btrim(q)<>'')
      ELSE ARRAY(SELECT jsonb_array_elements_text(coalesce(m.design->'steps','[]'::jsonb))) END,
    'budget',CASE WHEN private_fields THEN coalesce(a.unified_budget,a.hours*a.hourly_rate+a.external_cost+a.recurring_cost*a.months) ELSE 0 END,
    'message',CASE WHEN private_fields THEN a.unified_message ELSE '' END)
$$;
REVOKE ALL ON FUNCTION public.bgm_legacy_plan(public.measure_assignments,public.measures,boolean) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.bgm_close_legacy_surveys(plan_id uuid) RETURNS void
LANGUAGE sql SET search_path = public, pg_temp AS $$
  UPDATE public.inapp_surveys SET closed_at=now() WHERE assignment_id=plan_id AND closed_at IS NULL;
  UPDATE public.measure_polls SET cancelled_at=now() WHERE assignment_id=plan_id AND cancelled_at IS NULL;
  UPDATE public.measure_idea_surveys SET closed=true WHERE plan=plan_id AND NOT closed;
$$;
REVOKE ALL ON FUNCTION public.bgm_close_legacy_surveys(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.bgm_case(action text, payload jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  role_name text := public.current_role_name();
  my_team text := (SELECT u.team FROM public.app_users u WHERE u.id=auth.uid());
  day date := timezone('Europe/Zurich', now())::date;
  minimum int := greatest(5,(SELECT min_group_size FROM public.settings WHERE id=1));
  c public.bgm_cases;
  s public.bgm_case_surveys;
  base public.bgm_case_surveys;
  v jsonb := payload->'value';
  qs text[];
  opts text[];
  participants uuid[];
  scores int[];
  steps text[];
  idx int;
  start_on date;
  end_on date;
  deadline date;
  idea_text text;
  target_id uuid;
  legacy public.measure_assignments;
  legacy_plan jsonb;
  legacy_title text;
  legacy_category text;
  valid_end date;
  new_budget numeric;
  reason text;
  previous_plan jsonb;
BEGIN
  IF action='list' THEN
    RETURN coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id',x.id,'key',CASE WHEN role_name='hr' OR (role_name='geschaeftsleitung' AND x.source_key LIKE 'signal:%') THEN x.source_key ELSE '' END,
        'category',CASE WHEN role_name='hr' THEN x.category ELSE '' END,
        'measureId',CASE WHEN role_name='hr' THEN x.catalog_measure_id END,
        'title',x.title,'team',x.team,'problem',CASE WHEN role_name='hr' THEN x.problem ELSE '' END,
        'version',x.version,'decision',CASE WHEN role_name='hr' THEN x.decision END,
        'plan',CASE WHEN role_name='hr' THEN x.plan ELSE x.plan-'budget'-'message' END,
        'groups',CASE WHEN role_name='hr' THEN x.groups END,
        'ideaSteps',CASE WHEN role_name='hr' THEN x.idea_steps END,
        'finished',x.finished,'frozen',x.frozen,'stopped',x.stopped,
        'stop_reason',CASE WHEN role_name='hr' THEN x.stop_reason END,
        'legacyReviews',CASE WHEN role_name='hr' AND x.source_key='legacy:'||x.id::text THEN
          (SELECT jsonb_agg(to_jsonb(r) ORDER BY r.due_on DESC) FROM public.measure_reviews r WHERE r.assignment_id=x.id AND r.evaluated_at IS NOT NULL) END,'checked',x.checked,'checkpoints',x.checkpoints,
        'surveys',coalesce((
          SELECT jsonb_object_agg(f.kind,jsonb_build_object(
            'id',f.id,'title',x.title,'kind',f.kind,'questions',f.questions,'options',f.options,'closes_on',f.closes_on,
            'closed',status.closed,'comparable',f.comparable,
            'count',CASE WHEN status.closed AND t.responses>=minimum OR NOT status.closed AND role_name='hr' THEN t.responses END,
            'invited',CASE WHEN role_name='hr' THEN (SELECT count(*) FROM public.bgm_case_invites i WHERE i.survey_id=f.id) ELSE 0 END,
            'hits',CASE WHEN status.closed AND t.responses>=minimum THEN t.hits END,
            'ideas',CASE WHEN role_name='hr' AND f.kind='clarify' AND status.closed AND t.responses>=minimum
              THEN (SELECT jsonb_agg(it.idea ORDER BY it.idea COLLATE "C") FROM public.bgm_case_ideas it WHERE it.survey_id=f.id) END
          ))
          FROM public.bgm_case_surveys f JOIN public.bgm_case_tallies t ON t.survey_id=f.id
          CROSS JOIN LATERAL (SELECT f.closed OR f.closes_on<day AS closed) status
          WHERE f.case_id=x.id AND (role_name<>'fuehrung' OR f.scope_team=my_team)
        ),'{}'::jsonb)
      ) ORDER BY x.created_at DESC)
      FROM public.bgm_cases x WHERE role_name='hr'
        OR role_name='geschaeftsleitung'
        OR (role_name='fuehrung' AND x.plan IS NOT NULL AND x.team=my_team)
    ),'[]'::jsonb) || coalesce((
      SELECT jsonb_agg(jsonb_build_object('id',a.id,'key','','title',m.title,'category',m.category,
        'measureId',CASE WHEN role_name='hr' AND m.id<>'76370000-0000-4000-8000-000000000014' THEN m.id END,
        'problem',CASE WHEN role_name='hr' THEN a.goal ELSE '' END,'team',a.assigned_team,
        'version',a.version,'legacy',true,'legacyStatus',a.status::text,'finished',a.status IN ('abgeschlossen','gestoppt'),
        'frozen',a.status='eingefroren','stopped',a.status='gestoppt','surveys','{}'::jsonb,
        'stop_reason',CASE WHEN role_name='hr' AND a.status='gestoppt' THEN coalesce(nullif(a.unified_stop_reason,''),(
          SELECT h.reason FROM public.measure_history h WHERE h.assignment_id=a.id AND h.details->'status'->>'nachher'='gestoppt'
          ORDER BY h.occurred_at DESC LIMIT 1)) END,
        'legacyReviews',CASE WHEN role_name='hr' THEN (SELECT jsonb_agg(to_jsonb(r) ORDER BY r.due_on DESC)
          FROM public.measure_reviews r WHERE r.assignment_id=a.id AND r.evaluated_at IS NOT NULL) END,
        'checkpoints',a.unified_checkpoints,
        'plan',CASE WHEN a.status<>'vorgemerkt' AND a.measure_id<>'76370000-0000-4000-8000-000000000014'
          THEN public.bgm_legacy_plan(a,m,role_name='hr') END,
        'checked',ARRAY(SELECT b.step_index FROM public.bgm_legacy_checks b
          WHERE b.plan=a.id AND (public.bgm_legacy_plan(a,m,false)->'steps'->>b.step_index)=b.step_label)
      ) ORDER BY a.created_at DESC)
      FROM public.measure_assignments a JOIN public.measures m ON m.id=a.measure_id
      WHERE NOT EXISTS(SELECT 1 FROM public.bgm_cases x WHERE x.id=a.id)
        AND (role_name IN ('hr','geschaeftsleitung') OR (role_name='fuehrung' AND a.assigned_team=my_team
          AND a.status<>'vorgemerkt' AND a.measure_id<>'76370000-0000-4000-8000-000000000014'))
    ),'[]'::jsonb);
  END IF;

  IF action IN ('inbox','portal','answer') THEN
    IF role_name IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Nur für Mitarbeitende.' USING ERRCODE='42501'; END IF;
    IF action='portal' THEN
      RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'title',x.plan->>'title','team',x.team,
        'start',x.plan->>'start','end',x.plan->>'end','message',x.plan->>'message','finished',x.finished))
        FROM public.bgm_cases x WHERE x.plan IS NOT NULL AND NOT x.frozen AND NOT x.stopped
        AND lower(btrim(x.team)) IN (lower(btrim(my_team)),'gesamtbetrieb','alle bereiche')),'[]'::jsonb) ||
      coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'title',m.title,'team',a.assigned_team,
        'start',p.plan->>'start','end',p.plan->>'end','message',a.unified_message,'finished',a.status='abgeschlossen'))
        FROM public.measure_assignments a JOIN public.measures m ON m.id=a.measure_id
        CROSS JOIN LATERAL (SELECT public.bgm_legacy_plan(a,m,false) AS plan) p
        WHERE a.status IN ('zugewiesen','laufend','abgeschlossen') AND a.measure_id<>'76370000-0000-4000-8000-000000000014'
        AND lower(btrim(a.assigned_team)) IN (lower(btrim(my_team)),'gesamtbetrieb','alle bereiche')
        AND NOT EXISTS(SELECT 1 FROM public.bgm_cases x WHERE x.id=a.id)),'[]'::jsonb);
    END IF;
    IF action='inbox' THEN
      RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'title',x.title,'problem',x.problem,
        'questions',f.questions,'options',f.options,'kind',f.kind,'closes_on',f.closes_on) ORDER BY f.closes_on)
        FROM public.bgm_case_surveys f JOIN public.bgm_cases x ON x.id=f.case_id
        JOIN public.bgm_case_invites i ON i.survey_id=f.id
        WHERE i.person=auth.uid() AND NOT x.frozen AND NOT x.stopped AND NOT i.answered AND NOT f.closed AND f.closes_on>=day),'[]'::jsonb);
    END IF;
    -- Use the same lock order as case controls to serialize replies, stops and deletes.
    SELECT x.* INTO c FROM public.bgm_cases x JOIN public.bgm_case_surveys f ON f.case_id=x.id
      WHERE f.id=(payload->>'id')::uuid FOR UPDATE OF x;
    IF NOT FOUND OR c.frozen OR c.stopped THEN RAISE EXCEPTION 'Die Befragung ist derzeit nicht offen.'; END IF;
    SELECT * INTO s FROM public.bgm_case_surveys f WHERE f.id=(payload->>'id')::uuid FOR UPDATE;
    IF NOT FOUND OR s.closed OR s.closes_on<day THEN RAISE EXCEPTION 'Die Befragung ist beendet.'; END IF;
    UPDATE public.bgm_case_invites SET answered=true WHERE survey_id=s.id AND person=auth.uid() AND NOT answered;
    IF NOT FOUND THEN RAISE EXCEPTION 'Keine offene Einladung für diese Befragung.' USING ERRCODE='42501'; END IF;
    scores := ARRAY(SELECT value::int FROM jsonb_array_elements_text(payload->'scores') WITH ORDINALITY e(value,n) ORDER BY n);
    IF cardinality(scores)<>cardinality(s.questions) OR EXISTS(SELECT 1 FROM unnest(scores) n WHERE n IS NULL OR n<1 OR n>coalesce(cardinality(s.options),5))
      THEN RAISE EXCEPTION 'Bitte beantworte alle Fragen.'; END IF;
    idea_text := btrim(coalesce(payload->>'idea',''));
    IF length(idea_text)>800 OR idea_text ~* '([[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}|(\+41|0041|0)[[:space:][:digit:]./-]{8,})'
      THEN RAISE EXCEPTION 'Bitte entferne personenbezogene Angaben aus deinem Vorschlag.'; END IF;
    UPDATE public.bgm_case_tallies t SET responses=t.responses+1,
      hits=ARRAY(SELECT t.hits[n]+CASE WHEN s.kind='vote' THEN (scores[1]=n)::int ELSE (scores[n]>=4)::int END
        FROM generate_subscripts(t.hits,1) n ORDER BY n) WHERE survey_id=s.id;
    IF s.kind='clarify' AND idea_text<>'' THEN
      INSERT INTO public.bgm_case_ideas VALUES(s.id,idea_text) ON CONFLICT DO NOTHING;
    END IF;
    RETURN 'null'::jsonb;
  END IF;

  IF role_name IS DISTINCT FROM 'hr' AND NOT (role_name IS NOT DISTINCT FROM 'fuehrung' AND action='check')
    THEN RAISE EXCEPTION 'Diese Aktion ist HR vorbehalten.' USING ERRCODE='42501'; END IF;

  IF action='launch' THEN
    IF coalesce(length(btrim(payload->>'title')),0) NOT BETWEEN 1 AND 180
      OR coalesce(length(btrim(payload->>'problem')),0) NOT BETWEEN 1 AND 600
      OR coalesce(length(payload->>'key'),0) NOT BETWEEN 1 AND 400
      OR nullif(payload->>'team','') IS NULL OR nullif(payload->>'category','') IS NULL
      THEN RAISE EXCEPTION 'Bitte Thema, Problem und Bereich angeben.'; END IF;
    INSERT INTO public.bgm_cases(source_key,title,problem,category,team,catalog_measure_id)
    VALUES(payload->>'key',btrim(payload->>'title'),btrim(payload->>'problem'),payload->>'category',payload->>'team',nullif(payload->>'measureId','')::uuid)
    ON CONFLICT(source_key) WHERE NOT finished DO NOTHING RETURNING id INTO target_id;
    IF NOT FOUND THEN
      RETURN to_jsonb((SELECT id FROM public.bgm_cases WHERE source_key=payload->>'key' AND NOT finished));
    END IF;
    participants := ARRAY(SELECT DISTINCT value::uuid FROM jsonb_array_elements_text(payload->'people'));
    IF cardinality(participants)=0 THEN RETURN to_jsonb(target_id); END IF;
    IF EXISTS(SELECT 1 FROM unnest(participants) person WHERE NOT EXISTS(
        SELECT 1 FROM public.app_users u WHERE u.id=person AND u.role='mitarbeitend'))
      THEN RAISE EXCEPTION 'Bitte gültige Mitarbeitende auswählen.'; END IF;
    qs := ARRAY(SELECT btrim(value) FROM jsonb_array_elements_text(payload->'questions') WITH ORDINALITY q(value,n) ORDER BY n);
    deadline := (payload->>'closes_on')::date;
    IF cardinality(qs)<>3 OR EXISTS(SELECT 1 FROM unnest(qs) q WHERE q IS NULL OR length(q) NOT BETWEEN 5 AND 250)
       OR deadline IS NULL OR NOT isfinite(deadline) OR deadline<day THEN RAISE EXCEPTION 'Bitte drei Aussagen und eine gültige Frist angeben.'; END IF;
    INSERT INTO public.bgm_case_surveys(case_id,kind,questions,closes_on) VALUES(target_id,'clarify',qs,deadline) RETURNING * INTO s;
    INSERT INTO public.bgm_case_invites(survey_id,person,invited_team)
      SELECT s.id,u.id,coalesce(u.team,'') FROM public.app_users u WHERE u.id=ANY(participants);
    UPDATE public.bgm_case_surveys SET scope_team=(SELECT CASE WHEN count(DISTINCT invited_team)=1 THEN min(invited_team) END
      FROM public.bgm_case_invites WHERE survey_id=s.id) WHERE id=s.id;
    INSERT INTO public.bgm_case_tallies(survey_id,hits) VALUES(s.id,ARRAY[0,0,0]);
    RETURN to_jsonb(target_id);
  END IF;

  SELECT * INTO c FROM public.bgm_cases x WHERE x.id=(payload->>'id')::uuid FOR UPDATE;
  IF action IN ('schedule','stop') THEN
    IF action='schedule' THEN
      start_on := (v->>'start')::date;
      end_on := (v->>'end')::date;
      new_budget := (v->>'budget')::numeric;
      IF start_on IS NULL OR end_on IS NULL OR NOT isfinite(start_on) OR NOT isfinite(end_on) OR
        end_on<start_on OR end_on-start_on>3650 OR coalesce(new_budget,-1) NOT BETWEEN 0 AND 999999999
        THEN RAISE EXCEPTION 'Bitte Termine und Budget prüfen.'; END IF;
    ELSE
      reason := btrim(v#>>'{}');
      IF jsonb_typeof(v) IS DISTINCT FROM 'string' OR coalesce(length(reason),0) NOT BETWEEN 1 AND 600
        THEN RAISE EXCEPTION 'Bitte eine kurze Begründung angeben.'; END IF;
    END IF;
  END IF;
  IF c.id IS NULL THEN
    SELECT * INTO legacy FROM public.measure_assignments a WHERE a.id=(payload->>'id')::uuid
      AND (role_name='hr' OR a.assigned_team=my_team) FOR UPDATE;
    IF NOT FOUND OR legacy.version IS DISTINCT FROM (payload->>'version')::int
      THEN RAISE EXCEPTION 'Diese Massnahme ist nicht verfügbar oder wurde geändert.' USING ERRCODE='42501'; END IF;
    SELECT m.title,m.category,CASE WHEN legacy.status<>'vorgemerkt' AND legacy.measure_id<>'76370000-0000-4000-8000-000000000014'
      THEN public.bgm_legacy_plan(legacy,m,true) END INTO legacy_title,legacy_category,legacy_plan
      FROM public.measures m WHERE m.id=legacy.measure_id;
    IF action='delete' THEN PERFORM public.delete_measure_plan(legacy.id,''); RETURN 'null'::jsonb; END IF;
    IF legacy.status IN ('abgeschlossen','gestoppt') OR (legacy.status='eingefroren' AND action NOT IN ('freeze','schedule','stop'))
      THEN RAISE EXCEPTION 'Diese Massnahme kann derzeit nicht bearbeitet werden.'; END IF;
    IF (action='decision' AND legacy_plan IS NULL) OR (action='impact' AND legacy_plan IS NOT NULL) THEN
      INSERT INTO public.bgm_cases(id,source_key,title,problem,category,team,version,plan,checked,checkpoints,created_at,catalog_measure_id)
      VALUES(legacy.id,'legacy:'||legacy.id,legacy_title,legacy.goal,legacy_category,legacy.assigned_team,legacy.version,legacy_plan,
        ARRAY(SELECT b.step_index FROM public.bgm_legacy_checks b WHERE b.plan=legacy.id AND (legacy_plan->'steps'->>b.step_index)=b.step_label),
        legacy.unified_checkpoints,legacy.created_at,nullif(legacy.measure_id,'76370000-0000-4000-8000-000000000014')) RETURNING * INTO c;
      UPDATE public.measure_assignments SET version=version+1 WHERE id=legacy.id;
    ELSE
      CASE action
      WHEN 'check' THEN
        idx := (v#>>'{}')::int;
        idea_text := legacy_plan->'steps'->>idx;
        IF idx IS NULL OR idx<0 OR idea_text IS NULL THEN RAISE EXCEPTION 'Umsetzungsschritt fehlt.'; END IF;
        DELETE FROM public.bgm_legacy_checks b WHERE b.plan=legacy.id AND b.step_index=idx AND b.step_label=idea_text;
        IF NOT FOUND THEN
          INSERT INTO public.bgm_legacy_checks VALUES(legacy.id,idx,idea_text)
          ON CONFLICT(plan,step_index) DO UPDATE SET step_label=excluded.step_label;
        END IF;
      WHEN 'freeze' THEN
        IF legacy_plan IS NULL OR jsonb_typeof(v) IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Eine geplante Massnahme ist erforderlich.'; END IF;
        UPDATE public.measure_assignments SET status=
          CASE WHEN v::boolean THEN 'eingefroren' WHEN (legacy_plan->>'start')::date<=day THEN 'laufend' ELSE 'zugewiesen' END WHERE id=legacy.id;
      WHEN 'schedule' THEN
        IF legacy_plan IS NULL THEN RAISE EXCEPTION 'Eine geplante Massnahme ist erforderlich.'; END IF;
        UPDATE public.measure_assignments SET start_date=start_on,end_date=end_on,unified_budget=new_budget,
          status=CASE WHEN legacy.status='eingefroren' THEN 'eingefroren' WHEN start_on<=day THEN 'laufend' ELSE 'zugewiesen' END WHERE id=legacy.id;
      WHEN 'stop' THEN
        UPDATE public.measure_assignments SET status='gestoppt',unified_stop_reason=reason WHERE id=legacy.id;
        PERFORM public.bgm_close_legacy_surveys(legacy.id);
      WHEN 'finish' THEN
        IF legacy_plan IS NULL OR (legacy_plan->>'end')::date>day THEN RAISE EXCEPTION 'Der Abschlusstermin ist noch nicht erreicht.'; END IF;
        UPDATE public.measure_assignments SET status='abgeschlossen' WHERE id=legacy.id;
      WHEN 'message' THEN
        IF legacy_plan IS NULL OR jsonb_typeof(v) IS DISTINCT FROM 'string' OR length(v#>>'{}')>1000 THEN RAISE EXCEPTION 'Ungültige Rückmeldung.'; END IF;
        UPDATE public.measure_assignments SET unified_message=v#>>'{}' WHERE id=legacy.id;
      WHEN 'checkpoint' THEN
        deadline:=(v#>>'{}')::date;
        start_on:=(legacy_plan->>'start')::date;
        valid_end:=(legacy_plan->>'end')::date;
        IF legacy_plan IS NULL OR deadline IS NULL OR NOT isfinite(deadline) OR deadline>day OR deadline>=valid_end OR
          deadline<=start_on OR valid_end-start_on<55 OR (deadline-start_on)%28<>0 THEN RAISE EXCEPTION 'Kein gültiger Prüftermin.'; END IF;
        UPDATE public.measure_assignments SET unified_checkpoints=array_append(unified_checkpoints,deadline)
          WHERE id=legacy.id AND NOT deadline=ANY(unified_checkpoints);
      ELSE RAISE EXCEPTION 'Unbekannte Aktion.';
      END CASE;
      UPDATE public.measure_assignments SET version=version+1 WHERE id=legacy.id;
      IF action<>'check' THEN
        INSERT INTO public.audit_log(actor,action,target,detail) VALUES(auth.uid(),'bgm_case_'||action,legacy.id::text,coalesce(reason,''));
      END IF;
      RETURN 'null'::jsonb;
    END IF;
  END IF;
  IF role_name='fuehrung' AND (c.team IS DISTINCT FROM my_team OR c.plan IS NULL)
    THEN RAISE EXCEPTION 'Dieses Thema ist nicht verfügbar.' USING ERRCODE='42501'; END IF;
  IF c.version IS DISTINCT FROM (payload->>'version')::int
    THEN RAISE EXCEPTION 'Das Thema wurde inzwischen geändert. Bitte lade es erneut.'; END IF;
  IF action='delete' THEN
    IF c.source_key='legacy:'||c.id::text AND EXISTS(SELECT 1 FROM public.measure_assignments a WHERE a.id=c.id)
      THEN PERFORM public.delete_measure_plan(c.id,''); END IF;
    DELETE FROM public.bgm_cases WHERE id=c.id;
    INSERT INTO public.audit_log(actor,action,target,detail) VALUES(auth.uid(),'bgm_case_delete',c.id::text,NULL);
    RETURN 'null'::jsonb;
  END IF;
  IF c.finished OR (c.frozen AND action NOT IN ('freeze','schedule','stop'))
    THEN RAISE EXCEPTION 'Dieses Thema kann derzeit nicht bearbeitet werden.'; END IF;
  SELECT * INTO base FROM public.bgm_case_surveys WHERE case_id=c.id AND kind='clarify';
  IF action<>'schedule' THEN
    start_on := (c.plan->>'start')::date;
    end_on := (c.plan->>'end')::date;
  END IF;

  CASE action
  WHEN 'freeze' THEN
    IF c.plan IS NULL OR jsonb_typeof(v) IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Eine geplante Massnahme ist erforderlich.'; END IF;
    UPDATE public.bgm_cases SET frozen=v::boolean WHERE id=c.id;
  WHEN 'schedule' THEN
    IF c.plan IS NULL THEN RAISE EXCEPTION 'Eine geplante Massnahme ist erforderlich.'; END IF;
    previous_plan:=c.plan;
    UPDATE public.bgm_cases SET plan=plan||jsonb_build_object('start',start_on,'end',end_on,'budget',new_budget) WHERE id=c.id;
  WHEN 'stop' THEN
    UPDATE public.bgm_cases SET finished=true,stopped=true,frozen=false,stop_reason=reason WHERE id=c.id;
    UPDATE public.bgm_case_surveys SET closed=true WHERE case_id=c.id;
    IF c.source_key='legacy:'||c.id::text THEN PERFORM public.bgm_close_legacy_surveys(c.id); END IF;
  WHEN 'close' THEN
    UPDATE public.bgm_case_surveys SET closed=true WHERE case_id=c.id AND kind=v#>>'{}';
    IF NOT FOUND THEN RAISE EXCEPTION 'Befragung fehlt.'; END IF;
  WHEN 'groups' THEN
    IF jsonb_typeof(v) IS DISTINCT FROM 'object' OR length(v::text)>20000 OR base.id IS NULL
      OR NOT (base.closed OR base.closes_on<day) THEN RAISE EXCEPTION 'Die Gruppierung ist nicht verfügbar.'; END IF;
    UPDATE public.bgm_cases SET groups=v WHERE id=c.id;
  WHEN 'ideaStep' THEN
    idea_text := v#>>'{}';
    IF c.plan IS NOT NULL OR base.id IS NULL OR NOT (base.closed OR base.closes_on<day)
      OR NOT EXISTS(SELECT 1 FROM public.bgm_case_tallies t WHERE t.survey_id=base.id AND t.responses>=minimum)
      OR NOT EXISTS(SELECT 1 FROM public.bgm_case_ideas i WHERE i.survey_id=base.id AND i.idea=idea_text)
      THEN RAISE EXCEPTION 'Diese Idee ist nicht verfügbar.'; END IF;
    UPDATE public.bgm_cases SET idea_steps=array_append(idea_steps,idea_text) WHERE id=c.id AND NOT idea_text=ANY(idea_steps);
    IF FOUND THEN
      INSERT INTO public.audit_log(actor,action,target,detail)
        VALUES(auth.uid(),'Idee aus Teambefragung übernommen',c.id::text,'');
    END IF;
  WHEN 'decision' THEN
    IF c.plan IS NOT NULL OR EXISTS(SELECT 1 FROM public.bgm_case_surveys f WHERE f.case_id=c.id AND NOT f.closed AND f.closes_on>=day)
      OR coalesce(v->>'need','') NOT IN ('belegt','offen','kein')
      OR coalesce(v->>'resources','') NOT IN ('gesichert','offen','fehlt')
      OR (v->>'resources'<>'gesichert' AND coalesce(length(btrim(v->>'note')),0)=0)
      OR coalesce(length(v->>'note'),0)>600 OR coalesce(length(btrim(v->>'owner')),0) NOT BETWEEN 1 AND 240
      OR coalesce(v->>'outcome','') NOT IN ('umsetzen','zurueckstellen','abschliessen')
      OR (v->>'outcome'='umsetzen' AND (v->>'need'<>'belegt' OR v->>'resources'<>'gesichert'))
      THEN RAISE EXCEPTION 'Bitte einen gültigen Entscheid erfassen.'; END IF;
    UPDATE public.bgm_cases SET decision=v,finished=(v->>'outcome'='abschliessen') WHERE id=c.id;
  WHEN 'plan' THEN
    start_on := (v->>'start')::date;
    end_on := (v->>'end')::date;
    steps := ARRAY(SELECT btrim(value) FROM jsonb_array_elements_text(v->'steps') WITH ORDINALITY e(value,n) WHERE btrim(value)<>'' ORDER BY n);
    IF c.plan IS NOT NULL OR c.decision->>'outcome' IS DISTINCT FROM 'umsetzen'
      OR coalesce(length(btrim(v->>'title')),0) NOT BETWEEN 1 AND 180 OR cardinality(steps)=0 OR length(steps::text)>5500
      OR start_on IS NULL OR end_on IS NULL OR NOT isfinite(start_on) OR NOT isfinite(end_on)
      OR start_on<day OR end_on<start_on OR end_on-start_on>3650 OR coalesce((v->>'budget')::numeric,-1) NOT BETWEEN 0 AND 999999999
      THEN RAISE EXCEPTION 'Bitte einen gültigen Plan erfassen.'; END IF;
    UPDATE public.bgm_cases SET plan=jsonb_build_object('title',btrim(v->>'title'),'measure',v->>'measure',
      'steps',steps,'budget',(v->>'budget')::numeric,'start',start_on,'end',end_on,'message','') WHERE id=c.id;
  WHEN 'message' THEN
    IF c.plan IS NULL OR jsonb_typeof(v) IS DISTINCT FROM 'string' OR length(v#>>'{}')>1000 THEN RAISE EXCEPTION 'Ungültige Rückmeldung.'; END IF;
    UPDATE public.bgm_cases SET plan=jsonb_set(plan,'{message}',v) WHERE id=c.id;
  WHEN 'check' THEN
    idx := (v#>>'{}')::int;
    IF c.plan IS NULL OR idx IS NULL OR idx<0 OR idx>=jsonb_array_length(c.plan->'steps') THEN RAISE EXCEPTION 'Umsetzungsschritt fehlt.'; END IF;
    UPDATE public.bgm_cases SET checked=CASE WHEN idx=ANY(checked) THEN array_remove(checked,idx) ELSE array_append(checked,idx) END WHERE id=c.id;
  WHEN 'checkpoint' THEN
    deadline := (v#>>'{}')::date;
    IF c.plan IS NULL OR deadline IS NULL OR NOT isfinite(deadline) OR deadline>day OR deadline>=end_on OR deadline<=start_on
      OR end_on-start_on<55 OR (deadline-start_on)%28<>0 THEN RAISE EXCEPTION 'Kein gültiger Prüftermin.'; END IF;
    UPDATE public.bgm_cases SET checkpoints=array_append(checkpoints,deadline) WHERE id=c.id AND NOT deadline=ANY(checkpoints);
  WHEN 'vote', 'impact' THEN
    IF (base.id IS NOT NULL AND NOT (base.closed OR base.closes_on<day))
      OR (action='vote' AND (base.id IS NULL OR c.decision IS NOT NULL)) OR (action='impact' AND (c.plan IS NULL OR end_on>day))
      THEN RAISE EXCEPTION 'Diese Befragung kann noch nicht starten.'; END IF;
    deadline := (v->>'closes_on')::date;
    IF deadline IS NULL OR NOT isfinite(deadline) OR deadline<day THEN RAISE EXCEPTION 'Ungültige Antwortfrist.'; END IF;
    IF action='vote' THEN
      opts := ARRAY(SELECT btrim(value) FROM jsonb_array_elements_text(v->'options') WITH ORDINALITY e(value,n) ORDER BY n);
      IF cardinality(opts) NOT BETWEEN 2 AND 3 OR (SELECT count(DISTINCT o) FROM unnest(opts) o)<>cardinality(opts)
        OR EXISTS(SELECT 1 FROM unnest(opts) o WHERE NOT EXISTS(SELECT 1 FROM public.measures m WHERE m.title=o))
        THEN RAISE EXCEPTION 'Wähle zwei oder drei Katalogmassnahmen.'; END IF;
      qs := ARRAY['Welche Massnahme sollen wir ausprobieren?'];
    ELSE
      qs := coalesce(base.questions,ARRAY['Ich empfinde meine Arbeitsbedingungen als gut.', 'Ich kann Schwierigkeiten bei der Arbeit ansprechen.', 'Für Probleme im Arbeitsalltag finde ich Unterstützung.']);
    END IF;
    INSERT INTO public.bgm_case_surveys(case_id,kind,questions,options,closes_on) VALUES(c.id,action,qs,opts,deadline) RETURNING * INTO s;
    IF base.id IS NOT NULL THEN
      INSERT INTO public.bgm_case_invites(survey_id,person,invited_team)
        SELECT s.id,i.person,i.invited_team FROM public.bgm_case_invites i JOIN public.app_users u ON u.id=i.person
        WHERE i.survey_id=base.id AND u.role='mitarbeitend';
    ELSE
      INSERT INTO public.bgm_case_invites(survey_id,person,invited_team)
        SELECT s.id,u.id,coalesce(u.team,'') FROM public.app_users u WHERE u.role='mitarbeitend' AND (c.team='Gesamtbetrieb' OR u.team=c.team);
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Für diese Befragung sind keine Mitarbeitenden verfügbar.'; END IF;
    UPDATE public.bgm_case_surveys SET scope_team=CASE WHEN base.id IS NOT NULL THEN base.scope_team ELSE c.team END,
      comparable=action='impact' AND base.id IS NOT NULL AND NOT EXISTS(
        SELECT 1 FROM public.bgm_case_invites i LEFT JOIN public.bgm_case_invites j ON j.survey_id=s.id AND j.person=i.person
        WHERE i.survey_id=base.id AND j.person IS NULL)
      WHERE id=s.id;
    INSERT INTO public.bgm_case_tallies(survey_id,hits) VALUES(s.id,array_fill(0,ARRAY[coalesce(cardinality(opts),cardinality(qs))]));
  WHEN 'finish' THEN
    IF c.plan IS NULL OR end_on>day OR ((base.id IS NOT NULL OR EXISTS(SELECT 1 FROM public.app_users u WHERE u.role='mitarbeitend' AND (c.team='Gesamtbetrieb' OR u.team=c.team))) AND NOT EXISTS(
      SELECT 1 FROM public.bgm_case_surveys f WHERE f.case_id=c.id AND f.kind='impact' AND (f.closed OR f.closes_on<day)))
      THEN RAISE EXCEPTION 'Schliesse zuerst die Wirkungsmessung ab.'; END IF;
    UPDATE public.bgm_cases SET finished=true WHERE id=c.id;
  ELSE RAISE EXCEPTION 'Unbekannte Aktion.';
  END CASE;
  UPDATE public.bgm_cases SET version=version+1 WHERE id=c.id;
  IF action IN ('freeze','stop','schedule') THEN
    INSERT INTO public.audit_log(actor,action,target,detail)
    VALUES(auth.uid(),'bgm_case_'||action,c.id::text,CASE WHEN action='schedule'
      THEN jsonb_build_object('before',previous_plan-'steps'-'message','after',v)::text ELSE coalesce(reason,v#>>'{}','') END);
  END IF;
  RETURN 'null'::jsonb;
END;
$$;
REVOKE ALL ON FUNCTION public.bgm_case(text,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bgm_case(text,jsonb) TO authenticated;


CREATE OR REPLACE FUNCTION absence_stats()
RETURNS TABLE (team text,employee_count bigint,absence_days integer,total_absence_count bigint,
  short_term_count bigint,long_term_count bigint,open_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  WITH bounds AS (SELECT timezone('Europe/Zurich',now())::date AS today)
  SELECT t.team,count(DISTINCT t.id),
    coalesce(sum(least(b.today,a.last_day)-greatest(b.today-89,a.start_date)+1) FILTER (WHERE a.id IS NOT NULL),0)::integer,
    count(a.id),count(a.id) FILTER (WHERE a.days<=3),count(a.id) FILTER (WHERE a.days>10),count(a.id) FILTER (WHERE a.days IS NULL)
  FROM app_users t CROSS JOIN bounds b
  LEFT JOIN LATERAL (
    SELECT ab.id,ab.start_date,ab.days,coalesce(ab.start_date+ab.days-1,b.today) AS last_day
    FROM absences ab WHERE ab.user_id=t.id AND ab.start_date<=b.today
      AND coalesce(ab.start_date+ab.days-1,b.today)>=b.today-89
  ) a ON true
  WHERE t.role='mitarbeitend' AND current_role_name() IN ('hr','geschaeftsleitung')
  GROUP BY t.team
  HAVING count(DISTINCT t.id)>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1))
  ORDER BY t.team;
$$;
REVOKE ALL ON FUNCTION absence_stats() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION absence_stats() TO authenticated;

CREATE OR REPLACE FUNCTION pattern_suggestions()
RETURNS TABLE (source text, team text, priority integer, pattern text, detail text, suggested_measure_ids uuid[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
WITH threshold AS (
  SELECT greatest(5,min_group_size) AS n FROM settings WHERE id = 1
), streaks AS (
  SELECT u.team, count(DISTINCT a.user_id) FILTER (WHERE a.days <= 3) AS people_short,
    count(DISTINCT a.user_id) FILTER (WHERE a.days > 10) AS people_long,
    count(*) FILTER (WHERE a.days <= 3) AS short_count, count(*) FILTER (WHERE a.days > 10) AS long_count
  FROM absences a JOIN app_users u ON u.id = a.user_id
  WHERE a.start_date BETWEEN timezone('Europe/Zurich',now())::date-60 AND timezone('Europe/Zurich',now())::date
  GROUP BY u.team
), signals AS (
  SELECT 'absenz'::text AS source, st.team, 1 AS priority, 'kurz_absenzen'::text AS pattern,
    st.short_count || ' Kurzmeldungen innerhalb von 60 Tagen im Team ' || st.team || '. Arbeitsorganisation mit dem Team klären.' AS detail,
    ARRAY['arbeitslast','arbeitszeit'] AS categories
  FROM streaks st, threshold t WHERE st.people_short >= t.n
  UNION ALL
  SELECT 'absenz', st.team, 1, 'langzeit',
    st.long_count || ' Meldungen mit mehr als zehn Tagen innerhalb von 60 Tagen im Team ' || st.team || '. Rückkehrprozesse prüfen.',
    ARRAY['allgemein']
  FROM streaks st, threshold t WHERE st.people_long >= t.n
  UNION ALL
  SELECT 'feedback', NULL, 2, 'feedback_'||f.category,
    count(*) || ' Rückmeldungen in derselben Kategorie. Passende organisatorische Änderungen vergleichen.',
    ARRAY[f.category]
  FROM feedback_entries f CROSS JOIN threshold t
  WHERE f.category IN ('arbeitslast','arbeitszeit','ergonomie','fuehrung','konflikte','privat')
    AND f.created_at >= now()-interval '90 days'
  GROUP BY f.category,t.n HAVING count(*) >= t.n
)
SELECT s.source, s.team, s.priority, s.pattern, s.detail, ARRAY(
  SELECT m.id FROM measures m WHERE m.category = ANY(s.categories) AND m.id<>'76370000-0000-4000-8000-000000000014'
  ORDER BY CASE WHEN s.pattern = 'langzeit' AND m.category = 'allgemein' THEN 0
    WHEN m.level = 'strukturell' THEN 0 WHEN m.level = 'team' THEN 1 ELSE 2 END, m.title LIMIT 3
) FROM signals s WHERE current_role_name() IN ('hr','geschaeftsleitung');
$$;

CREATE OR REPLACE FUNCTION feedback_aggregate()
RETURNS TABLE (category text, entry_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT f.category, count(*) FROM feedback_entries f
  WHERE (is_hr_or_admin() OR current_role_name()='geschaeftsleitung') GROUP BY f.category
  HAVING count(*) >= greatest(5,(SELECT min_group_size FROM settings WHERE id = 1));
$$;
CREATE OR REPLACE FUNCTION survey_aggregate()
RETURNS TABLE (category text, response_count bigint, avg_stress numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT s.category, count(*), round(avg(s.stress_level),1) FROM workload_surveys s
  WHERE (is_hr_or_admin() OR current_role_name()='geschaeftsleitung') GROUP BY s.category
  HAVING count(*) >= greatest(5,(SELECT min_group_size FROM settings WHERE id = 1));
$$;

