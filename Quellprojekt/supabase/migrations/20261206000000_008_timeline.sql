-- Preserve previous assignments and keep access to operational plans separate from general administration.
ALTER TABLE app_users DROP CONSTRAINT app_users_role_check;
ALTER TABLE app_users ADD CONSTRAINT app_users_role_check
  CHECK (role IN ('mitarbeitend','hr','fuehrung','admin','geschaeftsleitung'));

ALTER TABLE measures ADD COLUMN design jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE measure_assignments DROP CONSTRAINT measure_assignments_status_check;
ALTER TABLE measure_assignments ADD CONSTRAINT measure_assignments_status_check
  CHECK (status IN ('vorgemerkt','zugewiesen','laufend','abgeschlossen','gestoppt'));
ALTER TABLE measure_assignments
  ADD COLUMN responsible text NOT NULL DEFAULT '',
  ADD COLUMN start_date date,
  ADD COLUMN end_date date,
  ADD COLUMN goal text NOT NULL DEFAULT '',
  ADD COLUMN custom_steps text NOT NULL DEFAULT '',
  ADD COLUMN delivery_indicator text NOT NULL DEFAULT '',
  ADD COLUMN outcome_indicator text NOT NULL DEFAULT '',
  ADD COLUMN baseline numeric CHECK (baseline >= 0),
  ADD COLUMN baseline_date date,
  ADD COLUMN target numeric CHECK (target >= 0),
  ADD COLUMN hours numeric NOT NULL DEFAULT 0 CHECK (hours >= 0),
  ADD COLUMN hourly_rate numeric NOT NULL DEFAULT 60 CHECK (hourly_rate >= 0),
  ADD COLUMN external_cost numeric NOT NULL DEFAULT 0 CHECK (external_cost >= 0),
  ADD COLUMN recurring_cost numeric NOT NULL DEFAULT 0 CHECK (recurring_cost >= 0),
  ADD COLUMN months integer NOT NULL DEFAULT 1 CHECK (months >= 0),
  ADD COLUMN actual_cost numeric CHECK (actual_cost >= 0),
  ADD COLUMN change_reason text NOT NULL DEFAULT '',
  ADD COLUMN version integer NOT NULL DEFAULT 0;

CREATE TABLE measure_reviews (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id uuid NOT NULL REFERENCES measure_assignments(id) ON DELETE RESTRICT,
  due_on date NOT NULL,
  kind text NOT NULL CHECK (kind IN ('monatlich','abschluss')),
  evaluated_at timestamptz,
  progress text NOT NULL DEFAULT '',
  planned_result text NOT NULL DEFAULT '',
  implementation numeric CHECK (implementation >= 0),
  outcome numeric CHECK (outcome >= 0),
  sample integer CHECK (sample > 0),
  measured_on date,
  source text NOT NULL DEFAULT '',
  reasons text NOT NULL DEFAULT '',
  next_step text NOT NULL DEFAULT '',
  owner text NOT NULL DEFAULT '',
  decision text NOT NULL DEFAULT '' CHECK (decision IN ('','Weiterführen','Anpassen','Pausieren','Ausweiten','Abschliessen')),
  UNIQUE (assignment_id, due_on, kind)
);

CREATE TABLE measure_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id uuid NOT NULL REFERENCES measure_assignments(id) ON DELETE RESTRICT,
  actor_id uuid,
  actor_label text NOT NULL,
  occurred_at timestamptz NOT NULL DEFAULT now(),
  event text NOT NULL,
  details jsonb NOT NULL,
  reason text NOT NULL DEFAULT ''
);
CREATE INDEX measure_history_assignment ON measure_history(assignment_id, occurred_at);

