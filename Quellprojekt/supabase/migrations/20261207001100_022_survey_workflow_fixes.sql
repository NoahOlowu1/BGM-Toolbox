-- Add optional invitation context and show aggregate participation counts while a survey is open.
ALTER TABLE public.measure_idea_surveys ADD COLUMN problem text
  CHECK (problem IS NULL OR char_length(problem)<=300);

CREATE OR REPLACE FUNCTION hr_inapp_surveys()
RETURNS TABLE(id uuid, title text, questions text[], closes_on date, recipients bigint, responses int, scores int[],
  closed boolean, plan_id uuid, agenda_month date, team text, slot text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT s.id, s.title, s.questions, s.closes_on,
    (SELECT count(*) FROM inapp_survey_recipients r WHERE r.survey_id = s.id),
    CASE WHEN NOT status.closed OR s.responses >= greatest(5, (SELECT min_group_size FROM settings WHERE id = 1)) THEN s.responses END,
    CASE WHEN status.closed AND s.responses >= greatest(5, (SELECT min_group_size FROM settings WHERE id = 1)) THEN
      ARRAY(SELECT round(100.0 * v / nullif(s.responses, 0))::int FROM unnest(s.positives) WITH ORDINALITY positive(v, i) ORDER BY i) END,
    status.closed,
    coalesce(s.assignment_id, '00000000-0000-4000-8000-000000000000'::uuid),
    s.agenda_month,
    coalesce(a.assigned_team, nullif(s.target_team, ''), 'Gesamtbetrieb'),
    s.slot
  FROM inapp_surveys s
  LEFT JOIN measure_assignments a ON a.id = s.assignment_id
  CROSS JOIN LATERAL (SELECT s.closed_at IS NOT NULL OR s.closes_on < timezone('Europe/Zurich', now())::date AS closed) status
  WHERE current_role_name() IN ('hr', 'geschaeftsleitung')
  ORDER BY status.closed, s.closes_on DESC, s.id;
$$;

CREATE OR REPLACE FUNCTION public.measure_ideas(p_action text,p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  role_name text:=public.current_role_name();
  day date:=timezone('Europe/Zurich',now())::date;
  row public.measure_idea_surveys;
  result jsonb;
  texts text[];
  participants uuid[];
  threshold integer:=greatest(5,(SELECT min_group_size FROM public.settings WHERE id=1));
BEGIN
  IF p_action IN ('summary','publish','close','list') THEN
    IF role_name IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann diese Fragebögen verwalten.' USING ERRCODE='42501'; END IF;
  ELSIF p_action IN ('inbox','answer') THEN
    IF role_name IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Teilnahme nur für eingeladene Mitarbeitende.' USING ERRCODE='42501'; END IF;
  ELSE
    RAISE EXCEPTION 'Unbekannte Aktion.';
  END IF;

  CASE p_action
  WHEN 'publish' THEN
    PERFORM 1 FROM public.measure_assignments a
      WHERE a.id=(p->>'plan')::uuid
      AND (a.status='laufend' OR (a.status='zugewiesen' AND public.measure_need_confirmed(a.id,a.needs_on)))
      AND a.measure_id<>'76370000-0000-4000-8000-000000000014' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bestätige zuerst den betrieblichen Bedarf.'; END IF;
    SELECT array_agg(btrim(value) ORDER BY ordinal) INTO texts
      FROM jsonb_array_elements_text(p->'questions') WITH ORDINALITY AS q(value,ordinal);
    SELECT array_agg(DISTINCT value::uuid) INTO participants FROM jsonb_array_elements_text(p->'people');
    IF coalesce(cardinality(participants),0)=0 OR EXISTS(
      SELECT 1 FROM unnest(participants) id WHERE NOT EXISTS(
        SELECT 1 FROM public.app_users u WHERE u.id=id AND u.role='mitarbeitend')
    ) THEN RAISE EXCEPTION 'Bitte gültige Mitarbeitende auswählen.'; END IF;
    IF coalesce(cardinality(texts),0)<>2 OR EXISTS(SELECT 1 FROM unnest(texts) q WHERE q IS NULL OR char_length(q) NOT BETWEEN 5 AND 250)
      OR nullif(btrim(p->>'title'),'') IS NULL OR length(p->>'title')>240
      OR (p->>'deadline')::date IS NULL OR (p->>'deadline')::date<day
    THEN RAISE EXCEPTION 'Bitte Titel, zwei gültige Fragen und eine zukünftige Antwortfrist angeben.'; END IF;
    INSERT INTO public.measure_idea_surveys(plan,title,deadline,questions,problem)
      VALUES((p->>'plan')::uuid,btrim(p->>'title'),(p->>'deadline')::date,texts,nullif(left(btrim(p->>'problem'),300),'')) RETURNING * INTO row;
    INSERT INTO public.measure_idea_invites(survey,person) SELECT row.id,id FROM unnest(participants) id;
    RETURN to_jsonb(row.id);
  WHEN 'list' THEN
    RETURN coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id',s.id,'plan',s.plan,'title',s.title,'deadline',s.deadline,'questions',s.questions,
        'team',a.assigned_team,'closed',stage.closed,'invited',participation.invited,
        'responses',CASE WHEN NOT stage.closed OR participation.responses>=threshold THEN participation.responses END,
        'ready',s.deadline<day AND participation.responses>=threshold
      ) ORDER BY stage.closed,s.deadline DESC,s.id)
      FROM public.measure_idea_surveys s
      JOIN public.measure_assignments a ON a.id=s.plan
      CROSS JOIN LATERAL (SELECT s.closed OR s.deadline<day AS closed) stage
      CROSS JOIN LATERAL (SELECT count(*) AS invited,count(*) FILTER (WHERE i.answered) AS responses
        FROM public.measure_idea_invites i WHERE i.survey=s.id) participation
    ),'[]'::jsonb);
  WHEN 'summary' THEN
    SELECT * INTO row FROM public.measure_idea_surveys WHERE plan=(p->>'plan')::uuid;
    IF NOT FOUND THEN RETURN NULL; END IF;
    row.closed:=row.closed OR row.deadline<day;
    IF row.deadline<day THEN
      SELECT jsonb_agg(r.answers ORDER BY r.answers) INTO result FROM public.measure_idea_responses r
        WHERE r.survey=row.id HAVING count(*)>=threshold;
    END IF;
    RETURN to_jsonb(row)||jsonb_build_object('invited',(SELECT count(*) FROM public.measure_idea_invites WHERE survey=row.id),'answers',result,'responses',(SELECT CASE WHEN NOT row.closed OR count(*)>=threshold THEN count(*) END
      FROM public.measure_idea_responses r WHERE r.survey=row.id));
  WHEN 'close' THEN
    UPDATE public.measure_idea_surveys SET closed=true WHERE id=(p->>'id')::uuid;
    RETURN NULL;
  WHEN 'inbox' THEN
    RETURN coalesce((SELECT jsonb_agg(to_jsonb(s)-'closed' ORDER BY s.deadline)
      FROM public.measure_idea_surveys s JOIN public.measure_idea_invites i ON i.survey=s.id
      WHERE i.person=auth.uid() AND NOT i.answered AND NOT s.closed AND s.deadline>=day),'[]'::jsonb);
  WHEN 'answer' THEN
    SELECT * INTO row FROM public.measure_idea_surveys WHERE id=(p->>'id')::uuid FOR UPDATE;
    IF NOT FOUND OR row.closed OR row.deadline<day THEN RAISE EXCEPTION 'Die Befragung ist beendet.'; END IF;
    SELECT array_agg(btrim(value) ORDER BY ordinal) INTO texts
      FROM jsonb_array_elements_text(p->'values') WITH ORDINALITY AS a(value,ordinal);
    IF coalesce(cardinality(texts),0)<>cardinality(row.questions)
      OR EXISTS(SELECT 1 FROM unnest(texts) a WHERE a IS NULL OR char_length(a)>800)
      OR NOT EXISTS(SELECT 1 FROM unnest(texts) a WHERE a<>'')
    THEN RAISE EXCEPTION 'Bitte mindestens eine Frage beantworten. Pro Antwort sind 800 Zeichen möglich.'; END IF;
    UPDATE public.measure_idea_invites SET answered=true WHERE survey=row.id AND person=auth.uid() AND NOT answered;
    IF NOT FOUND THEN RAISE EXCEPTION 'Diese Einladung ist nicht mehr offen.'; END IF;
    INSERT INTO public.measure_idea_responses(survey,answers) VALUES(row.id,texts);
    RETURN NULL;
  END CASE;
