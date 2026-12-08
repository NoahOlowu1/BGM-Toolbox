-- 019: Massnahmen einfrieren ('eingefroren') und wieder löschen (delete_measure_plan)

-- 1. Status 'eingefroren' in measure_assignments zulassen
ALTER TABLE measure_assignments DROP CONSTRAINT IF EXISTS measure_assignments_status_check;
ALTER TABLE measure_assignments ADD CONSTRAINT measure_assignments_status_check
  CHECK (status IN ('vorgemerkt', 'zugewiesen', 'laufend', 'eingefroren', 'abgeschlossen', 'gestoppt'));

-- 2. save_measure_plan_internal_014 aktualisieren, damit Wechsel auf 'eingefroren' erlaubt bleibt
--    (und beim Einfrieren eine kurze Begründung verlangt wird)
CREATE OR REPLACE FUNCTION save_measure_plan_internal_014(p jsonb, expected_id uuid DEFAULT NULL, expected_version integer DEFAULT NULL)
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
  IF nullif(btrim(value.assigned_team), '') IS NULL THEN RAISE EXCEPTION 'Bitte einen Bereich eingeben.'; END IF;
  IF value.status IN ('zugewiesen', 'laufend', 'eingefroren') AND (
      value.start_date IS NULL OR value.end_date IS NULL OR value.follow_up_date IS NULL
      OR nullif(btrim(value.responsible), '') IS NULL OR nullif(btrim(value.goal), '') IS NULL
  ) THEN
    RAISE EXCEPTION 'Für die Planung bitte Zuständigkeit, Ziel und alle drei Planungstermine ergänzen.';
  END IF;
  IF value.baseline IS NOT NULL AND value.baseline_date IS NULL THEN RAISE EXCEPTION 'Bitte das Datum der Ausgangsmessung ergänzen.'; END IF;
  IF value.start_date > value.end_date OR value.follow_up_date < value.start_date OR value.follow_up_date > value.end_date
    OR value.end_date > (value.start_date + interval '10 years')::date THEN
    RAISE EXCEPTION 'Bitte den Start, Abschluss und ersten Prüftermin überprüfen.';
  END IF;
  IF expected_id IS NOT NULL AND (
       value.start_date IS DISTINCT FROM previous.start_date
       OR value.end_date IS DISTINCT FROM previous.end_date
       OR value.target IS DISTINCT FROM previous.target
       OR (value.status = 'gestoppt' AND previous.status <> 'gestoppt')
       OR (value.status = 'eingefroren' AND previous.status <> 'eingefroren')
     ) AND nullif(btrim(value.change_reason), '') IS NULL THEN
    RAISE EXCEPTION 'Bitte die Änderung begründen.';
  END IF;

  IF expected_id IS NULL THEN
    INSERT INTO measure_assignments (measure_id, assigned_team, status, responsible, start_date, end_date, follow_up_date,
      goal, custom_steps, delivery_indicator, outcome_indicator, baseline, baseline_date, target, hours, hourly_rate,
      external_cost, recurring_cost, months, actual_cost, change_reason, assigned_by)
    VALUES (value.measure_id, value.assigned_team, value.status, value.responsible, value.start_date, value.end_date, value.follow_up_date,
      value.goal, coalesce(value.custom_steps, ''), coalesce(value.delivery_indicator, ''), coalesce(value.outcome_indicator, ''),
      value.baseline, value.baseline_date, value.target, value.hours, value.hourly_rate, value.external_cost, value.recurring_cost,
      value.months, value.actual_cost, coalesce(value.change_reason, ''), auth.uid()) RETURNING * INTO saved;
  ELSE
    UPDATE measure_assignments SET assigned_team = value.assigned_team, status = value.status, responsible = value.responsible,
      start_date = value.start_date, end_date = value.end_date, follow_up_date = value.follow_up_date, goal = value.goal,
      custom_steps = coalesce(value.custom_steps, ''), delivery_indicator = coalesce(value.delivery_indicator, ''),
      outcome_indicator = coalesce(value.outcome_indicator, ''), baseline = value.baseline, baseline_date = value.baseline_date,
      target = value.target, hours = value.hours, hourly_rate = value.hourly_rate, external_cost = value.external_cost,
      recurring_cost = value.recurring_cost, months = value.months, actual_cost = value.actual_cost,
      change_reason = coalesce(value.change_reason, ''), version = previous.version + 1
    WHERE id = expected_id RETURNING * INTO saved;
  END IF;

  IF saved.status IN ('laufend', 'zugewiesen') AND saved.start_date IS NOT NULL AND saved.end_date IS NOT NULL THEN
    INSERT INTO measure_reviews(assignment_id, due_on, kind)
      SELECT saved.id, (slot + interval '1 month - 1 day')::date,
        CASE WHEN slot = date_trunc('month', saved.end_date) THEN 'abschluss' ELSE 'monatlich' END
      FROM generate_series(date_trunc('month', saved.start_date), date_trunc('month', saved.end_date), interval '1 month') slot
      WHERE NOT EXISTS (SELECT 1 FROM measure_reviews r WHERE r.assignment_id = saved.id AND r.kind <> 'ausblick'
        AND date_trunc('month', r.due_on) = slot
        AND (r.kind = CASE WHEN slot = date_trunc('month', saved.end_date) THEN 'abschluss' ELSE 'monatlich' END
          OR r.agenda_month IS NOT NULL))
      ON CONFLICT DO NOTHING;
  END IF;

  DELETE FROM measure_reviews r WHERE r.assignment_id = saved.id AND r.evaluated_at IS NULL AND r.kind <> 'ausblick'
    AND (saved.status NOT IN ('laufend', 'zugewiesen') OR saved.start_date IS NULL OR saved.end_date IS NULL
      OR date_trunc('month', r.due_on) < date_trunc('month', saved.start_date)
      OR date_trunc('month', r.due_on) > date_trunc('month', saved.end_date)
      OR r.kind <> CASE WHEN date_trunc('month', r.due_on) = date_trunc('month', saved.end_date) THEN 'abschluss' ELSE 'monatlich' END)
    AND NOT EXISTS (SELECT 1 FROM measure_polls p WHERE p.review_id = r.id AND p.cancelled_at IS NULL);

  SELECT coalesce(jsonb_object_agg(k, jsonb_build_object('vorher', to_jsonb(previous)->k, 'nachher', v)), '{}'::jsonb)
  INTO changes FROM jsonb_each(to_jsonb(saved)) AS x(k, v)
  WHERE k NOT IN ('id', 'version', 'created_at', 'assigned_by', 'change_reason') AND (to_jsonb(previous)->k) IS DISTINCT FROM v;
  IF changes <> '{}'::jsonb THEN
    INSERT INTO measure_history (assignment_id, actor_id, actor_label, event, details, reason)
    VALUES (saved.id, auth.uid(), actor_name,
      CASE
        WHEN expected_id IS NULL THEN 'Angelegt'
        WHEN saved.status = 'eingefroren' AND previous.status IS DISTINCT FROM 'eingefroren' THEN 'Massnahme eingefroren'
        WHEN previous.status = 'eingefroren' AND saved.status IS DISTINCT FROM 'eingefroren' THEN 'Massnahme fortgesetzt'
        ELSE 'Planung geändert'
      END,
      changes, saved.change_reason);
  END IF;
  RETURN saved.id;
