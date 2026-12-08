ALTER TABLE absences ALTER COLUMN days DROP NOT NULL;
ALTER TABLE absences DROP CONSTRAINT absences_days_check;
ALTER TABLE absences ADD CONSTRAINT absences_days_check CHECK (days>=1);
ALTER TABLE absences DROP CONSTRAINT absence_interval_check;
ALTER TABLE absences ADD CONSTRAINT absence_interval_check CHECK (
  (starts_at IS NULL AND ends_at IS NULL AND days IS NOT NULL) OR
  (starts_at IS NOT NULL AND (
    (ends_at IS NULL AND days IS NULL) OR
    (ends_at IS NOT NULL AND ends_at > starts_at AND days IS NOT NULL)
  ))
);
CREATE INDEX absences_open_staff ON absences(user_id,starts_at) WHERE starts_at IS NOT NULL AND ends_at IS NULL;

CREATE OR REPLACE FUNCTION save_hr_absence(p_user uuid, p_start timestamp, p_end timestamp, p_work_minutes int,
  p_id uuid DEFAULT NULL, p_updated timestamptz DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  begin_at timestamptz;
  end_at timestamptz;
  calendar_days int;
  saved_id uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Fehlzeiten erfassen.' USING ERRCODE='42501'; END IF;
  PERFORM 1 FROM app_users WHERE id=p_user AND role='mitarbeitend' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Mitarbeitendenprofil fehlt.'; END IF;
  IF p_start IS NULL OR NOT isfinite(p_start) THEN RAISE EXCEPTION 'Bitte einen gültigen Beginn angeben.'; END IF;
  IF p_end IS NOT NULL AND (NOT isfinite(p_end) OR p_end<=p_start) THEN RAISE EXCEPTION 'Das Ende muss nach dem Beginn liegen.'; END IF;
  begin_at := p_start AT TIME ZONE 'Europe/Zurich';
  end_at := p_end AT TIME ZONE 'Europe/Zurich';
  IF begin_at AT TIME ZONE 'Europe/Zurich' <> p_start OR end_at AT TIME ZONE 'Europe/Zurich' <> p_end THEN
    RAISE EXCEPTION 'Die gewählte Uhrzeit existiert am Tag der Zeitumstellung nicht.';
  END IF;
  IF end_at IS NULL AND begin_at>clock_timestamp() THEN
    RAISE EXCEPTION 'Eine laufende Fehlzeit darf nicht in der Zukunft beginnen.';
  END IF;
  calendar_days := (p_end-interval '1 microsecond')::date-p_start::date+1;
  IF calendar_days<1 OR (p_work_minutes IS NOT NULL AND
      (p_work_minutes <= 0 OR p_work_minutes > extract(epoch FROM coalesce(end_at,clock_timestamp())-begin_at)/60)) THEN
    RAISE EXCEPTION 'Zeitraum oder ausgefallene Arbeitsminuten prüfen.';
  END IF;
  IF EXISTS (SELECT 1 FROM absences
    WHERE user_id=p_user AND id IS DISTINCT FROM p_id AND starts_at IS NOT NULL
      AND tstzrange(starts_at,ends_at) && tstzrange(begin_at,end_at)) THEN
    RAISE EXCEPTION 'Für diese Person besteht bereits eine überlappende Fehlzeit.';
  END IF;
  IF p_id IS NULL THEN
    INSERT INTO absences(user_id,start_date,days,starts_at,ends_at,work_minutes)
    VALUES(p_user,p_start::date,calendar_days,begin_at,end_at,p_work_minutes) RETURNING id INTO saved_id;
  ELSE
    UPDATE absences SET start_date=p_start::date,days=calendar_days,starts_at=begin_at,ends_at=end_at,
      work_minutes=p_work_minutes,updated_at=clock_timestamp()
    WHERE id=p_id AND user_id=p_user AND updated_at=p_updated RETURNING id INTO saved_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Die Fehlzeit wurde inzwischen geändert. Bitte neu laden.'; END IF;
  END IF;
  INSERT INTO audit_log(actor,action,target) VALUES(auth.uid(),CASE WHEN p_id IS NULL THEN 'fehlzeit_erfasst' ELSE 'fehlzeit_korrigiert' END,saved_id::text);
  RETURN saved_id;
END $$;

DROP FUNCTION absence_stats();
CREATE FUNCTION absence_stats()
RETURNS TABLE (team text,employee_count bigint,absence_days integer,total_absence_count bigint,
  short_term_count bigint,long_term_count bigint,open_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  WITH bounds AS (SELECT timezone('Europe/Zurich',now())::date AS today)
  SELECT t.team,count(DISTINCT t.id),
    coalesce(sum(least(b.today,a.last_day)-greatest(b.today-89,a.start_date)+1) FILTER (WHERE a.id IS NOT NULL),0)::integer,
    count(a.id),count(a.id) FILTER (WHERE a.days<=3),count(a.id) FILTER (WHERE a.days>10),count(a.id) FILTER (WHERE a.days IS NULL)
  FROM app_users t CROSS JOIN bounds b
  LEFT JOIN LATERAL (
    SELECT ab.id,ab.start_date,ab.days,coalesce(ab.start_date+ab.days-1,b.today) AS last_day
    FROM absences ab WHERE ab.user_id=t.id AND ab.start_date<=b.today
      AND coalesce(ab.start_date+ab.days-1,b.today)>=b.today-89
  ) a ON true
  WHERE t.role='mitarbeitend' AND current_role_name()='hr'
  GROUP BY t.team
  HAVING count(DISTINCT t.id)>=greatest(5,(SELECT min_group_size FROM settings WHERE id=1))
  ORDER BY t.team;
$$;
REVOKE ALL ON FUNCTION absence_stats() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION absence_stats() TO authenticated;

CREATE OR REPLACE FUNCTION pattern_suggestions()
RETURNS TABLE (source text, team text, priority integer, pattern text, detail text, suggested_measure_ids uuid[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
WITH threshold AS (
  SELECT greatest(5,min_group_size) AS n FROM settings WHERE id = 1
), streaks AS (
  SELECT u.team, count(DISTINCT a.user_id) FILTER (WHERE a.days <= 3) AS people_short,
    count(DISTINCT a.user_id) FILTER (WHERE a.days > 10) AS people_long,
    count(*) FILTER (WHERE a.days <= 3) AS short_count, count(*) FILTER (WHERE a.days > 10) AS long_count
  FROM absences a JOIN app_users u ON u.id = a.user_id
  WHERE a.start_date BETWEEN timezone('Europe/Zurich',now())::date-60 AND timezone('Europe/Zurich',now())::date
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
  SELECT m.id FROM measures m WHERE m.category = ANY(s.categories) AND m.id<>'76370000-0000-4000-8000-000000000014'
  ORDER BY CASE WHEN s.pattern = 'langzeit' AND m.category = 'allgemein' THEN 0
    WHEN m.level = 'strukturell' THEN 0 WHEN m.level = 'team' THEN 1 ELSE 2 END, m.title LIMIT 3
) FROM signals s WHERE current_role_name() = 'hr';
$$;

ALTER TABLE measure_assignments ADD COLUMN needs_topic text CHECK (needs_topic IN ('allgemein','arbeitszeit','arbeitslast','ergonomie','fuehrung','konflikte','privat')),
  ADD COLUMN baseline_metric text, ADD COLUMN baseline_unit text,
  ADD COLUMN baseline_source text, ADD COLUMN baseline_sample integer CHECK (baseline_sample>0),
  ADD COLUMN baseline_from_survey boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION get_slotted_inapp_survey(p_plan uuid,p_month date,p_slot text)
RETURNS TABLE(id uuid,title text,questions text[],closes_on date,recipients bigint,responses int,scores int[],closed boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=public,pg_temp AS $$
  SELECT s.id,s.title,s.questions,s.closes_on,s.recipients,s.responses,s.scores,s.closed
  FROM hr_inapp_surveys() s WHERE s.plan_id=p_plan AND (p_slot='ausgang' OR s.agenda_month=p_month)
    AND s.slot IS NOT DISTINCT FROM p_slot;
$$;

CREATE FUNCTION save_measure_baseline(p_plan uuid,p_version integer,p jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  plan measure_assignments;
  measurement numeric;
  measured_day date;
  metric text;
  unit text;
  source text;
  n integer;
  survey boolean:=coalesce((p->>'survey')::boolean,false);
  changes jsonb;
  local_today date:=timezone('Europe/Zurich',now())::date;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Ausgangsmessungen bearbeiten.' USING ERRCODE='42501'; END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id=p_plan FOR UPDATE;
  IF NOT FOUND OR plan.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION 'Die Planung wurde inzwischen geändert. Bitte neu laden.'; END IF;
  IF plan.start_date IS NULL OR plan.status NOT IN ('zugewiesen','laufend') OR plan.measure_id='76370000-0000-4000-8000-000000000014' THEN
    RAISE EXCEPTION 'Die Ausgangsmessung braucht eine geplante Massnahme.';
  END IF;
  IF survey THEN
    SELECT h.scores[1],least(s.closes_on,(s.closed_at AT TIME ZONE 'Europe/Zurich')::date),s.questions[1],h.responses
      INTO measurement,measured_day,metric,n
    FROM hr_inapp_surveys() h JOIN inapp_surveys s ON s.id=h.id
    WHERE h.plan_id=p_plan AND h.slot='ausgang' AND h.scores IS NOT NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'Der abgeschlossene Fragebogen braucht genügend Antworten.'; END IF;
    unit:='%';
    source:='Portal-Fragebogen';
  ELSE
    measurement:=(p->>'value')::numeric;
    measured_day:=(p->>'day')::date;
    metric:=nullif(btrim(p->>'metric'),'');
    unit:=nullif(btrim(p->>'unit'),'');
    source:=nullif(btrim(p->>'source'),'');
    n:=(p->>'sample')::int;
  END IF;
  IF measured_day IS NULL OR measured_day>least(plan.start_date,local_today) OR NOT isfinite(measured_day) THEN
    RAISE EXCEPTION 'Das Messdatum muss spätestens am Startdatum liegen.';
  END IF;
  IF measurement IS NULL OR measurement IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric)
    OR measurement<0 OR (unit='%' AND measurement>100) OR metric IS NULL OR length(metric)>300
    OR unit IS NULL OR length(unit)>40 OR source IS NULL OR length(source)>300 OR n<=0 THEN
    RAISE EXCEPTION 'Bitte Messwert, Indikator, Einheit und Datenquelle prüfen.';
  END IF;
  UPDATE measure_assignments SET baseline=measurement,baseline_date=measured_day,baseline_metric=metric,baseline_unit=unit,
    baseline_source=source,baseline_sample=n,baseline_from_survey=survey,version=version+1 WHERE id=p_plan;
  SELECT jsonb_object_agg(k,jsonb_build_object('vorher',to_jsonb(plan)->k,'nachher',v)) INTO changes
  FROM jsonb_each(jsonb_build_object('baseline',measurement,'baseline_date',measured_day,'baseline_metric',metric,
    'baseline_unit',unit,'baseline_source',source,'baseline_sample',n,'baseline_from_survey',survey)) x(k,v);
  INSERT INTO measure_history(assignment_id,actor_id,actor_label,event,details,reason)
    SELECT p_plan,auth.uid(),u.full_name,'Ausgangsmessung gespeichert',changes,'' FROM app_users u WHERE u.id=auth.uid();
END $$;
REVOKE ALL ON FUNCTION save_measure_baseline(uuid,integer,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION save_measure_baseline(uuid,integer,jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION publish_slotted_inapp_survey(p_plan uuid,p_month date,p_title text,p_questions text[],p_end date,p_people uuid[],p_slot text)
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
  IF p_slot='ausgang' THEN
    IF plan.status<>'zugewiesen' OR plan.start_date IS NULL OR p_end>=plan.start_date
      OR plan.measure_id='76370000-0000-4000-8000-000000000014' THEN
      RAISE EXCEPTION 'Die Antwortfrist muss vor dem geplanten Start liegen.';
    END IF;
  ELSIF p_slot IS NOT NULL THEN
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



ALTER FUNCTION save_measure_plan(jsonb,uuid,integer) RENAME TO save_measure_plan_internal_015;
CREATE FUNCTION save_measure_plan(p jsonb,expected_id uuid DEFAULT NULL,expected_version integer DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE plan measure_assignments; saved uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann die Planung bearbeiten.' USING ERRCODE='42501'; END IF;
  SELECT * INTO plan FROM measure_assignments WHERE id=expected_id FOR UPDATE;
  IF plan.baseline_source IS NOT NULL AND (
      (p->>'baseline')::numeric IS DISTINCT FROM plan.baseline OR
      (p->>'baseline_date')::date IS DISTINCT FROM plan.baseline_date OR
      (p->>'start_date')::date<plan.baseline_date) THEN
    RAISE EXCEPTION 'Bitte die Ausgangsmessung in der Datenerhebung anpassen.';
  END IF;
  IF p->>'status'='laufend' AND EXISTS (
    SELECT 1 FROM inapp_surveys s WHERE s.assignment_id=expected_id AND s.slot='ausgang' AND s.closed_at IS NULL
      AND s.closes_on>=timezone('Europe/Zurich',now())::date
  ) THEN RAISE EXCEPTION 'Schliesse zuerst den Fragebogen zur Ausgangsmessung.'; END IF;
  saved:=save_measure_plan_internal_015(p,expected_id,expected_version);
  IF p ? 'needs_topic' THEN
    UPDATE measure_assignments SET needs_topic=nullif(btrim(p->>'needs_topic'),'') WHERE id=saved;
  END IF;
  RETURN saved;
END $$;
REVOKE ALL ON FUNCTION save_measure_plan_internal_015(jsonb,uuid,integer),save_measure_plan(jsonb,uuid,integer)
  FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION save_measure_plan(jsonb,uuid,integer) TO authenticated;
