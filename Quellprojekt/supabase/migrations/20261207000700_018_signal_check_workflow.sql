-- 018: Vorab-Befragung direkt bei Handlungshinweisen (ohne Vorab-Massnahme im Zeitplan)

-- 1. inapp_surveys für maßnahmenunabhängige Hinweis-Prüfungen öffnen
ALTER TABLE inapp_surveys
  ALTER COLUMN assignment_id DROP NOT NULL,
  ADD COLUMN IF NOT EXISTS target_team text;

DROP INDEX IF EXISTS inapp_surveys_one_per_slot;
CREATE UNIQUE INDEX inapp_surveys_one_per_slot
  ON inapp_surveys(coalesce(assignment_id, '00000000-0000-4000-8000-000000000000'::uuid), slot)
  WHERE slot IS NOT NULL;

-- 2. Tabelle für als geprüft/geklärt ausgeblendete Handlungshinweise
CREATE TABLE IF NOT EXISTS signal_dismissals (
  slot text PRIMARY KEY CHECK (slot LIKE 'signal:%'),
  dismissed_by uuid REFERENCES app_users(id) ON DELETE SET NULL,
  dismissed_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE signal_dismissals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON signal_dismissals FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION list_dismissed_signals()
RETURNS text[] LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(array_agg(slot ORDER BY dismissed_at DESC), '{}'::text[])
  FROM signal_dismissals
  WHERE current_role_name() IN ('hr', 'geschaeftsleitung');
$$;

CREATE OR REPLACE FUNCTION set_signal_dismissed(p_slot text, p_dismissed boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN
    RAISE EXCEPTION 'Nur HR kann Hinweise bearbeiten.' USING ERRCODE = '42501';
  END IF;
  IF p_slot IS NULL OR p_slot NOT LIKE 'signal:%' THEN
    RAISE EXCEPTION 'Ungültige Hinweis-Kennung.';
  END IF;
  IF p_dismissed THEN
    INSERT INTO signal_dismissals(slot, dismissed_by)
    VALUES (p_slot, auth.uid())
    ON CONFLICT (slot) DO NOTHING;
  ELSE
    DELETE FROM signal_dismissals WHERE slot = p_slot;
  END IF;
END $$;

-- 3. Fragebogen-Übersicht inkl. Hinweis-Prüfungen (LEFT JOIN auf measure_assignments)
CREATE OR REPLACE FUNCTION hr_inapp_surveys()
RETURNS TABLE(id uuid, title text, questions text[], closes_on date, recipients bigint, responses int, scores int[],
  closed boolean, plan_id uuid, agenda_month date, team text, slot text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT s.id, s.title, s.questions, s.closes_on,
    (SELECT count(*) FROM inapp_survey_recipients r WHERE r.survey_id = s.id),
    CASE WHEN s.responses >= greatest(5, (SELECT min_group_size FROM settings WHERE id = 1)) THEN s.responses END,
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

CREATE OR REPLACE FUNCTION get_slotted_inapp_survey(p_plan uuid, p_month date, p_slot text)
RETURNS TABLE(id uuid, title text, questions text[], closes_on date, recipients bigint, responses int, scores int[], closed boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT s.id, s.title, s.questions, s.closes_on, s.recipients, s.responses, s.scores, s.closed
  FROM hr_inapp_surveys() s
  WHERE s.plan_id = p_plan
    AND (p_slot = 'ausgang' OR p_slot LIKE 'signal:%' OR s.agenda_month = p_month)
    AND s.slot IS NOT DISTINCT FROM p_slot;
$$;

-- 4. Bereitstellen von Hinweis-Fragebögen ohne bestehenden Massnahmen-Eintrag erlauben
ALTER FUNCTION publish_slotted_inapp_survey(uuid, date, text, text[], date, uuid[], text)
  RENAME TO publish_slotted_inapp_survey_internal_018;

CREATE FUNCTION publish_slotted_inapp_survey(
  p_plan uuid, p_month date, p_title text, p_questions text[], p_end date, p_people uuid[], p_slot text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  sid uuid;
  inferred_team text;
  distinct_teams int;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN
    RAISE EXCEPTION 'Nur HR kann Fragebögen bereitstellen.' USING ERRCODE = '42501';
  END IF;

  IF p_slot LIKE 'signal:%' THEN
    IF p_questions IS NULL OR cardinality(p_questions) NOT BETWEEN 1 AND 5 OR
       EXISTS(SELECT 1 FROM unnest(p_questions) q WHERE q IS NULL OR char_length(btrim(q)) NOT BETWEEN 8 AND 300) THEN
      RAISE EXCEPTION 'Bitte eine bis fünf gültige Fragen eintragen.';
    END IF;
    IF p_end IS NULL OR p_end < timezone('Europe/Zurich', now())::date THEN
      RAISE EXCEPTION 'Die Frist darf nicht in der Vergangenheit liegen.';
    END IF;
    IF p_people IS NULL OR cardinality(p_people) = 0 OR EXISTS (
      SELECT 1 FROM unnest(p_people) pid WHERE NOT EXISTS (SELECT 1 FROM app_users u WHERE u.id = pid AND u.role = 'mitarbeitend')
    ) THEN
      RAISE EXCEPTION 'Bitte Mitarbeitende auswählen.';
    END IF;

    SELECT count(DISTINCT u.team), min(u.team) INTO distinct_teams, inferred_team
    FROM app_users u WHERE u.id = ANY(p_people);
    IF split_part(p_slot, ':', 2) NOT IN ('', 'all') THEN
      inferred_team := split_part(p_slot, ':', 2);
    ELSIF distinct_teams <> 1 THEN
      inferred_team := 'Gesamtbetrieb';
    END IF;

    INSERT INTO inapp_surveys(assignment_id, agenda_month, title, questions, closes_on, positives, slot, target_team)
    VALUES (NULL, date_trunc('month', coalesce(p_month, timezone('Europe/Zurich', now())::date))::date,
            btrim(p_title), p_questions, p_end, array_fill(0, ARRAY[cardinality(p_questions)]), p_slot, inferred_team)
    RETURNING id INTO sid;

    INSERT INTO inapp_survey_recipients(survey_id, employee_id)
    SELECT DISTINCT sid, pid FROM unnest(p_people) pid;
    RETURN sid;
  END IF;

  RETURN publish_slotted_inapp_survey_internal_018(p_plan, p_month, p_title, p_questions, p_end, p_people, p_slot);
END $$;

CREATE OR REPLACE FUNCTION reset_signal_inapp_survey(p_slot text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN
    RAISE EXCEPTION 'Nur HR kann Befragungen zurücksetzen.' USING ERRCODE = '42501';
  END IF;
  IF p_slot IS NULL OR p_slot NOT LIKE 'signal:%' THEN
    RAISE EXCEPTION 'Ungültige Hinweis-Kennung.';
  END IF;
  DELETE FROM inapp_surveys
  WHERE assignment_id IS NULL AND slot = p_slot
    AND (closed_at IS NOT NULL OR closes_on < timezone('Europe/Zurich', now())::date);
END $$;

-- 5. Übernahme eines Vorab-Befragungswerts als vollwertige Fragebogen-Ausgangsmessung unterstützen
CREATE OR REPLACE FUNCTION save_measure_baseline(p_plan uuid, p_version integer, p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  plan measure_assignments;
  measurement numeric;
  measured_day date;
  metric text;
  unit text;
  source text;
  n integer;
  survey boolean := coalesce((p->>'survey')::boolean, false);
  from_survey_flag boolean := survey OR coalesce((p->>'from_survey')::boolean, false);
  changes jsonb;
  local_today date := timezone('Europe/Zurich', now())::date;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN
    RAISE EXCEPTION 'Nur HR kann Ausgangsmessungen bearbeiten.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id = p_plan FOR UPDATE;
  IF NOT FOUND OR plan.version IS DISTINCT FROM p_version THEN
    RAISE EXCEPTION 'Die Planung wurde inzwischen geändert. Bitte neu laden.';
  END IF;
  IF plan.start_date IS NULL OR plan.status NOT IN ('zugewiesen', 'laufend')
     OR plan.measure_id = '76370000-0000-4000-8000-000000000014' THEN
    RAISE EXCEPTION 'Die Ausgangsmessung braucht eine geplante Massnahme.';
  END IF;

  IF survey THEN
    SELECT h.scores[1], least(s.closes_on, (s.closed_at AT TIME ZONE 'Europe/Zurich')::date), s.questions[1], h.responses
      INTO measurement, measured_day, metric, n
    FROM hr_inapp_surveys() h JOIN inapp_surveys s ON s.id = h.id
    WHERE h.plan_id = p_plan AND h.slot = 'ausgang' AND h.scores IS NOT NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'Der abgeschlossene Fragebogen braucht genügend Antworten.'; END IF;
    unit := '%';
    source := 'Portal-Fragebogen';
  ELSE
    measurement := (p->>'value')::numeric;
    measured_day := (p->>'day')::date;
    metric := nullif(btrim(p->>'metric'), '');
    unit := nullif(btrim(p->>'unit'), '');
    source := nullif(btrim(p->>'source'), '');
    n := CASE WHEN p->'sample' IS NULL OR p->>'sample' = '' THEN NULL ELSE (p->>'sample')::int END;
  END IF;

  IF measured_day IS NULL OR measured_day > least(plan.start_date, local_today) OR NOT isfinite(measured_day) THEN
    RAISE EXCEPTION 'Das Messdatum muss spätestens am Startdatum liegen.';
  END IF;
  IF measurement IS NULL OR measurement IN ('NaN'::numeric, 'Infinity'::numeric, '-Infinity'::numeric)
     OR measurement < 0 OR (unit = '%' AND measurement > 100)
     OR metric IS NULL OR length(metric) > 300
     OR unit IS NULL OR length(unit) > 40
     OR source IS NULL OR length(source) > 300
     OR (n IS NOT NULL AND n <= 0) THEN
    RAISE EXCEPTION 'Bitte Messwert, Indikator, Einheit und Datenquelle prüfen.';
  END IF;

  UPDATE measure_assignments
  SET baseline = measurement, baseline_date = measured_day, baseline_metric = metric,
      baseline_unit = unit, baseline_source = source, baseline_sample = n,
      baseline_from_survey = from_survey_flag, version = version + 1
  WHERE id = p_plan;

  SELECT jsonb_object_agg(k, jsonb_build_object('vorher', to_jsonb(plan)->k, 'nachher', v)) INTO changes
  FROM jsonb_each(jsonb_build_object(
    'baseline', measurement, 'baseline_date', measured_day, 'baseline_metric', metric,
    'baseline_unit', unit, 'baseline_source', source, 'baseline_sample', n, 'baseline_from_survey', from_survey_flag
  )) x(k, v);

  INSERT INTO measure_history(assignment_id, actor_id, actor_label, event, details, reason)
    SELECT p_plan, auth.uid(), u.full_name, 'Ausgangsmessung gespeichert', changes, ''
    FROM app_users u WHERE u.id = auth.uid();
END $$;

REVOKE ALL ON FUNCTION publish_slotted_inapp_survey_internal_018(uuid, date, text, text[], date, uuid[], text),
  publish_slotted_inapp_survey(uuid, date, text, text[], date, uuid[], text),
  reset_signal_inapp_survey(text), list_dismissed_signals(), set_signal_dismissed(text, boolean),
  hr_inapp_surveys(), get_slotted_inapp_survey(uuid, date, text), save_measure_baseline(uuid, integer, jsonb)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION publish_slotted_inapp_survey(uuid, date, text, text[], date, uuid[], text),
  reset_signal_inapp_survey(text), list_dismissed_signals(), set_signal_dismissed(text, boolean),
  hr_inapp_surveys(), get_slotted_inapp_survey(uuid, date, text), save_measure_baseline(uuid, integer, jsonb)
  TO authenticated;
