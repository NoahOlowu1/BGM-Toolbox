ALTER TABLE app_users ADD COLUMN personnel_no text CHECK (personnel_no IS NULL OR char_length(btrim(personnel_no)) BETWEEN 1 AND 32);
CREATE UNIQUE INDEX app_users_personnel_no_unique ON app_users(lower(btrim(personnel_no))) WHERE personnel_no IS NOT NULL;

ALTER TABLE absences ADD COLUMN starts_at timestamptz, ADD COLUMN ends_at timestamptz,
  ADD COLUMN work_minutes integer CHECK (work_minutes IS NULL OR work_minutes > 0),
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT clock_timestamp();
ALTER TABLE absences ADD CONSTRAINT absence_interval_check CHECK (
  (starts_at IS NULL AND ends_at IS NULL) OR (starts_at IS NOT NULL AND ends_at IS NOT NULL AND ends_at > starts_at)
);

DROP POLICY app_users_select_scoped ON app_users;
CREATE POLICY app_users_staff_read ON app_users FOR SELECT TO authenticated
  USING (auth.uid() = id OR current_role_name() = 'hr');

DROP POLICY absences_select_own_or_hr ON absences;
CREATE POLICY absences_self_or_hr_read ON absences FOR SELECT TO authenticated
  USING (auth.uid() = user_id OR current_role_name() = 'hr');
DROP POLICY absences_insert_own ON absences;
DROP POLICY absences_update_own ON absences;
DROP POLICY absences_delete_own ON absences;
REVOKE INSERT, UPDATE, DELETE ON absences FROM PUBLIC, anon, authenticated;