ALTER TABLE measure_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE measure_history ENABLE ROW LEVEL SECURITY;
DROP POLICY "assignments_select_hr_fuehrung" ON measure_assignments;
DROP POLICY "assignments_insert_hr" ON measure_assignments;
DROP POLICY "assignments_update_hr" ON measure_assignments;
DROP POLICY "assignments_delete_hr" ON measure_assignments;
REVOKE INSERT, UPDATE, DELETE ON measure_assignments FROM PUBLIC, anon, authenticated;
REVOKE ALL ON measure_reviews, measure_history FROM PUBLIC, anon, authenticated;
GRANT SELECT ON measure_assignments, measure_reviews, measure_history TO authenticated;
CREATE POLICY "plan_read" ON measure_assignments FOR SELECT TO authenticated
  USING (current_role_name() IN ('hr','geschaeftsleitung'));
CREATE POLICY "review_read" ON measure_reviews FOR SELECT TO authenticated
  USING (current_role_name() IN ('hr','geschaeftsleitung'));
CREATE POLICY "history_read" ON measure_history FOR SELECT TO authenticated
  USING (current_role_name() IN ('hr','geschaeftsleitung'));

-- Preserve the date of any legacy follow-up; old records can be filled in from the new UI.
INSERT INTO measure_reviews (assignment_id, due_on, kind)
SELECT id, follow_up_date, 'monatlich' FROM measure_assignments WHERE follow_up_date IS NOT NULL;

