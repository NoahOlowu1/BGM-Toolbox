ALTER TABLE measure_reviews ADD COLUMN goal_key text, ADD COLUMN reached_goal_keys text[] NOT NULL DEFAULT '{}',
  ADD COLUMN next_goal_key text;

CREATE OR REPLACE FUNCTION save_month_agenda_item(p_plan uuid,p_month date,p_kind text,p_review uuid,p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  plan measure_assignments;
  start_at date;
  end_at date;
  next_month date;
  previous_month date;
  actual_close date;
  expected_kind text;
  review_id uuid;
  finished boolean;
  closed boolean;
  carry boolean;
  result jsonb := p;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann die Monatsagenda bearbeiten.' USING ERRCODE='42501'; END IF;
  IF p_month IS NULL OR NOT isfinite(p_month) OR p_month<>date_trunc('month',p_month)::date THEN RAISE EXCEPTION 'Ungültiger Monat.'; END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id=p_plan FOR UPDATE;
  IF NOT FOUND OR plan.status='vorgemerkt' THEN RAISE EXCEPTION 'Diese Massnahme ist nicht eingeplant.'; END IF;
  next_month:=(p_month+interval '1 month')::date;
  previous_month:=(p_month-interval '1 month')::date;
  start_at:=coalesce(plan.start_date,plan.created_at::date);
  closed:=plan.status IN ('abgeschlossen','gestoppt');
  IF closed THEN
    SELECT (h.occurred_at AT TIME ZONE 'UTC')::date INTO actual_close FROM measure_history h
      WHERE h.assignment_id=p_plan AND h.details->'status'->>'nachher'=plan.status ORDER BY h.occurred_at DESC LIMIT 1;
  END IF;
  end_at:=greatest(start_at,coalesce(actual_close,plan.end_date,plan.follow_up_date,
    CASE WHEN closed THEN start_at ELSE timezone('Europe/Zurich',now())::date END));
  SELECT EXISTS (SELECT 1 FROM measure_reviews WHERE assignment_id=p_plan AND evaluated_at IS NOT NULL AND (decision='Abschliessen' OR (kind='abschluss' AND decision='Stoppen'))) INTO finished;
  carry:=closed AND end_at>=previous_month AND end_at<p_month AND NOT finished;
  IF end_at>=p_month AND end_at<next_month OR carry THEN expected_kind:='abschluss';
  ELSIF start_at<next_month AND end_at>=next_month THEN expected_kind:='monatlich';
  ELSIF NOT closed AND start_at>=next_month AND start_at<(next_month+interval '1 month')::date THEN expected_kind:='ausblick';
  END IF;
  IF EXISTS (SELECT 1 FROM measure_reviews r WHERE r.assignment_id=p_plan AND r.agenda_month=p_month AND r.evaluated_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Der Traktandenpunkt ist bereits erfasst.';
  END IF;
  IF expected_kind IS NULL OR expected_kind IS DISTINCT FROM p_kind OR (p_kind='abschluss' AND finished) THEN
    RAISE EXCEPTION 'Der Traktandenpunkt ist für diesen Monat nicht offen.';
  END IF;

  IF p_kind='ausblick' THEN
    result:=jsonb_build_object('planned_result',p->>'planned_result','next_step',p->>'planned_result',
      'progress','Erstes Teilziel festgelegt','decision','Teilziel vereinbart','owner',p->>'owner');
  ELSE
    IF EXISTS (SELECT 1 FROM measure_reviews r WHERE r.assignment_id=p_plan AND r.kind=p_kind 
      AND r.agenda_month IS NULL AND r.evaluated_at IS NOT NULL AND r.due_on>=p_month AND r.due_on<next_month) THEN
      RAISE EXCEPTION 'Für diesen Monat gibt es bereits eine gespeicherte Evaluation.';
    END IF;
    IF p_review IS NOT NULL THEN
      SELECT r.id INTO review_id FROM measure_reviews r WHERE r.id=p_review AND r.assignment_id=p_plan AND r.kind=p_kind
        AND r.agenda_month IS NULL AND r.evaluated_at IS NULL
        AND r.due_on>=CASE WHEN carry THEN previous_month ELSE p_month END AND r.due_on<next_month;
      IF NOT FOUND THEN RAISE EXCEPTION 'Dieser Termin wurde geändert. Bitte neu laden.'; END IF;
    END IF;
  END IF;
  IF review_id IS NULL THEN
    INSERT INTO measure_reviews(assignment_id,due_on,kind) VALUES(p_plan,next_month-1,p_kind)
    ON CONFLICT (assignment_id,due_on,kind) DO UPDATE SET due_on=excluded.due_on RETURNING id INTO review_id;
  END IF;
  UPDATE measure_reviews SET agenda_month=p_month WHERE id=review_id AND evaluated_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Der Traktandenpunkt ist bereits erfasst.'; END IF;
  PERFORM evaluate_measure_review(review_id,result);
  RETURN review_id;
END $$;

ALTER FUNCTION save_month_agenda_item(uuid,date,text,uuid,jsonb) RENAME TO save_month_agenda_item_internal_013;
REVOKE ALL ON FUNCTION save_month_agenda_item_internal_013(uuid,date,text,uuid,jsonb) FROM PUBLIC, anon, authenticated;
ALTER FUNCTION save_measure_plan(jsonb,uuid,integer) RENAME TO save_measure_plan_internal_013;
REVOKE ALL ON FUNCTION save_measure_plan_internal_013(jsonb,uuid,integer) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION measure_goal_ready(p_goal text,p_done text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path=public,pg_temp AS $$
  SELECT coalesce(NOT p_goal=ANY(p_done) AND CASE p_goal
    WHEN 'analyse' THEN true WHEN 'vorbereitung' THEN true
    WHEN 'umsetzung' THEN ARRAY['analyse','vorbereitung'] <@ p_done
    WHEN 'kontrolle' THEN 'umsetzung'=ANY(p_done) WHEN 'wirkung' THEN 'umsetzung'=ANY(p_done)
    ELSE false END,false);
$$;

CREATE FUNCTION save_month_agenda_item(p_plan uuid,p_month date,p_kind text,p_review uuid,p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  accomplished text[];
  picked text[];
  key text;
  review_id uuid;
  main_key text:=p->>'goal_key';
  next_key text:=p->>'next_goal_key';
  previous_status text;
  goals constant text[]:=ARRAY['analyse','vorbereitung','umsetzung','kontrolle','wirkung'];
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann die Monatsagenda bearbeiten.' USING ERRCODE='42501'; END IF;
  SELECT status INTO previous_status FROM measure_assignments WHERE id=p_plan FOR UPDATE;
  SELECT coalesce(array_agg(DISTINCT goal),'{}') INTO accomplished
  FROM measure_reviews r CROSS JOIN LATERAL unnest(r.reached_goal_keys) goal
  WHERE r.assignment_id=p_plan AND r.evaluated_at IS NOT NULL;

  IF p_kind='ausblick' THEN
    IF NOT measure_goal_ready(main_key,accomplished) THEN RAISE EXCEPTION 'Bitte ein verfügbares erstes Teilziel auswählen.'; END IF;
    picked:=ARRAY[]::text[];
    next_key:=NULL;
  ELSE
    IF NOT goals <@ accomplished AND NOT measure_goal_ready(main_key,accomplished) THEN
      RAISE EXCEPTION 'Bitte ein verfügbares Teilziel für diese Evaluation auswählen.';
    END IF;
    picked:=ARRAY(SELECT jsonb_array_elements_text(coalesce(p->'reached_goal_keys','[]'::jsonb)));
    FOREACH key IN ARRAY picked LOOP
      IF NOT measure_goal_ready(key,accomplished) THEN RAISE EXCEPTION 'Teilziel bereits erreicht oder Voraussetzungen fehlen.'; END IF;
      accomplished:=array_append(accomplished,key);
    END LOOP;
    IF p->>'decision'='Abschliessen' AND NOT goals <@ accomplished THEN
      RAISE EXCEPTION 'Ein Abschluss ist erst nach Erreichen aller Teilziele möglich.';
    END IF;
    IF NOT goals <@ accomplished AND p->>'decision'<>'Stoppen' AND NOT measure_goal_ready(next_key,accomplished) THEN
      RAISE EXCEPTION 'Bitte ein verfügbares nächstes Teilziel auswählen.';
    END IF;
    IF next_key IS NOT NULL AND NOT measure_goal_ready(next_key,accomplished) THEN
      RAISE EXCEPTION 'Das nächste Teilziel ist noch nicht verfügbar.';
    END IF;
  END IF;

  review_id:=save_month_agenda_item_internal_013(p_plan,p_month,p_kind,p_review,p);
  UPDATE measure_reviews SET goal_key=main_key,reached_goal_keys=picked,next_goal_key=next_key WHERE id=review_id;
  IF p_kind<>'ausblick' AND p->>'decision'='Abschliessen' AND previous_status IN ('laufend','zugewiesen') THEN
    UPDATE measure_assignments SET status='abgeschlossen',version=version+1 WHERE id=p_plan;
    INSERT INTO measure_history(assignment_id,actor_id,actor_label,event,details,reason)
      SELECT p_plan,auth.uid(),u.full_name,'Massnahme abgeschlossen',
        jsonb_build_object('status',jsonb_build_object('vorher',previous_status,'nachher','abgeschlossen')),'Alle Teilziele erreicht'
      FROM app_users u WHERE u.id=auth.uid();
  END IF;
  RETURN review_id;
END $$;

CREATE FUNCTION save_measure_plan(p jsonb,expected_id uuid DEFAULT NULL,expected_version integer DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE previous_status text; accomplished text[];
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR/BGM kann die Planung bearbeiten.' USING ERRCODE='42501'; END IF;
  IF p->>'status'='abgeschlossen' THEN
    SELECT a.status INTO previous_status FROM measure_assignments a WHERE a.id=expected_id FOR UPDATE;
    IF previous_status IS DISTINCT FROM 'abgeschlossen' THEN
      SELECT coalesce(array_agg(DISTINCT goal),'{}') INTO accomplished
      FROM measure_reviews r CROSS JOIN LATERAL unnest(r.reached_goal_keys) goal
      WHERE r.assignment_id=expected_id AND r.evaluated_at IS NOT NULL;
      IF NOT ARRAY['analyse','vorbereitung','umsetzung','kontrolle','wirkung'] <@ accomplished THEN
        RAISE EXCEPTION 'Bitte zuerst alle Teilziele in der Monatsagenda abhaken.';
      END IF;
    END IF;
  END IF;
  RETURN save_measure_plan_internal_013(p,expected_id,expected_version);
END $$;
REVOKE ALL ON FUNCTION measure_goal_ready(text,text[]),save_month_agenda_item(uuid,date,text,uuid,jsonb),save_measure_plan(jsonb,uuid,integer)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION save_month_agenda_item(uuid,date,text,uuid,jsonb),save_measure_plan(jsonb,uuid,integer) TO authenticated;

ALTER TABLE inapp_surveys ADD COLUMN closed_at timestamptz;

CREATE FUNCTION hr_inapp_surveys()
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],
  closed boolean,plan_id uuid,agenda_month date,team text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT s.id,s.title,s.questions,s.closes_on,
    (SELECT count(*) FROM inapp_survey_recipients r WHERE r.survey_id=s.id),
    CASE WHEN s.responses>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1)) THEN s.responses END,
    CASE WHEN status.closed AND s.responses>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1)) THEN
      ARRAY(SELECT round(100.0*v/nullif(s.responses,0))::int FROM unnest(s.positives) WITH ORDINALITY positive(v,i) ORDER BY i) END,
    status.closed,s.assignment_id,s.agenda_month,a.assigned_team
  FROM inapp_surveys s JOIN measure_assignments a ON a.id=s.assignment_id
  CROSS JOIN LATERAL (SELECT s.closed_at IS NOT NULL OR s.closes_on<timezone('Europe/Zurich',now())::date AS closed) status
  WHERE current_role_name() IN ('hr','geschaeftsleitung')
  ORDER BY status.closed,s.closes_on DESC,s.id;
