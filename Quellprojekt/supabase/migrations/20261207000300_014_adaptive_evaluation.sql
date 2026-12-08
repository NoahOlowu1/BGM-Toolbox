INSERT INTO measures(id,title,description,level,category,effort_time,effort_cost,effort_responsibility,success_metric)
VALUES ('76370000-0000-4000-8000-000000000014','Bedarf und Bedürfnisse klären','Bedarfsanalyse vor der Auswahl einer Massnahme.',
  'quick_win','allgemein','','','HR / BGM','');

ALTER TABLE measure_assignments
  ADD COLUMN cadence text NOT NULL DEFAULT 'monatlich' CHECK (cadence IN ('monatlich','bedarf_14tage')),
  ADD COLUMN needs_on date;
ALTER TABLE measure_reviews ADD COLUMN checkpoint_on date, ADD COLUMN need_assessment jsonb;
ALTER TABLE measure_reviews DROP CONSTRAINT measure_reviews_kind_check;
ALTER TABLE measure_reviews ADD CONSTRAINT measure_reviews_kind_check
  CHECK (kind IN ('monatlich','abschluss','ausblick','bedarf','zwischen'));

CREATE FUNCTION measure_need_confirmed(p_plan uuid,p_day date)
RETURNS boolean LANGUAGE sql STABLE SET search_path=public,pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM measure_reviews WHERE assignment_id=p_plan AND checkpoint_on=p_day
    AND kind='bedarf' AND evaluated_at IS NOT NULL AND need_assessment->>'decision'='bestaetigt');
$$;

ALTER FUNCTION save_measure_plan(jsonb,uuid,integer) RENAME TO save_measure_plan_internal_014;
CREATE FUNCTION save_measure_plan(p jsonb,expected_id uuid DEFAULT NULL,expected_version integer DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  previous measure_assignments;
  mode text;
  needs date;
  saved_id uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann die Planung bearbeiten.' USING ERRCODE='42501'; END IF;
  SELECT * INTO previous FROM measure_assignments WHERE id=expected_id FOR UPDATE;
  mode:=coalesce(p->>'cadence',previous.cadence,'monatlich');
  IF (p->>'measure_id')::uuid='76370000-0000-4000-8000-000000000014' AND
    (mode<>'bedarf_14tage' OR p->>'status'<>'zugewiesen' OR previous.status='abgeschlossen'
      OR (p->>'start_date')::date IS DISTINCT FROM (p->>'needs_on')::date
      OR (p->>'end_date')::date IS DISTINCT FROM (p->>'needs_on')::date) THEN
    RAISE EXCEPTION 'Eine eigenständige Bedarfsanalyse wird über ihren Evaluationsentscheid abgeschlossen.';
  END IF;
  IF previous.cadence='bedarf_14tage' AND mode<>'bedarf_14tage' THEN
    RAISE EXCEPTION 'Der Evaluationsrhythmus kann bei laufender Bedarfsplanung nicht zurückgestellt werden.';
  END IF;
  IF mode='bedarf_14tage' THEN
    needs:=coalesce((p->>'needs_on')::date,previous.needs_on);
    IF p->>'status' IN ('zugewiesen','laufend','abgeschlossen') AND
       (needs IS NULL OR NOT isfinite(needs) OR (p->>'start_date')::date IS NULL OR needs>(p->>'start_date')::date) THEN
      RAISE EXCEPTION 'Die Bedarfsanalyse muss vor oder spätestens beim Start eingeplant sein.';
    END IF;
    IF p->>'status' IN ('laufend','abgeschlossen') AND NOT measure_need_confirmed(expected_id,needs) THEN
      RAISE EXCEPTION 'Bitte zuerst den Bedarf bestätigen.';
    END IF;
  END IF;
  saved_id:=save_measure_plan_internal_014(p,expected_id,expected_version);
  UPDATE measure_assignments SET cadence=mode,needs_on=needs WHERE id=saved_id;
  IF mode='bedarf_14tage' THEN
    DELETE FROM measure_reviews r WHERE r.assignment_id=saved_id AND r.checkpoint_on IS NULL AND r.evaluated_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM measure_polls mp WHERE mp.review_id=r.id);
  END IF;
  IF coalesce(previous.cadence,'monatlich') IS DISTINCT FROM mode OR previous.needs_on IS DISTINCT FROM needs THEN
    INSERT INTO measure_history(assignment_id,actor_id,actor_label,event,details,reason)
      SELECT saved_id,auth.uid(),full_name,'Evaluationsrhythmus geplant',
        jsonb_build_object('cadence',jsonb_build_object('vorher',previous.cadence,'nachher',mode),
          'needs_on',jsonb_build_object('vorher',previous.needs_on,'nachher',needs)),coalesce(p->>'change_reason','')
      FROM app_users WHERE id=auth.uid();
  END IF;
  RETURN saved_id;