CREATE FUNCTION public.save_measure_plan(p jsonb, expected_id uuid DEFAULT NULL, expected_version integer DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  previous measure_assignments;
  value measure_assignments;
  saved measure_assignments;
  changes jsonb;
  dates date[] := ARRAY[]::date[];
  month_date date;
  position integer;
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
       OR value.end_date IS DISTINCT FROM previous.end_date OR value.follow_up_date IS DISTINCT FROM previous.follow_up_date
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

  IF saved.status NOT IN ('vorgemerkt','gestoppt') AND saved.follow_up_date IS NOT NULL THEN
    IF saved.end_date IS NULL THEN
      dates := ARRAY[saved.follow_up_date];
    ELSE
      FOR position IN 0..120 LOOP
        month_date := (saved.follow_up_date + make_interval(months => position))::date;
        EXIT WHEN month_date >= saved.end_date;
        dates := array_append(dates, month_date);
      END LOOP;
      INSERT INTO measure_reviews (assignment_id, due_on, kind)
      VALUES (saved.id, saved.end_date, 'abschluss') ON CONFLICT DO NOTHING;
    END IF;
    INSERT INTO measure_reviews (assignment_id, due_on, kind)
    SELECT saved.id, d, 'monatlich' FROM unnest(dates) d ON CONFLICT DO NOTHING;
  END IF;
  DELETE FROM measure_reviews WHERE assignment_id = saved.id AND evaluated_at IS NULL
    AND NOT ((kind = 'monatlich' AND due_on = ANY(dates)) OR
      (kind = 'abschluss' AND saved.status NOT IN ('vorgemerkt','gestoppt') AND due_on IS NOT DISTINCT FROM saved.end_date));

  SELECT coalesce(jsonb_object_agg(k, jsonb_build_object('vorher', to_jsonb(previous)->k, 'nachher', v)), '{}'::jsonb)
  INTO changes FROM jsonb_each(to_jsonb(saved)) AS x(k,v)
  WHERE k NOT IN ('id','version','created_at','assigned_by','change_reason') AND (to_jsonb(previous)->k) IS DISTINCT FROM v;
  IF changes <> '{}'::jsonb THEN
    INSERT INTO measure_history (assignment_id, actor_id, actor_label, event, details, reason)
    VALUES (saved.id, auth.uid(), actor_name, CASE WHEN expected_id IS NULL THEN 'Angelegt' ELSE 'Planung geändert' END, changes, saved.change_reason);
  END IF;
  RETURN saved.id;
END $$;

CREATE FUNCTION public.evaluate_measure_review(review_id uuid, p jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  saved measure_reviews;
  value measure_reviews;
  parent_id uuid;
  parent_status text;
  measure_unit text;
  actor_name text;
  changes jsonb;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR/BGM kann Meilensteine evaluieren.' USING ERRCODE = '42501'; END IF;
  SELECT full_name INTO actor_name FROM app_users WHERE id = auth.uid();
  SELECT assignment_id INTO parent_id FROM measure_reviews WHERE id = review_id;
  SELECT a.status, m.design->>'unit' INTO parent_status, measure_unit
    FROM measure_assignments a JOIN measures m ON a.measure_id = m.id WHERE a.id = parent_id FOR UPDATE OF a;
  IF NOT FOUND OR parent_status IN ('gestoppt','vorgemerkt') THEN RAISE EXCEPTION 'Diese Evaluation steht nicht zur Verfügung.'; END IF;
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

REVOKE ALL ON FUNCTION public.save_measure_plan(jsonb,uuid,integer), public.evaluate_measure_review(uuid,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_measure_plan(jsonb,uuid,integer), public.evaluate_measure_review(uuid,jsonb) TO authenticated;

-- Only aggregated data can leave the feedback and survey data streams.
REVOKE EXECUTE ON FUNCTION feedback_detailed_min_group(), feedback_total_count() FROM PUBLIC, anon, authenticated;
CREATE OR REPLACE FUNCTION feedback_aggregate()
RETURNS TABLE (category text, entry_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT f.category, count(*) FROM feedback_entries f
  WHERE is_hr_or_admin() GROUP BY f.category
  HAVING count(*) >= greatest(5,(SELECT min_group_size FROM settings WHERE id = 1));
$$;
CREATE OR REPLACE FUNCTION survey_aggregate()
RETURNS TABLE (category text, response_count bigint, avg_stress numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT s.category, count(*), round(avg(s.stress_level),1) FROM workload_surveys s
  WHERE is_hr_or_admin() GROUP BY s.category
  HAVING count(*) >= greatest(5,(SELECT min_group_size FROM settings WHERE id = 1));
$$;

DROP FUNCTION pattern_suggestions();
CREATE FUNCTION pattern_suggestions()
RETURNS TABLE (source text, team text, priority integer, pattern text, detail text, suggested_measure_ids uuid[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
WITH threshold AS (
  SELECT greatest(5,min_group_size) AS n FROM settings WHERE id = 1
), streaks AS (
  SELECT u.team, count(DISTINCT a.user_id) FILTER (WHERE a.days <= 3) AS people_short,
    count(DISTINCT a.user_id) FILTER (WHERE a.days > 10) AS people_long,
    count(*) FILTER (WHERE a.days <= 3) AS short_count, count(*) FILTER (WHERE a.days > 10) AS long_count
  FROM absences a JOIN app_users u ON u.id = a.user_id
  WHERE a.start_date BETWEEN current_date-60 AND current_date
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
  SELECT m.id FROM measures m WHERE m.category = ANY(s.categories)
  ORDER BY CASE WHEN s.pattern = 'langzeit' AND m.category = 'allgemein' THEN 0
    WHEN m.level = 'strukturell' THEN 0 WHEN m.level = 'team' THEN 1 ELSE 2 END, m.title LIMIT 3
) FROM signals s WHERE current_role_name() = 'hr';
$$;
REVOKE ALL ON FUNCTION pattern_suggestions() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION pattern_suggestions() TO authenticated;

-- Retire the earlier recommendation endpoint and scope the remaining absence statistics.
DROP FUNCTION IF EXISTS absence_patterns();
CREATE OR REPLACE FUNCTION absence_stats()
RETURNS TABLE (team text, employee_count bigint, absence_days integer, total_absence_count bigint,
  short_term_count bigint, long_term_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT t.team, count(DISTINCT t.id), coalesce(sum(a.days),0)::integer, count(DISTINCT a.id),
    count(DISTINCT a.id) FILTER (WHERE a.days <= 3), count(DISTINCT a.id) FILTER (WHERE a.days > 10)
  FROM app_users t LEFT JOIN absences a ON a.user_id = t.id AND a.start_date BETWEEN current_date-90 AND current_date
  WHERE t.role = 'mitarbeitend' AND current_role_name() = 'hr'
  GROUP BY t.team
  HAVING count(DISTINCT t.id) >= greatest(5,(SELECT min_group_size FROM settings WHERE id = 1))
  ORDER BY t.team;
$$;