END $$;

-- 3. Prüfpunkte für eingefrorene Massnahmen sperren
CREATE OR REPLACE FUNCTION measure_checkpoint_valid(plan measure_assignments, p_kind text, p_day date)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path = public, pg_temp AS $$
DECLARE close_day date;
BEGIN
  IF plan.cadence IS DISTINCT FROM 'bedarf_14tage' OR p_day IS NULL OR NOT isfinite(p_day)
    OR plan.status IN ('vorgemerkt', 'eingefroren') OR plan.start_date IS NULL OR plan.end_date IS NULL THEN
    RETURN false;
  END IF;
  IF p_kind = 'bedarf' THEN
    RETURN coalesce(p_day = plan.needs_on AND plan.status IN ('zugewiesen', 'laufend'), false);
  END IF;
  IF plan.measure_id = '76370000-0000-4000-8000-000000000014' THEN RETURN false; END IF;
  IF NOT measure_need_confirmed(plan.id, plan.needs_on) THEN RETURN false; END IF;
  IF p_kind = 'zwischen' THEN
    RETURN plan.status IN ('zugewiesen', 'laufend') AND p_day > plan.start_date
      AND (p_day - plan.start_date) % 14 = 0 AND plan.end_date - p_day >= 7;
  END IF;
  IF p_kind = 'abschluss' THEN
    IF EXISTS (SELECT 1 FROM measure_reviews WHERE assignment_id = plan.id AND evaluated_at IS NOT NULL
      AND (decision = 'Abschliessen' OR (kind = 'abschluss' AND decision = 'Stoppen'))) THEN
      RETURN false;
    END IF;
    IF plan.status IN ('abgeschlossen', 'gestoppt') THEN
      SELECT (occurred_at AT TIME ZONE 'UTC')::date INTO close_day FROM measure_history WHERE assignment_id = plan.id
        AND details->'status'->>'nachher' = plan.status ORDER BY occurred_at DESC LIMIT 1;
    END IF;
    RETURN p_day = greatest(plan.start_date, coalesce(close_day, plan.end_date));
  END IF;
  RETURN false;
