-- 017: Security-Hardening für audit_log + Korrektur optionaler Felder in Baseline & Bedarfsentscheid

-- 1. Direkten Client-Schreibzugriff auf audit_log sperren (nur SECURITY DEFINER RPCs dürfen schreiben)
DROP POLICY IF EXISTS "audit_insert_authenticated" ON audit_log;
REVOKE INSERT, UPDATE, DELETE ON audit_log FROM PUBLIC, anon, authenticated;

-- 2. Manuelle Ausgangsmessung: optionale Stichprobengrösse (sample = NULL) wie im UI vorgesehen erlauben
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
      baseline_from_survey = survey, version = version + 1
  WHERE id = p_plan;

  SELECT jsonb_object_agg(k, jsonb_build_object('vorher', to_jsonb(plan)->k, 'nachher', v)) INTO changes
  FROM jsonb_each(jsonb_build_object(
    'baseline', measurement, 'baseline_date', measured_day, 'baseline_metric', metric,
    'baseline_unit', unit, 'baseline_source', source, 'baseline_sample', n, 'baseline_from_survey', survey
  )) x(k, v);

  INSERT INTO measure_history(assignment_id, actor_id, actor_label, event, details, reason)
    SELECT p_plan, auth.uid(), u.full_name, 'Ausgangsmessung gespeichert', changes, ''
    FROM app_users u WHERE u.id = auth.uid();
END $$;

REVOKE ALL ON FUNCTION save_measure_baseline(uuid, integer, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION save_measure_baseline(uuid, integer, jsonb) TO authenticated;
