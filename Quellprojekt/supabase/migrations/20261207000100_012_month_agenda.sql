-- A single completed agenda item per measure and calendar month.
ALTER TABLE measure_reviews ADD COLUMN agenda_month date;
ALTER TABLE measure_reviews DROP CONSTRAINT measure_reviews_kind_check;
ALTER TABLE measure_reviews ADD CONSTRAINT measure_reviews_kind_check CHECK (kind IN ('monatlich','abschluss','ausblick'));
ALTER TABLE measure_reviews DROP CONSTRAINT measure_reviews_decision_check;
ALTER TABLE measure_reviews ADD CONSTRAINT measure_reviews_decision_check CHECK
  (decision IN ('','Weiterführen','Anpassen','Pausieren','Ausweiten','Abschliessen','Neu planen','Stoppen','Teilziel vereinbart'));
CREATE UNIQUE INDEX measure_reviews_one_item_per_month ON measure_reviews(assignment_id,agenda_month) WHERE agenda_month IS NOT NULL;

CREATE OR REPLACE FUNCTION public.save_measure_plan(p jsonb, expected_id uuid DEFAULT NULL, expected_version integer DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  previous measure_assignments;
  value measure_assignments;
  saved measure_assignments;
  changes jsonb;

  actor_name text;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR/BGM kann die Planung bearbeiten.' USING ERRCODE = '42501'; END IF;
  SELECT full_name INTO actor_name FROM app_users WHERE id = auth.uid();
  IF expected_id IS NOT NULL THEN
    SELECT * INTO previous FROM measure_assignments WHERE id = expected_id FOR UPDATE;
    IF NOT FOUND OR previous.version IS DISTINCT FROM expected_version THEN
      RAISE EXCEPTION 'Diese Planung wurde inzwischen geändert. Bitte neu laden.';
    END IF;
  END IF;

  SELECT * INTO value FROM jsonb_populate_record(NULL::measure_assignments, p);
  IF nullif(btrim(value.assigned_team),'') IS NULL THEN RAISE EXCEPTION 'Bitte einen Bereich eingeben.'; END IF;
  IF value.status IN ('zugewiesen','laufend') AND (value.start_date IS NULL OR value.end_date IS NULL OR value.follow_up_date IS NULL
    OR nullif(btrim(value.responsible),'') IS NULL OR nullif(btrim(value.goal),'') IS NULL) THEN
    RAISE EXCEPTION 'Für die Planung bitte Zuständigkeit, Ziel und alle drei Planungstermine ergänzen.';
  END IF;
  IF value.baseline IS NOT NULL AND value.baseline_date IS NULL THEN RAISE EXCEPTION 'Bitte das Datum der Ausgangsmessung ergänzen.'; END IF;
  IF value.start_date > value.end_date OR value.follow_up_date < value.start_date OR value.follow_up_date > value.end_date
    OR value.end_date > (value.start_date + interval '10 years')::date THEN
    RAISE EXCEPTION 'Bitte den Start, Abschluss und ersten Prüftermin überprüfen.';
  END IF;
  IF expected_id IS NOT NULL AND (value.start_date IS DISTINCT FROM previous.start_date
       OR value.end_date IS DISTINCT FROM previous.end_date
       OR value.target IS DISTINCT FROM previous.target OR (value.status = 'gestoppt' AND previous.status <> 'gestoppt'))
       AND nullif(btrim(value.change_reason),'') IS NULL THEN RAISE EXCEPTION 'Bitte die Änderung begründen.'; END IF;

  IF expected_id IS NULL THEN
    INSERT INTO measure_assignments (measure_id, assigned_team, status, responsible, start_date, end_date, follow_up_date,
      goal, custom_steps, delivery_indicator, outcome_indicator, baseline, baseline_date, target, hours, hourly_rate, external_cost, recurring_cost, months, actual_cost, change_reason, assigned_by)
    VALUES (value.measure_id, value.assigned_team, value.status, value.responsible, value.start_date, value.end_date, value.follow_up_date,
      value.goal, coalesce(value.custom_steps,''), coalesce(value.delivery_indicator,''), coalesce(value.outcome_indicator,''), value.baseline, value.baseline_date, value.target, value.hours, value.hourly_rate, value.external_cost, value.recurring_cost,
      value.months, value.actual_cost, coalesce(value.change_reason,''), auth.uid()) RETURNING * INTO saved;
  ELSE
    UPDATE measure_assignments SET assigned_team = value.assigned_team, status = value.status, responsible = value.responsible,
      start_date = value.start_date, end_date = value.end_date, follow_up_date = value.follow_up_date, goal = value.goal,
      custom_steps = coalesce(value.custom_steps,''), delivery_indicator = coalesce(value.delivery_indicator,''), outcome_indicator = coalesce(value.outcome_indicator,''),
      baseline = value.baseline, baseline_date = value.baseline_date, target = value.target, hours = value.hours, hourly_rate = value.hourly_rate,
      external_cost = value.external_cost, recurring_cost = value.recurring_cost, months = value.months, actual_cost = value.actual_cost,
      change_reason = coalesce(value.change_reason,''), version = previous.version + 1
    WHERE id = expected_id RETURNING * INTO saved;
  END IF;

  -- Month-end slots keep existing results and any invitations linked to older slots.
  IF saved.status IN ('laufend','zugewiesen') AND saved.start_date IS NOT NULL AND saved.end_date IS NOT NULL THEN
    INSERT INTO measure_reviews(assignment_id,due_on,kind)
      SELECT saved.id,(slot+interval '1 month - 1 day')::date,
        CASE WHEN slot=date_trunc('month',saved.end_date) THEN 'abschluss' ELSE 'monatlich' END
      FROM generate_series(date_trunc('month',saved.start_date),date_trunc('month',saved.end_date),interval '1 month') slot
      WHERE NOT EXISTS (SELECT 1 FROM measure_reviews r WHERE r.assignment_id=saved.id AND r.kind<>'ausblick'
        AND date_trunc('month',r.due_on)=slot
        AND (r.kind=CASE WHEN slot=date_trunc('month',saved.end_date) THEN 'abschluss' ELSE 'monatlich' END
          OR r.agenda_month IS NOT NULL))
      ON CONFLICT DO NOTHING;
  END IF;
  DELETE FROM measure_reviews r WHERE r.assignment_id=saved.id AND r.evaluated_at IS NULL AND r.kind<>'ausblick'
    AND (saved.status NOT IN ('laufend','zugewiesen') OR saved.start_date IS NULL OR saved.end_date IS NULL
      OR date_trunc('month',r.due_on)<date_trunc('month',saved.start_date)
      OR date_trunc('month',r.due_on)>date_trunc('month',saved.end_date)
      OR r.kind<>CASE WHEN date_trunc('month',r.due_on)=date_trunc('month',saved.end_date) THEN 'abschluss' ELSE 'monatlich' END)
    AND NOT EXISTS (SELECT 1 FROM measure_polls p WHERE p.review_id=r.id AND p.cancelled_at IS NULL);

  SELECT coalesce(jsonb_object_agg(k, jsonb_build_object('vorher', to_jsonb(previous)->k, 'nachher', v)), '{}'::jsonb)
  INTO changes FROM jsonb_each(to_jsonb(saved)) AS x(k,v)
  WHERE k NOT IN ('id','version','created_at','assigned_by','change_reason') AND (to_jsonb(previous)->k) IS DISTINCT FROM v;
  IF changes <> '{}'::jsonb THEN
    INSERT INTO measure_history (assignment_id, actor_id, actor_label, event, details, reason)
    VALUES (saved.id, auth.uid(), actor_name, CASE WHEN expected_id IS NULL THEN 'Angelegt' ELSE 'Planung geändert' END, changes, saved.change_reason);
  END IF;
  RETURN saved.id;
END $$;

CREATE OR REPLACE FUNCTION public.evaluate_measure_review(review_id uuid, p jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  saved measure_reviews;
  value measure_reviews;
  parent_id uuid;
  parent_status text;
  measure_unit text;
  review_kind text;
  actor_name text;
  changes jsonb;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR/BGM kann Meilensteine evaluieren.' USING ERRCODE = '42501'; END IF;
  SELECT full_name INTO actor_name FROM app_users WHERE id = auth.uid();
  SELECT assignment_id,kind INTO parent_id,review_kind FROM measure_reviews WHERE id = review_id;
  SELECT a.status, m.design->>'unit' INTO parent_status, measure_unit
    FROM measure_assignments a JOIN measures m ON a.measure_id = m.id WHERE a.id = parent_id FOR UPDATE OF a;
  IF NOT FOUND OR (parent_status='vorgemerkt' OR (parent_status='gestoppt' AND review_kind NOT IN ('abschluss','ausblick'))) THEN RAISE EXCEPTION 'Diese Evaluation steht nicht zur Verfügung.'; END IF;
  SELECT * INTO value FROM jsonb_populate_record(NULL::measure_reviews, p);
  IF nullif(btrim(value.planned_result),'') IS NULL OR nullif(btrim(value.progress),'') IS NULL OR nullif(btrim(value.next_step),'') IS NULL OR nullif(btrim(value.owner),'') IS NULL
    OR nullif(btrim(value.decision),'') IS NULL THEN RAISE EXCEPTION 'Bitte Fortschritt, Entscheid und nächsten Schritt angeben.'; END IF;
  IF (value.implementation IS NOT NULL OR value.outcome IS NOT NULL)
    AND (value.measured_on IS NULL OR nullif(btrim(value.source),'') IS NULL OR (measure_unit = '%' AND value.sample IS NULL)) THEN
    RAISE EXCEPTION 'Bitte Messdatum, Quelle und bei Anteilen die Bezugsgrösse angeben.';
  END IF;
  IF measure_unit = '%' AND (value.implementation > 100 OR value.outcome > 100) THEN
    RAISE EXCEPTION 'Prozentwerte müssen zwischen 0 und 100 liegen.';
  END IF;
  UPDATE measure_reviews SET planned_result = value.planned_result, progress = value.progress, implementation = value.implementation, outcome = value.outcome,
    sample = value.sample, measured_on = value.measured_on, source = coalesce(value.source,''), reasons = coalesce(value.reasons,''),
    next_step = value.next_step, owner = value.owner, decision = value.decision, evaluated_at = now()
  WHERE id = review_id AND evaluated_at IS NULL RETURNING * INTO saved;
  IF NOT FOUND THEN RAISE EXCEPTION 'Dieser Meilenstein ist bereits ausgewertet oder wurde neu geplant.'; END IF;
  SELECT jsonb_object_agg(k, jsonb_build_object('vorher', NULL, 'nachher', v))
    INTO changes FROM jsonb_each(to_jsonb(saved)) AS x(k,v)
    WHERE k IN ('planned_result','progress','implementation','outcome','sample','measured_on','source','next_step','owner','decision') AND v <> 'null'::jsonb;
  INSERT INTO measure_history (assignment_id, actor_id, actor_label, event, details, reason)
  VALUES (saved.assignment_id, auth.uid(), actor_name, 'Meilenstein evaluiert', changes, saved.reasons);
END $$;

CREATE FUNCTION save_month_agenda_item(p_plan uuid,p_month date,p_kind text,p_review uuid,p jsonb)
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
  SELECT EXISTS (SELECT 1 FROM measure_reviews WHERE assignment_id=p_plan AND kind='abschluss' AND evaluated_at IS NOT NULL) INTO finished;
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
REVOKE EXECUTE ON FUNCTION save_month_agenda_item(uuid,date,text,uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION save_month_agenda_item(uuid,date,text,uuid,jsonb) TO authenticated;
-- The former single-review write function is kept for internal use only.
REVOKE EXECUTE ON FUNCTION evaluate_measure_review(uuid,jsonb) FROM authenticated;

-- Staff open their assigned questionnaires in the portal; there is no email queue for these.
REVOKE EXECUTE ON FUNCTION claim_measure_poll_mail(), mark_measure_poll_mail(uuid,boolean) FROM service_role;

CREATE TABLE inapp_surveys (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id uuid NOT NULL REFERENCES measure_assignments(id) ON DELETE RESTRICT,
  agenda_month date NOT NULL CHECK (agenda_month=date_trunc('month',agenda_month)::date),
  title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 3 AND 160),
  questions text[] NOT NULL CHECK (cardinality(questions) BETWEEN 1 AND 5),
  closes_on date NOT NULL,
  responses integer NOT NULL DEFAULT 0,
  positives integer[] NOT NULL,
  UNIQUE(assignment_id,agenda_month)
);
CREATE TABLE inapp_survey_recipients (
  survey_id uuid NOT NULL REFERENCES inapp_surveys(id) ON DELETE CASCADE,
  employee_id uuid NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
  responded boolean NOT NULL DEFAULT false,
  PRIMARY KEY(survey_id,employee_id)
);
CREATE INDEX inapp_survey_recipient_lookup ON inapp_survey_recipients(employee_id);
ALTER TABLE inapp_surveys ENABLE ROW LEVEL SECURITY;
ALTER TABLE inapp_survey_recipients ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON inapp_surveys,inapp_survey_recipients FROM PUBLIC,anon,authenticated;

CREATE FUNCTION publish_inapp_survey(p_plan uuid,p_month date,p_title text,p_questions text[],p_end date,p_people uuid[])
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE sid uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Fragebögen bereitstellen.' USING ERRCODE='42501'; END IF;
  IF p_questions IS NULL OR cardinality(p_questions) NOT BETWEEN 1 AND 5 OR
    EXISTS(SELECT 1 FROM unnest(p_questions) q WHERE q IS NULL OR char_length(btrim(q)) NOT BETWEEN 8 AND 300) THEN
    RAISE EXCEPTION 'Bitte eine bis fünf gültige Fragen eintragen.';
  END IF;
  IF p_end IS NULL OR p_end<timezone('Europe/Zurich',now())::date THEN RAISE EXCEPTION 'Die Frist darf nicht in der Vergangenheit liegen.'; END IF;
  IF p_people IS NULL OR cardinality(p_people)=0 OR EXISTS (
    SELECT 1 FROM unnest(p_people) pid WHERE NOT EXISTS(SELECT 1 FROM app_users u WHERE u.id=pid AND u.role='mitarbeitend')
  ) THEN RAISE EXCEPTION 'Bitte Mitarbeitende auswählen.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM measure_assignments a WHERE a.id=p_plan AND a.status<>'vorgemerkt') THEN
    RAISE EXCEPTION 'Diese Massnahme ist nicht eingeplant.';
  END IF;
  INSERT INTO inapp_surveys(assignment_id,agenda_month,title,questions,closes_on,positives)
  VALUES(p_plan,p_month,btrim(p_title),p_questions,p_end,array_fill(0,ARRAY[cardinality(p_questions)])) RETURNING id INTO sid;
  INSERT INTO inapp_survey_recipients(survey_id,employee_id) SELECT DISTINCT sid,pid FROM unnest(p_people) pid;
  RETURN sid;
END $$;

CREATE FUNCTION get_inapp_survey(p_plan uuid,p_month date)
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],closed boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT s.id,s.title,s.questions,s.closes_on,
   (SELECT count(*) FROM inapp_survey_recipients r WHERE r.survey_id=s.id),
   CASE WHEN s.closes_on<timezone('Europe/Zurich',now())::date AND s.responses>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1)) THEN s.responses END,
   CASE WHEN s.closes_on<timezone('Europe/Zurich',now())::date AND s.responses>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1)) THEN
     ARRAY(SELECT round(100.0*v/nullif(s.responses,0))::int FROM unnest(s.positives) WITH ORDINALITY positive(v,i) ORDER BY i) END,
   s.closes_on<timezone('Europe/Zurich',now())::date
 FROM inapp_surveys s WHERE s.assignment_id=p_plan AND s.agenda_month=p_month AND current_role_name() IN ('hr','geschaeftsleitung');
