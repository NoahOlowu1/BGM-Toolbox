ALTER TABLE measure_assignments ADD COLUMN start_survey_required boolean NOT NULL DEFAULT false;

ALTER FUNCTION save_measure_plan(jsonb,uuid,integer) RENAME TO save_measure_plan_internal_016;
CREATE FUNCTION save_measure_plan(p jsonb,expected_id uuid DEFAULT NULL,expected_version integer DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  saved uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann die Planung bearbeiten.' USING ERRCODE='42501'; END IF;
  saved:=save_measure_plan_internal_016(p,expected_id,expected_version);
  IF coalesce((p->>'start_survey_required')::boolean,false) THEN
    UPDATE measure_assignments SET start_survey_required=true
     WHERE id=saved AND cadence='bedarf_14tage' AND measure_id<>'76370000-0000-4000-8000-000000000014' AND NOT start_survey_required;
  END IF;
  RETURN saved;
END $$;

ALTER FUNCTION publish_slotted_inapp_survey(uuid,date,text,text[],date,uuid[],text) RENAME TO publish_slotted_inapp_survey_internal_016;
CREATE FUNCTION publish_slotted_inapp_survey(p_plan uuid,p_month date,p_title text,p_questions text[],p_end date,p_people uuid[],p_slot text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE plan measure_assignments;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Fragebögen bereitstellen.' USING ERRCODE='42501'; END IF;
  IF p_slot LIKE 'bedarf:%' THEN
    SELECT * INTO plan FROM measure_assignments WHERE id=p_plan FOR UPDATE;
    IF plan.start_survey_required AND p_end>plan.start_date THEN
      RAISE EXCEPTION 'Die Antwortfrist darf spätestens am geplanten Start liegen.';
    END IF;
  END IF;
  RETURN publish_slotted_inapp_survey_internal_016(p_plan,p_month,p_title,p_questions,p_end,p_people,p_slot);
END $$;

ALTER FUNCTION save_checkpoint_review(uuid,date,text,jsonb) RENAME TO save_checkpoint_review_internal_016;
CREATE FUNCTION save_checkpoint_review(p_plan uuid,p_day date,p_kind text,p jsonb)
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
    IF plan.start_survey_required THEN
      SELECT s.id,s.closed,s.scores[1],s.responses,s.questions[1]
        INTO survey_id,survey_closed,r_score,r_count,r_question
      FROM hr_inapp_surveys() s WHERE s.plan_id=p_plan AND s.slot='bedarf:'||to_char(p_day,'YYYY-MM-DD');
      IF survey_id IS NOT NULL AND NOT survey_closed THEN
        RAISE EXCEPTION 'Bitte zuerst den Startfragebogen beenden.';
      END IF;
      IF survey_id IS NULL AND nullif(btrim(report->>'survey_exception'),'') IS NULL THEN
        RAISE EXCEPTION 'Bitte den Startfragebogen durchführen oder eine Ausnahme begründen.';
      END IF;
      IF report->>'method' LIKE '%Fragebogen%' THEN
        IF r_score IS NULL THEN RAISE EXCEPTION 'Der Fragebogen hat noch kein freigegebenes Ergebnis.'; END IF;
        p:=p||jsonb_build_object('source',r_score||' % Zustimmung bei '||r_count||' Antworten · '||r_question);
      END IF;
    END IF;
  END IF;
  RETURN save_checkpoint_review_internal_016(p_plan,p_day,p_kind,p);
END $$;

REVOKE ALL ON FUNCTION save_measure_plan_internal_016(jsonb,uuid,integer),
  save_checkpoint_review_internal_016(uuid,date,text,jsonb),
  publish_slotted_inapp_survey_internal_016(uuid,date,text,text[],date,uuid[],text),
  save_measure_plan(jsonb,uuid,integer),save_checkpoint_review(uuid,date,text,jsonb),
  publish_slotted_inapp_survey(uuid,date,text,text[],date,uuid[],text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION save_measure_plan(jsonb,uuid,integer),save_checkpoint_review(uuid,date,text,jsonb),
  publish_slotted_inapp_survey(uuid,date,text,text[],date,uuid[],text) TO authenticated;