END $$;

CREATE OR REPLACE FUNCTION save_checkpoint_review(p_plan uuid,p_day date,p_kind text,p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  plan measure_assignments;
  report jsonb:=p->'need_assessment';
  funded numeric;
  expected numeric;
  survey_id uuid;
  survey_closed boolean;
  r_score integer;
  r_count integer;
  r_question text;
  prior_source text;
  minimum int:=greatest(5,(SELECT min_group_size FROM public.settings WHERE id=1));
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Evaluationen bearbeiten.' USING ERRCODE='42501'; END IF;
  IF p_kind='bedarf' THEN
    SELECT * INTO plan FROM measure_assignments WHERE id=p_plan FOR UPDATE;
    IF plan.start_survey_required OR report ? 'necessity' THEN
      IF coalesce(report->>'necessity','') NOT IN ('belegt','offen','kein')
        OR coalesce(report->>'resources','') NOT IN ('gesichert','offen','fehlt')
        OR nullif(btrim(report->>'resource_notes'),'') IS NULL THEN
        RAISE EXCEPTION 'Bitte Handlungsbedarf und Ressourcen beurteilen.';
      END IF;
      funded:=(report->>'budget_limit')::numeric;
      expected:=plan.hours * plan.hourly_rate + plan.external_cost + plan.recurring_cost * plan.months;
      IF funded<0 OR funded IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) THEN
        RAISE EXCEPTION 'Bitte den verfügbaren Budgetrahmen prüfen.';
      END IF;
      IF report->>'decision'='bestaetigt' AND
        (report->>'necessity'<>'belegt' OR report->>'resources'<>'gesichert' OR expected>funded) THEN
        RAISE EXCEPTION 'Der Entscheid braucht belegten Handlungsbedarf und gesicherte Ressourcen im Budgetrahmen.';
      END IF;
    END IF;
    SELECT parsed.part[1]||' % Zustimmung bei '||parsed.part[2]||' Antworten · '||parsed.part[4]
      INTO prior_source
    FROM public.measure_history h
    CROSS JOIN LATERAL regexp_match(h.reason,
      '^Vorab-Befragung · ([0-9]{1,3}) % Zustimmung [(]([0-9]{1,9}) Antworten, ([0-9]{4}-[0-9]{2}-[0-9]{2})[)] · «(.+)»$') AS parsed(part)
    WHERE h.assignment_id=p_plan AND parsed.part[1]::int<=100 AND parsed.part[2]::int>=minimum
    ORDER BY h.occurred_at DESC LIMIT 1;
    SELECT s.id,s.closed,s.scores[1],s.responses,s.questions[1]
      INTO survey_id,survey_closed,r_score,r_count,r_question
    FROM hr_inapp_surveys() s WHERE s.plan_id=p_plan AND s.slot='bedarf:'||to_char(p_day,'YYYY-MM-DD');
    IF plan.start_survey_required THEN
      IF survey_id IS NOT NULL AND NOT survey_closed THEN
        RAISE EXCEPTION 'Bitte zuerst den Startfragebogen beenden.';
      END IF;
      IF survey_id IS NULL AND prior_source IS NULL AND nullif(btrim(report->>'survey_exception'),'') IS NULL THEN
        RAISE EXCEPTION 'Bitte den Startfragebogen durchführen oder eine Ausnahme begründen.';
      END IF;
    END IF;
    IF report->>'method' LIKE '%Fragebogen%' THEN
      IF prior_source IS NOT NULL AND (r_score IS NULL OR p->>'source'=prior_source) THEN
        p:=p||jsonb_build_object('source',prior_source);
      ELSIF r_score IS NOT NULL THEN
        p:=p||jsonb_build_object('source',r_score||' % Zustimmung bei '||r_count||' Antworten · '||r_question);
      ELSE
        RAISE EXCEPTION 'Der Fragebogen hat noch kein freigegebenes Ergebnis.';
      END IF;
    END IF;
  END IF;
  RETURN save_checkpoint_review_internal_016(p_plan,p_day,p_kind,p);
END $$;