$$;

CREATE OR REPLACE FUNCTION get_inapp_survey(p_plan uuid,p_month date)
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],closed boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT s.id,s.title,s.questions,s.closes_on,s.recipients,s.responses,s.scores,s.closed
 FROM hr_inapp_surveys() s WHERE s.plan_id=p_plan AND s.agenda_month=p_month;
$$;

CREATE FUNCTION close_inapp_survey(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Fragebögen schliessen.' USING ERRCODE='42501'; END IF;
  UPDATE inapp_surveys SET closed_at=now() WHERE id=p_id AND closed_at IS NULL
    AND closes_on>=timezone('Europe/Zurich',now())::date;
  IF NOT FOUND THEN RAISE EXCEPTION 'Der Fragebogen wurde bereits beendet.'; END IF;
END $$;

CREATE OR REPLACE FUNCTION my_inapp_surveys()
RETURNS TABLE(id uuid,title text,questions text[],closes_on date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT s.id,s.title,s.questions,s.closes_on FROM inapp_surveys s JOIN inapp_survey_recipients r ON r.survey_id=s.id
  WHERE r.employee_id=auth.uid() AND current_role_name()='mitarbeitend' AND NOT r.responded
    AND s.closed_at IS NULL AND s.closes_on>=timezone('Europe/Zurich',now())::date ORDER BY s.closes_on,s.id;
$$;

CREATE OR REPLACE FUNCTION respond_inapp_survey(p_id uuid,p_values int[])
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE sheet inapp_surveys; i int;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Nur eingeladene Mitarbeitende können antworten.' USING ERRCODE='42501'; END IF;
  SELECT s.* INTO sheet FROM inapp_surveys s JOIN inapp_survey_recipients r ON r.survey_id=s.id
    WHERE s.id=p_id AND r.employee_id=auth.uid() AND NOT r.responded AND s.closed_at IS NULL AND s.closes_on>=timezone('Europe/Zurich',now())::date
    FOR UPDATE OF s,r;
  IF NOT FOUND THEN RAISE EXCEPTION 'Dieser Fragebogen ist nicht offen oder wurde bereits beantwortet.'; END IF;
  IF p_values IS NULL OR cardinality(p_values)<>cardinality(sheet.questions)
    OR EXISTS(SELECT 1 FROM unnest(p_values) v WHERE v IS NULL OR v NOT BETWEEN 1 AND 5) THEN
    RAISE EXCEPTION 'Bitte jede Frage beantworten.';
  END IF;
  FOR i IN 1..cardinality(sheet.questions) LOOP
    sheet.positives[i]:=sheet.positives[i]+CASE WHEN p_values[i]>=4 THEN 1 ELSE 0 END;
  END LOOP;
  UPDATE inapp_surveys SET responses=responses+1,positives=sheet.positives WHERE id=p_id;
  UPDATE inapp_survey_recipients SET responded=true WHERE survey_id=p_id AND employee_id=auth.uid();
END $$;

REVOKE ALL ON FUNCTION hr_inapp_surveys(),close_inapp_survey(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION hr_inapp_surveys(),close_inapp_survey(uuid) TO authenticated;