END $$;

-- 4. Bei Evaluationsentscheid 'Pausieren' Status direkt auf 'eingefroren' setzen
CREATE OR REPLACE FUNCTION save_checkpoint_review_internal_016(p_plan uuid, p_day date, p_kind text, p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  plan measure_assignments;
  accomplished text[];
  picked text[];
  key text;
  review_id uuid;
  report jsonb := p->'need_assessment';
  result jsonb := p;
  main_key text := p->>'goal_key';
  next_key text := p->>'next_goal_key';
  new_status text;
  goals constant text[] := ARRAY['analyse', 'vorbereitung', 'umsetzung', 'kontrolle', 'wirkung'];
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Evaluationen bearbeiten.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id = p_plan FOR UPDATE;
  IF NOT FOUND OR NOT measure_checkpoint_valid(plan, p_kind, p_day) THEN
    RAISE EXCEPTION 'Dieser Termin ist nicht verfügbar. Prüfe die Bedarfsfreigabe und die Planung.';
  END IF;
  SELECT coalesce(array_agg(DISTINCT goal), '{}') INTO accomplished
    FROM measure_reviews r CROSS JOIN LATERAL unnest(r.reached_goal_keys) goal
    WHERE r.assignment_id = p_plan AND r.evaluated_at IS NOT NULL;
  IF p_kind = 'bedarf' THEN
    IF coalesce(report->>'decision', '') NOT IN ('bestaetigt', 'anpassen', 'kein_bedarf')
      OR coalesce(btrim(report->>'situation'), '') = '' OR coalesce(btrim(report->>'needs'), '') = ''
      OR coalesce(btrim(report->>'method'), '') = '' THEN
      RAISE EXCEPTION 'Bitte Ausgangslage, Bedürfnisse, Erhebungsweg und Entscheid dokumentieren.';
    END IF;
    main_key := 'analyse';
    next_key := NULL;
    picked := CASE WHEN report->>'decision' = 'bestaetigt' AND NOT 'analyse' = ANY(accomplished) THEN ARRAY['analyse'] ELSE ARRAY[]::text[] END;
    result := p || jsonb_build_object('decision', CASE report->>'decision' WHEN 'bestaetigt' THEN 'Weiterführen'
      WHEN 'anpassen' THEN 'Neu planen' ELSE 'Stoppen' END);
    IF plan.measure_id = '76370000-0000-4000-8000-000000000014' THEN new_status := 'abgeschlossen';
    ELSIF report->>'decision' = 'kein_bedarf' THEN new_status := 'gestoppt'; END IF;
  ELSE
    report := NULL;
    IF NOT goals <@ accomplished AND NOT measure_goal_ready(main_key, accomplished) THEN
      RAISE EXCEPTION 'Bitte ein verfügbares Teilziel für die Evaluation auswählen.';
    END IF;
    picked := ARRAY(SELECT jsonb_array_elements_text(coalesce(p->'reached_goal_keys', '[]'::jsonb)));
    FOREACH key IN ARRAY picked LOOP
      IF NOT measure_goal_ready(key, accomplished) THEN RAISE EXCEPTION 'Teilziel bereits erreicht oder Voraussetzungen fehlen.'; END IF;
      accomplished := array_append(accomplished, key);
    END LOOP;
    IF p->>'decision' = 'Abschliessen' AND NOT goals <@ accomplished THEN
      RAISE EXCEPTION 'Ein Abschluss ist erst nach Erreichen aller Teilziele möglich.';
    END IF;
    IF (NOT goals <@ accomplished AND p->>'decision' NOT IN ('Stoppen', 'Pausieren') OR next_key IS NOT NULL)
      AND NOT measure_goal_ready(next_key, accomplished) THEN
      RAISE EXCEPTION 'Bitte ein verfügbares nächstes Teilziel auswählen.';
    END IF;
    IF p->>'decision' = 'Abschliessen' AND plan.status IN ('laufend', 'zugewiesen') THEN new_status := 'abgeschlossen';
    ELSIF p->>'decision' = 'Pausieren' AND plan.status IN ('laufend', 'zugewiesen') THEN new_status := 'eingefroren'; END IF;
  END IF;

  DELETE FROM measure_reviews r WHERE r.assignment_id = p_plan AND r.due_on = p_day AND r.kind = p_kind
    AND r.checkpoint_on IS NULL AND r.evaluated_at IS NULL
    AND NOT EXISTS (SELECT 1 FROM measure_polls mp WHERE mp.review_id = r.id);
  INSERT INTO measure_reviews(assignment_id, due_on, kind, checkpoint_on) VALUES (p_plan, p_day, p_kind, p_day)
    ON CONFLICT (assignment_id, due_on, kind) DO NOTHING RETURNING id INTO review_id;
  IF review_id IS NULL THEN RAISE EXCEPTION 'Dieser Termin wurde bereits ausgewertet oder ist mit einer früheren Befragung verknüpft.'; END IF;
  PERFORM evaluate_measure_review(review_id, result);
  UPDATE measure_reviews SET goal_key = main_key, reached_goal_keys = picked, next_goal_key = next_key, need_assessment = report WHERE id = review_id;
  IF new_status IS NOT NULL THEN
    UPDATE measure_assignments SET status = new_status, version = version + 1 WHERE id = p_plan;
    INSERT INTO measure_history(assignment_id, actor_id, actor_label, event, details, reason)
      SELECT p_plan, auth.uid(), full_name,
        CASE
          WHEN plan.measure_id = '76370000-0000-4000-8000-000000000014' THEN 'Bedarfsanalyse abgeschlossen'
          WHEN new_status = 'eingefroren' THEN 'Massnahme eingefroren'
          WHEN new_status = 'gestoppt' THEN 'Planung gestoppt'
          ELSE 'Massnahme abgeschlossen'
        END,
        jsonb_build_object('status', jsonb_build_object('vorher', plan.status, 'nachher', new_status)),
        CASE
          WHEN plan.measure_id = '76370000-0000-4000-8000-000000000014' THEN ''
          WHEN new_status = 'eingefroren' THEN coalesce(p->>'reasons', 'In Evaluation pausiert')
          WHEN new_status = 'gestoppt' THEN 'Bedarf nicht bestätigt'
          ELSE 'Alle Teilziele erreicht'
        END
      FROM app_users WHERE id = auth.uid();
  END IF;
  RETURN review_id;
END $$;

-- 5. Sicheres Löschen einer Massnahme inkl. zugehöriger Prüfungen, Umfragen, Historie & Audit-Eintrag
CREATE OR REPLACE FUNCTION delete_measure_plan(p_plan uuid, p_reason text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  plan measure_assignments;
  m_title text;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN
    RAISE EXCEPTION 'Nur HR/BGM kann Massnahmen löschen.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id = p_plan FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Die Massnahme wurde nicht gefunden oder bereits gelöscht.';
  END IF;
  SELECT title INTO m_title FROM measures WHERE id = plan.measure_id;

  DELETE FROM inapp_surveys WHERE assignment_id = p_plan;
  DELETE FROM measure_polls WHERE assignment_id = p_plan;
  DELETE FROM measure_reviews WHERE assignment_id = p_plan;
  DELETE FROM measure_history WHERE assignment_id = p_plan;
  DELETE FROM measure_assignments WHERE id = p_plan;

  INSERT INTO audit_log(actor, action, target, detail)
  VALUES (
    auth.uid(),
    'delete_measure_plan',
    p_plan::text,
    concat_ws(' · ', coalesce(m_title, 'Massnahme'), plan.assigned_team, nullif(btrim(p_reason), ''))
  );
END $$;

REVOKE ALL ON FUNCTION save_measure_plan_internal_014(jsonb, uuid, integer),
  save_checkpoint_review_internal_016(uuid, date, text, jsonb),
  measure_checkpoint_valid(measure_assignments, text, date),
  delete_measure_plan(uuid, text)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION delete_measure_plan(uuid, text) TO authenticated;