CREATE FUNCTION set_personnel_number(p_user uuid, p_number text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Personalnummern bearbeiten.' USING ERRCODE='42501'; END IF;
  UPDATE app_users SET personnel_no = nullif(btrim(p_number),'') WHERE id = p_user AND role = 'mitarbeitend';
  IF NOT FOUND THEN RAISE EXCEPTION 'Die Person wurde nicht gefunden.'; END IF;
  INSERT INTO audit_log(actor,action,target) VALUES(auth.uid(),'personalnummer_geaendert',p_user::text);
END $$;

CREATE FUNCTION save_hr_absence(p_user uuid, p_start timestamp, p_end timestamp, p_work_minutes int,
  p_id uuid DEFAULT NULL, p_updated timestamptz DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  begin_at timestamptz;
  end_at timestamptz;
  calendar_days int;
  saved_id uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann Fehlzeiten erfassen.' USING ERRCODE='42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM app_users WHERE id=p_user AND role='mitarbeitend') THEN RAISE EXCEPTION 'Mitarbeitendenprofil fehlt.'; END IF;
  IF p_start IS NULL OR p_end IS NULL OR NOT isfinite(p_start) OR NOT isfinite(p_end) OR p_end<=p_start THEN
    RAISE EXCEPTION 'Das Ende muss nach dem Beginn liegen.';
  END IF;
  begin_at := p_start AT TIME ZONE 'Europe/Zurich';
  end_at := p_end AT TIME ZONE 'Europe/Zurich';
  IF begin_at AT TIME ZONE 'Europe/Zurich' <> p_start OR end_at AT TIME ZONE 'Europe/Zurich' <> p_end THEN
    RAISE EXCEPTION 'Die gewählte Uhrzeit existiert am Tag der Zeitumstellung nicht.';
  END IF;
  calendar_days := (p_end-interval '1 microsecond')::date-p_start::date+1;
  IF calendar_days NOT BETWEEN 1 AND 365 OR (p_work_minutes IS NOT NULL AND
      (p_work_minutes <= 0 OR p_work_minutes > extract(epoch FROM end_at-begin_at)/60)) THEN
    RAISE EXCEPTION 'Zeitraum oder ausgefallene Arbeitsminuten prüfen.';
  END IF;
  -- Serialize overlapping corrections and inserts for the same employee.
  PERFORM 1 FROM app_users WHERE id=p_user FOR UPDATE;
  IF EXISTS (SELECT 1 FROM absences
    WHERE user_id=p_user AND id IS DISTINCT FROM p_id AND starts_at<end_at AND ends_at>begin_at) THEN
    RAISE EXCEPTION 'Für diese Person besteht bereits eine überlappende Fehlzeit.';
  END IF;
  IF p_id IS NULL THEN
    INSERT INTO absences(user_id,start_date,days,starts_at,ends_at,work_minutes)
    VALUES(p_user,p_start::date,calendar_days,begin_at,end_at,p_work_minutes) RETURNING id INTO saved_id;
  ELSE
    UPDATE absences SET start_date=p_start::date,days=calendar_days,starts_at=begin_at,ends_at=end_at,
      work_minutes=p_work_minutes, updated_at=clock_timestamp()
    WHERE id=p_id AND user_id=p_user AND updated_at=p_updated RETURNING id INTO saved_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Die Fehlzeit wurde inzwischen geändert. Bitte neu laden.'; END IF;
  END IF;
  INSERT INTO audit_log(actor,action,target) VALUES(auth.uid(),CASE WHEN p_id IS NULL THEN 'fehlzeit_erfasst' ELSE 'fehlzeit_korrigiert' END,saved_id::text);
  RETURN saved_id;
END $$;

CREATE TABLE employee_complaints (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES app_users(id) ON DELETE CASCADE,
  category text NOT NULL CHECK (category IN ('arbeitsorganisation','zusammenarbeit','arbeitsumfeld','sicherheit','sonstiges')),
  subject text NOT NULL CHECK (char_length(btrim(subject)) BETWEEN 3 AND 120),
  message text NOT NULL CHECK (char_length(btrim(message)) BETWEEN 10 AND 3000),
  status text NOT NULL DEFAULT 'neu' CHECK (status IN ('neu','in_bearbeitung','abgeschlossen')),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX employee_complaints_staff ON employee_complaints(user_id,created_at DESC);
ALTER TABLE employee_complaints ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON employee_complaints FROM PUBLIC, anon, authenticated;

CREATE FUNCTION submit_employee_complaint(p_category text,p_subject text,p_message text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE c uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Diese Funktion steht Mitarbeitenden zur Verfügung.' USING ERRCODE='42501'; END IF;
  INSERT INTO employee_complaints(user_id,category,subject,message)
    VALUES(auth.uid(),p_category,btrim(p_subject),btrim(p_message)) RETURNING id INTO c;
  RETURN c;
END $$;

CREATE FUNCTION my_employee_complaints()
RETURNS TABLE (id uuid,category text,subject text,message text,status text,created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT c.id,c.category,c.subject,c.message,c.status,c.created_at FROM employee_complaints c
  WHERE c.user_id=auth.uid() AND current_role_name()='mitarbeitend' ORDER BY c.created_at DESC,c.id;
$$;

CREATE FUNCTION hr_employee_complaints()
RETURNS TABLE (id uuid,category text,subject text,message text,status text,created_at timestamptz,
  full_name text, personnel_no text, team text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT c.id,c.category,c.subject,c.message,c.status,c.created_at,u.full_name,u.personnel_no,u.team
  FROM employee_complaints c JOIN app_users u ON u.id=c.user_id
  WHERE current_role_name()='hr' ORDER BY c.created_at DESC,c.id;
$$;

CREATE FUNCTION set_employee_complaint_status(p_id uuid,p_status text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann den Status bearbeiten.' USING ERRCODE='42501'; END IF;
  UPDATE employee_complaints SET status=p_status WHERE id=p_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Beschwerde nicht gefunden.'; END IF;
  INSERT INTO audit_log(actor,action,target) VALUES(auth.uid(),'beschwerdestatus_geaendert',p_id::text);
END $$;

CREATE FUNCTION employee_running_measures()
RETURNS TABLE (id uuid,title text,team text,start_date date,end_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT a.id,m.title,a.assigned_team,a.start_date,a.end_date
  FROM app_users u JOIN measure_assignments a ON (lower(btrim(a.assigned_team))=lower(btrim(u.team))
    OR lower(btrim(a.assigned_team)) IN ('gesamtbetrieb','alle bereiche'))
  JOIN measures m ON m.id=a.measure_id
  WHERE u.id=auth.uid() AND u.role='mitarbeitend' AND a.status='laufend'
    AND (a.start_date IS NULL OR a.start_date <= timezone('Europe/Zurich',now())::date)
  ORDER BY a.end_date NULLS LAST,m.title;
$$;

REVOKE EXECUTE ON FUNCTION set_personnel_number(uuid,text), save_hr_absence(uuid,timestamp,timestamp,int,uuid,timestamptz),
  submit_employee_complaint(text,text,text), my_employee_complaints(), hr_employee_complaints(),
  set_employee_complaint_status(uuid,text), employee_running_measures() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION set_personnel_number(uuid,text), save_hr_absence(uuid,timestamp,timestamp,int,uuid,timestamptz),
  submit_employee_complaint(text,text,text), my_employee_complaints(), hr_employee_complaints(),
  set_employee_complaint_status(uuid,text), employee_running_measures() TO authenticated;