$$;

CREATE FUNCTION my_inapp_surveys()
RETURNS TABLE(id uuid,title text,questions text[],closes_on date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT s.id,s.title,s.questions,s.closes_on FROM inapp_surveys s JOIN inapp_survey_recipients r ON r.survey_id=s.id
  WHERE r.employee_id=auth.uid() AND current_role_name()='mitarbeitend' AND NOT r.responded
    AND s.closes_on>=timezone('Europe/Zurich',now())::date ORDER BY s.closes_on,s.id;
$$;

CREATE FUNCTION respond_inapp_survey(p_id uuid,p_values int[])
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE sheet inapp_surveys; i int;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Nur eingeladene Mitarbeitende können antworten.' USING ERRCODE='42501'; END IF;
  SELECT s.* INTO sheet FROM inapp_surveys s JOIN inapp_survey_recipients r ON r.survey_id=s.id
    WHERE s.id=p_id AND r.employee_id=auth.uid() AND NOT r.responded AND s.closes_on>=timezone('Europe/Zurich',now())::date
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
REVOKE EXECUTE ON FUNCTION publish_inapp_survey(uuid,date,text,text[],date,uuid[]),get_inapp_survey(uuid,date),
  my_inapp_surveys(),respond_inapp_survey(uuid,int[]) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION publish_inapp_survey(uuid,date,text,text[],date,uuid[]),get_inapp_survey(uuid,date),
  my_inapp_surveys(),respond_inapp_survey(uuid,int[]) TO authenticated;
