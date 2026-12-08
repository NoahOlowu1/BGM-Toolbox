-- Topic workflow. The invitation ledger and anonymous tallies have no answer-to-person link.
CREATE TABLE public.bgm_cases (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_key text NOT NULL,
  title text NOT NULL,
  problem text NOT NULL,
  category text NOT NULL,
  team text NOT NULL,
  version integer NOT NULL DEFAULT 1,
  decision jsonb,
  plan jsonb,
  groups jsonb,
  idea_steps text[] NOT NULL DEFAULT '{}',
  checked integer[] NOT NULL DEFAULT '{}',
  checkpoints date[] NOT NULL DEFAULT '{}',
  finished boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX bgm_one_open_case ON public.bgm_cases(source_key) WHERE NOT finished;

CREATE TABLE public.bgm_case_surveys (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  case_id uuid NOT NULL REFERENCES public.bgm_cases(id),
  kind text NOT NULL CHECK (kind IN ('clarify','vote','impact')),
  questions text[] NOT NULL,
  options text[],
  closes_on date NOT NULL,
  closed boolean NOT NULL DEFAULT false,
  scope_team text,
  comparable boolean NOT NULL DEFAULT false,
  UNIQUE (case_id,kind)
);
CREATE TABLE public.bgm_case_invites (
  survey_id uuid NOT NULL REFERENCES public.bgm_case_surveys(id),
  person uuid NOT NULL REFERENCES public.app_users(id) ON DELETE CASCADE,
  invited_team text NOT NULL,
  answered boolean NOT NULL DEFAULT false,
  PRIMARY KEY (survey_id,person)
);
CREATE TABLE public.bgm_case_tallies (
  survey_id uuid PRIMARY KEY REFERENCES public.bgm_case_surveys(id),
  responses integer NOT NULL DEFAULT 0,
  hits integer[] NOT NULL
);
CREATE TABLE public.bgm_case_ideas (
  survey_id uuid NOT NULL REFERENCES public.bgm_case_surveys(id),
  idea text NOT NULL CHECK (length(idea) BETWEEN 1 AND 800),
  PRIMARY KEY (survey_id,idea)
);

ALTER TABLE public.bgm_cases ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bgm_case_surveys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bgm_case_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bgm_case_tallies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bgm_case_ideas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.bgm_cases, public.bgm_case_surveys, public.bgm_case_invites, public.bgm_case_tallies, public.bgm_case_ideas FROM PUBLIC, anon, authenticated;

CREATE TABLE public.bgm_legacy_checks (
  plan uuid REFERENCES public.measure_assignments(id) ON DELETE CASCADE,
  step_index integer NOT NULL,
  step_label text NOT NULL,
  PRIMARY KEY(plan,step_index)
);
ALTER TABLE public.bgm_legacy_checks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.bgm_legacy_checks FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.bgm_case(action text, payload jsonb DEFAULT '{}'::jsonb)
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
BEGIN
  IF action='list' THEN
    RETURN coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id',x.id,'key',CASE WHEN role_name='hr' THEN x.source_key ELSE '' END,
        'category',CASE WHEN role_name='hr' THEN x.category ELSE '' END,
        'title',x.title,'team',x.team,'problem',CASE WHEN role_name='hr' THEN x.problem ELSE '' END,
        'version',x.version,'decision',CASE WHEN role_name='hr' THEN x.decision END,
        'plan',CASE WHEN role_name='hr' THEN x.plan ELSE x.plan-'budget'-'message' END,
        'groups',CASE WHEN role_name='hr' THEN x.groups END,
        'ideaSteps',CASE WHEN role_name='hr' THEN x.idea_steps END,
        'finished',x.finished,'checked',x.checked,'checkpoints',x.checkpoints,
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
        OR (role_name='geschaeftsleitung' AND x.plan IS NOT NULL)
        OR (role_name='fuehrung' AND x.plan IS NOT NULL AND x.team=my_team)
    ),'[]'::jsonb) || coalesce((
      SELECT jsonb_agg(jsonb_build_object('id',a.id,'key','','title',m.title,'category','','problem','','team',a.assigned_team,
        'version',a.version,'legacy',true,'legacyStatus',a.status::text,'finished',a.status IN ('abgeschlossen','gestoppt'),'surveys','{}'::jsonb,
        'plan',jsonb_build_object('title',m.title,'measure',m.id,'start',coalesce(a.start_date,a.created_at::date),
          'end',coalesce(a.end_date,a.follow_up_date,a.start_date,a.created_at::date),'steps',items.steps),
        'checked',ARRAY(SELECT b.step_index FROM public.bgm_legacy_checks b WHERE b.plan=a.id AND items.steps[b.step_index+1]=b.step_label)
      ) ORDER BY a.created_at DESC)
      FROM public.measure_assignments a JOIN public.measures m ON m.id=a.measure_id
      CROSS JOIN LATERAL (SELECT CASE WHEN btrim(a.custom_steps)<>'' THEN
        ARRAY(SELECT btrim(q) FROM regexp_split_to_table(a.custom_steps,E'\\n') q WHERE btrim(q)<>'')
        ELSE ARRAY(SELECT jsonb_array_elements_text(coalesce(m.design->'steps','[]'::jsonb))) END AS steps) items
      WHERE (role_name='geschaeftsleitung' OR (role_name='fuehrung' AND a.assigned_team=my_team))
        AND a.measure_id<>'76370000-0000-4000-8000-000000000014' AND a.status<>'vorgemerkt'
    ),'[]'::jsonb);
  END IF;

  IF action IN ('inbox','portal','answer') THEN
    IF role_name IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Nur für Mitarbeitende.' USING ERRCODE='42501'; END IF;
    IF action='portal' THEN
      RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'title',x.plan->>'title','team',x.team,
        'start',x.plan->>'start','end',x.plan->>'end','message',x.plan->>'message','finished',x.finished))
        FROM public.bgm_cases x WHERE x.plan IS NOT NULL AND x.team IN (my_team,'Gesamtbetrieb')),'[]'::jsonb);
    END IF;
    IF action='inbox' THEN
      RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',f.id,'title',x.title,'problem',x.problem,
        'questions',f.questions,'options',f.options,'kind',f.kind,'closes_on',f.closes_on) ORDER BY f.closes_on)
        FROM public.bgm_case_surveys f JOIN public.bgm_cases x ON x.id=f.case_id
        JOIN public.bgm_case_invites i ON i.survey_id=f.id
        WHERE i.person=auth.uid() AND NOT i.answered AND NOT f.closed AND f.closes_on>=day),'[]'::jsonb);
    END IF;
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
    INSERT INTO public.bgm_cases(source_key,title,problem,category,team)
    VALUES(payload->>'key',btrim(payload->>'title'),btrim(payload->>'problem'),payload->>'category',payload->>'team')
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
  IF NOT FOUND AND action='check' AND role_name='fuehrung' THEN
    SELECT * INTO legacy FROM public.measure_assignments a WHERE a.id=(payload->>'id')::uuid AND a.assigned_team=my_team
      AND a.status IN ('zugewiesen','laufend','eingefroren') AND a.measure_id<>'76370000-0000-4000-8000-000000000014' FOR UPDATE;
    IF NOT FOUND OR legacy.version IS DISTINCT FROM (payload->>'version')::int THEN
      RAISE EXCEPTION 'Diese Massnahme ist nicht verfügbar.' USING ERRCODE='42501';
    END IF;
    IF btrim(legacy.custom_steps)<>'' THEN
      steps := ARRAY(SELECT btrim(q) FROM regexp_split_to_table(legacy.custom_steps,E'\\n') q WHERE btrim(q)<>'');
    ELSE
      steps := ARRAY(SELECT jsonb_array_elements_text(coalesce(m.design->'steps','[]'::jsonb)) FROM public.measures m WHERE m.id=legacy.measure_id);
    END IF;
    idx := (v#>>'{}')::int;
    IF idx IS NULL OR idx<0 OR idx>=cardinality(steps) THEN RAISE EXCEPTION 'Umsetzungsschritt fehlt.'; END IF;
    DELETE FROM public.bgm_legacy_checks b WHERE b.plan=legacy.id AND b.step_index=idx AND b.step_label=steps[idx+1];
    IF NOT FOUND THEN
      INSERT INTO public.bgm_legacy_checks VALUES(legacy.id,idx,steps[idx+1])
      ON CONFLICT(plan,step_index) DO UPDATE SET step_label=excluded.step_label;
    END IF;
    RETURN 'null'::jsonb;
  END IF;
  IF NOT FOUND OR (role_name='fuehrung' AND (c.team IS DISTINCT FROM my_team OR c.plan IS NULL))
    THEN RAISE EXCEPTION 'Dieses Thema ist nicht verfügbar.' USING ERRCODE='42501'; END IF;
  IF c.finished OR c.version IS DISTINCT FROM (payload->>'version')::int
    THEN RAISE EXCEPTION 'Das Thema wurde geändert oder abgeschlossen. Bitte lade es erneut.'; END IF;
  SELECT * INTO base FROM public.bgm_case_surveys WHERE case_id=c.id AND kind='clarify';
  start_on := (c.plan->>'start')::date;
  end_on := (c.plan->>'end')::date;

  CASE action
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
  RETURN 'null'::jsonb;
END;
$$;
REVOKE ALL ON FUNCTION public.bgm_case(text,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bgm_case(text,jsonb) TO authenticated;

ALTER POLICY absences_self_or_hr_read ON public.absences
  USING (public.current_role_name()='hr' OR (public.current_role_name()='mitarbeitend' AND auth.uid()=user_id));