END $$;

ALTER FUNCTION save_month_agenda_item(uuid,date,text,uuid,jsonb) RENAME TO save_month_agenda_item_legacy_014;
CREATE FUNCTION save_month_agenda_item(p_plan uuid,p_month date,p_kind text,p_review uuid,p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Evaluationen bearbeiten.' USING ERRCODE='42501'; END IF;
  IF EXISTS(SELECT 1 FROM measure_assignments WHERE id=p_plan AND cadence='bedarf_14tage' FOR UPDATE) THEN
    RAISE EXCEPTION 'Bitte den datierten Evaluationspunkt öffnen.';
  END IF;
  RETURN save_month_agenda_item_legacy_014(p_plan,p_month,p_kind,p_review,p);
END $$;

CREATE FUNCTION measure_checkpoint_valid(plan measure_assignments,p_kind text,p_day date)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path=public,pg_temp AS $$
DECLARE close_day date;
BEGIN
  IF plan.cadence IS DISTINCT FROM 'bedarf_14tage' OR p_day IS NULL OR NOT isfinite(p_day)
    OR plan.status='vorgemerkt' OR plan.start_date IS NULL OR plan.end_date IS NULL THEN RETURN false; END IF;
  IF p_kind='bedarf' THEN RETURN coalesce(p_day=plan.needs_on AND plan.status IN ('zugewiesen','laufend'),false); END IF;
  IF plan.measure_id='76370000-0000-4000-8000-000000000014' THEN RETURN false; END IF;
  IF NOT measure_need_confirmed(plan.id,plan.needs_on) THEN RETURN false; END IF;
  IF p_kind='zwischen' THEN
    RETURN plan.status IN ('zugewiesen','laufend') AND p_day>plan.start_date
      AND (p_day-plan.start_date)%14=0 AND plan.end_date-p_day>=7;
  END IF;
  IF p_kind='abschluss' THEN
    IF EXISTS(SELECT 1 FROM measure_reviews WHERE assignment_id=plan.id AND evaluated_at IS NOT NULL
      AND (decision='Abschliessen' OR (kind='abschluss' AND decision='Stoppen'))) THEN RETURN false; END IF;
    IF plan.status IN ('abgeschlossen','gestoppt') THEN
      SELECT (occurred_at AT TIME ZONE 'UTC')::date INTO close_day FROM measure_history WHERE assignment_id=plan.id
        AND details->'status'->>'nachher'=plan.status ORDER BY occurred_at DESC LIMIT 1;
    END IF;
    RETURN p_day=greatest(plan.start_date,coalesce(close_day,plan.end_date));
  END IF;
  RETURN false;
END $$;

CREATE FUNCTION save_checkpoint_review(p_plan uuid,p_day date,p_kind text,p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  plan measure_assignments;
  accomplished text[];
  picked text[];
  key text;
  review_id uuid;
  report jsonb:=p->'need_assessment';
  result jsonb:=p;
  main_key text:=p->>'goal_key';
  next_key text:=p->>'next_goal_key';
  new_status text;
  goals constant text[]:=ARRAY['analyse','vorbereitung','umsetzung','kontrolle','wirkung'];
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Evaluationen bearbeiten.' USING ERRCODE='42501'; END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id=p_plan FOR UPDATE;
  IF NOT FOUND OR NOT measure_checkpoint_valid(plan,p_kind,p_day) THEN
    RAISE EXCEPTION 'Dieser Termin ist nicht verfügbar. Prüfe die Bedarfsfreigabe und die Planung.';
  END IF;
  SELECT coalesce(array_agg(DISTINCT goal),'{}') INTO accomplished
    FROM measure_reviews r CROSS JOIN LATERAL unnest(r.reached_goal_keys) goal
    WHERE r.assignment_id=p_plan AND r.evaluated_at IS NOT NULL;
  IF p_kind='bedarf' THEN
    IF coalesce(report->>'decision','') NOT IN ('bestaetigt','anpassen','kein_bedarf')
      OR coalesce(btrim(report->>'situation'),'')='' OR coalesce(btrim(report->>'needs'),'')=''
      OR coalesce(btrim(report->>'method'),'')='' THEN RAISE EXCEPTION 'Bitte Ausgangslage, Bedürfnisse, Erhebungsweg und Entscheid dokumentieren.'; END IF;
    main_key:='analyse';
    next_key:=NULL;
    picked:=CASE WHEN report->>'decision'='bestaetigt' AND NOT 'analyse'=ANY(accomplished) THEN ARRAY['analyse'] ELSE ARRAY[]::text[] END;
    result:=p||jsonb_build_object('decision',CASE report->>'decision' WHEN 'bestaetigt' THEN 'Weiterführen'
      WHEN 'anpassen' THEN 'Neu planen' ELSE 'Stoppen' END);
    IF plan.measure_id='76370000-0000-4000-8000-000000000014' THEN new_status:='abgeschlossen';
    ELSIF report->>'decision'='kein_bedarf' THEN new_status:='gestoppt'; END IF;
  ELSE
    report:=NULL;
    IF NOT goals <@ accomplished AND NOT measure_goal_ready(main_key,accomplished) THEN
      RAISE EXCEPTION 'Bitte ein verfügbares Teilziel für die Evaluation auswählen.';
    END IF;
    picked:=ARRAY(SELECT jsonb_array_elements_text(coalesce(p->'reached_goal_keys','[]'::jsonb)));
    FOREACH key IN ARRAY picked LOOP
      IF NOT measure_goal_ready(key,accomplished) THEN RAISE EXCEPTION 'Teilziel bereits erreicht oder Voraussetzungen fehlen.'; END IF;
      accomplished:=array_append(accomplished,key);
    END LOOP;
    IF p->>'decision'='Abschliessen' AND NOT goals <@ accomplished THEN
      RAISE EXCEPTION 'Ein Abschluss ist erst nach Erreichen aller Teilziele möglich.';
    END IF;
    IF (NOT goals <@ accomplished AND p->>'decision'<>'Stoppen' OR next_key IS NOT NULL)
      AND NOT measure_goal_ready(next_key,accomplished) THEN RAISE EXCEPTION 'Bitte ein verfügbares nächstes Teilziel auswählen.'; END IF;
    IF p->>'decision'='Abschliessen' AND plan.status IN ('laufend','zugewiesen') THEN new_status:='abgeschlossen'; END IF;
  END IF;
  DELETE FROM measure_reviews r WHERE r.assignment_id=p_plan AND r.due_on=p_day AND r.kind=p_kind
    AND r.checkpoint_on IS NULL AND r.evaluated_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM measure_polls mp WHERE mp.review_id=r.id);
  INSERT INTO measure_reviews(assignment_id,due_on,kind,checkpoint_on) VALUES(p_plan,p_day,p_kind,p_day)
    ON CONFLICT (assignment_id,due_on,kind) DO NOTHING RETURNING id INTO review_id;
  IF review_id IS NULL THEN RAISE EXCEPTION 'Dieser Termin wurde bereits ausgewertet oder ist mit einer früheren Befragung verknüpft.'; END IF;
  PERFORM evaluate_measure_review(review_id,result);
  UPDATE measure_reviews SET goal_key=main_key,reached_goal_keys=picked,next_goal_key=next_key,need_assessment=report WHERE id=review_id;
  IF new_status IS NOT NULL THEN
    UPDATE measure_assignments SET status=new_status,version=version+1 WHERE id=p_plan;
    INSERT INTO measure_history(assignment_id,actor_id,actor_label,event,details,reason)
      SELECT p_plan,auth.uid(),full_name,CASE WHEN plan.measure_id='76370000-0000-4000-8000-000000000014' THEN 'Bedarfsanalyse abgeschlossen'
          WHEN new_status='gestoppt' THEN 'Planung gestoppt' ELSE 'Massnahme abgeschlossen' END,
        jsonb_build_object('status',jsonb_build_object('vorher',plan.status,'nachher',new_status)),
        CASE WHEN plan.measure_id='76370000-0000-4000-8000-000000000014' THEN ''
          WHEN new_status='gestoppt' THEN 'Bedarf nicht bestätigt' ELSE 'Alle Teilziele erreicht' END
      FROM app_users WHERE id=auth.uid();
  END IF;
  RETURN review_id;
END $$;

REVOKE ALL ON FUNCTION save_measure_plan_internal_014(jsonb,uuid,integer),save_month_agenda_item_legacy_014(uuid,date,text,uuid,jsonb),
  measure_need_confirmed(uuid,date),measure_checkpoint_valid(measure_assignments,text,date),
  save_measure_plan(jsonb,uuid,integer),save_month_agenda_item(uuid,date,text,uuid,jsonb),save_checkpoint_review(uuid,date,text,jsonb)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION save_measure_plan(jsonb,uuid,integer),save_month_agenda_item(uuid,date,text,uuid,jsonb),
  save_checkpoint_review(uuid,date,text,jsonb) TO authenticated;

ALTER TABLE inapp_surveys ADD COLUMN slot text;
ALTER TABLE inapp_surveys DROP CONSTRAINT inapp_surveys_assignment_id_agenda_month_key;
CREATE UNIQUE INDEX inapp_surveys_one_per_legacy_month ON inapp_surveys(assignment_id,agenda_month) WHERE slot IS NULL;
CREATE UNIQUE INDEX inapp_surveys_one_per_slot ON inapp_surveys(assignment_id,slot) WHERE slot IS NOT NULL;

DROP FUNCTION get_inapp_survey(uuid,date);
DROP FUNCTION hr_inapp_surveys();
CREATE FUNCTION hr_inapp_surveys()
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],
  closed boolean,plan_id uuid,agenda_month date,team text,slot text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT s.id,s.title,s.questions,s.closes_on,
    (SELECT count(*) FROM inapp_survey_recipients r WHERE r.survey_id=s.id),
    CASE WHEN s.responses>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1)) THEN s.responses END,
    CASE WHEN status.closed AND s.responses>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1)) THEN
      ARRAY(SELECT round(100.0*v/nullif(s.responses,0))::int FROM unnest(s.positives) WITH ORDINALITY positive(v,i) ORDER BY i) END,
    status.closed,s.assignment_id,s.agenda_month,a.assigned_team,s.slot
  FROM inapp_surveys s JOIN measure_assignments a ON a.id=s.assignment_id
  CROSS JOIN LATERAL (SELECT s.closed_at IS NOT NULL OR s.closes_on<timezone('Europe/Zurich',now())::date AS closed) status
  WHERE current_role_name() IN ('hr','geschaeftsleitung')
  ORDER BY status.closed,s.closes_on DESC,s.id;
$$;

CREATE FUNCTION get_slotted_inapp_survey(p_plan uuid,p_month date,p_slot text)
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],closed boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
 SELECT s.id,s.title,s.questions,s.closes_on,s.recipients,s.responses,s.scores,s.closed
 FROM hr_inapp_surveys() s WHERE s.plan_id=p_plan AND s.agenda_month=p_month AND s.slot IS NOT DISTINCT FROM p_slot;
$$;

CREATE FUNCTION publish_slotted_inapp_survey(p_plan uuid,p_month date,p_title text,p_questions text[],p_end date,p_people uuid[],p_slot text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE sid uuid; plan measure_assignments; day date; kind text;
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
  SELECT * INTO plan FROM measure_assignments WHERE id=p_plan FOR UPDATE;
  IF NOT FOUND OR plan.status='vorgemerkt' THEN
    RAISE EXCEPTION 'Diese Massnahme ist nicht eingeplant.';
  END IF;
  IF p_slot IS NOT NULL THEN
    IF p_slot !~ '^(bedarf|zwischen|abschluss):[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'Ungültiger Termin.'; END IF;
    day:=split_part(p_slot,':',2)::date;
    kind:=split_part(p_slot,':',1);
    IF p_month IS DISTINCT FROM date_trunc('month',day)::date OR NOT measure_checkpoint_valid(plan,kind,day)
      OR EXISTS(SELECT 1 FROM measure_reviews WHERE assignment_id=p_plan AND checkpoint_on=day AND measure_reviews.kind=split_part(p_slot,':',1) AND evaluated_at IS NOT NULL) THEN
      RAISE EXCEPTION 'Dieser Termin ist nicht offen.';
    END IF;
  ELSIF plan.cadence='bedarf_14tage' THEN
    RAISE EXCEPTION 'Bitte einen datierten Evaluationspunkt wählen.';
  END IF;
  INSERT INTO inapp_surveys(assignment_id,agenda_month,title,questions,closes_on,positives,slot)
  VALUES(p_plan,p_month,btrim(p_title),p_questions,p_end,array_fill(0,ARRAY[cardinality(p_questions)]),p_slot) RETURNING id INTO sid;
  INSERT INTO inapp_survey_recipients(survey_id,employee_id) SELECT DISTINCT sid,pid FROM unnest(p_people) pid;
  RETURN sid;
END $$;


CREATE FUNCTION get_inapp_survey(p_plan uuid,p_month date)
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],closed boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT * FROM get_slotted_inapp_survey(p_plan,p_month,NULL);
$$;

CREATE OR REPLACE FUNCTION publish_inapp_survey(p_plan uuid,p_month date,p_title text,p_questions text[],p_end date,p_people uuid[])
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT publish_slotted_inapp_survey(p_plan,p_month,p_title,p_questions,p_end,p_people,NULL);
$$;

REVOKE ALL ON FUNCTION hr_inapp_surveys(),get_inapp_survey(uuid,date),get_slotted_inapp_survey(uuid,date,text),
  publish_slotted_inapp_survey(uuid,date,text,text[],date,uuid[],text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION hr_inapp_surveys(),get_inapp_survey(uuid,date),get_slotted_inapp_survey(uuid,date,text),
  publish_slotted_inapp_survey(uuid,date,text,text[],date,uuid[],text) TO authenticated;
