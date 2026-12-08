/*
# BGM- & Präventions-Software (Schweiz) – Basisschema

1. Zweck
   BGM-Plattform für Schweizer KMU mit drei hart getrennten Datenströmen:
   - Absenzdaten (identifiziert, HR-relevant)
   - Belastungs-Fragebogen (pseudonym, freiwillig)
   - Anonymer Feedback-Kanal (völlig anonym, keine User-Referenz)

2. Neue Tabellen
   - app_users: Rollen-/Profilblatt zu auth.users (Rolle, Team, Name)
   - absences: Krankmeldungen (Zeugnis als Flag, Datei in Storage)
   - workload_surveys: Belastungs-Fragebogen, keine user_id, nur INSERT
   - feedback_entries: anonymer Kanal, keine User-Referenz, nur INSERT
   - measures: Massnahmen-Bibliothek (4 Eskalationsstufen)
   - measure_assignments: Zuweisungen mit Follow-up-Tracking
   - audit_log: Audit-Log für HR-Zugriffe
   - settings: Einstellungen (Mindestgruppengrösse, Aufbewahrungsfrist)

3. Sicherheit
   - RLS auf allen Tabellen.
   - Rollen nie über Data API änderbar (SECURITY DEFINER Helper).
   - Feedback: anonyme Inserts für anon + authenticated, kein SELECT (nur aggregierte Auswertung).
   - Storage-Bucket medical-certificates (privat) mit Own-Folder-Policies.

4. Wichtig
   - Kein JOIN zwischen absences und den beiden Pseudonym-/Anonym-Tabellen.
*/

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ================= Tabellen =================

CREATE TABLE IF NOT EXISTS app_users (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  full_name text NOT NULL,
  role text NOT NULL DEFAULT 'mitarbeitend' CHECK (role IN ('mitarbeitend', 'hr', 'fuehrung', 'admin')),
  team text NOT NULL DEFAULT 'Allgemein',
  email text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS absences (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  start_date date NOT NULL,
  days integer NOT NULL CHECK (days >= 1 AND days <= 365),
  au_degree text CHECK (au_degree IN ('keine', '25%', '50%', '75%', '100%')),
  note text,
  certificate_uploaded boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS workload_surveys (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  survey_token uuid NOT NULL DEFAULT gen_random_uuid(),
  category text NOT NULL CHECK (category IN (
    'arbeitslast', 'fuehrung', 'ergonomie', 'konflikte',
    'arbeitszeit', 'privat', 'keine_angabe'
  )),
  stress_level integer NOT NULL CHECK (stress_level BETWEEN 1 AND 5),
  comments text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS feedback_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  category text NOT NULL CHECK (category IN (
    'arbeitslast', 'fuehrung', 'ergonomie', 'konflikte',
    'arbeitszeit', 'privat', 'keine_angabe'
  )),
  message text NOT NULL CHECK (char_length(message) BETWEEN 3 AND 3000),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS measures (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  description text NOT NULL,
  level text NOT NULL CHECK (level IN ('quick_win', 'team', 'strukturell', 'extern')),
  category text NOT NULL CHECK (category IN (
    'arbeitslast', 'fuehrung', 'ergonomie', 'konflikte',
    'arbeitszeit', 'privat', 'allgemein'
  )),
  effort_time text NOT NULL,
  effort_cost text NOT NULL,
  effort_responsibility text NOT NULL,
  success_metric text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS measure_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  measure_id uuid NOT NULL REFERENCES measures(id) ON DELETE CASCADE,
  assigned_team text NOT NULL,
  status text NOT NULL DEFAULT 'zugewiesen' CHECK (status IN ('zugewiesen', 'laufend', 'abgeschlossen')),
  follow_up_date date,
  assigned_by uuid REFERENCES app_users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor uuid REFERENCES app_users(id) ON DELETE SET NULL,
  action text NOT NULL,
  target text,
  detail text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  min_group_size integer NOT NULL DEFAULT 5 CHECK (min_group_size >= 2),
  retention_months integer NOT NULL DEFAULT 60,
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO settings (id) VALUES (1) ON CONFLICT DO NOTHING;

-- ================= Rollen-Helper (SECURITY DEFINER) =================

CREATE OR REPLACE FUNCTION current_role_name()
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT role FROM app_users WHERE id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION is_hr_or_admin()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM app_users
    WHERE id = auth.uid() AND role IN ('hr', 'admin')
  );
$$;

-- ================= RLS =================

ALTER TABLE app_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE absences ENABLE ROW LEVEL SECURITY;
ALTER TABLE workload_surveys ENABLE ROW LEVEL SECURITY;
ALTER TABLE feedback_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE measures ENABLE ROW LEVEL SECURITY;
ALTER TABLE measure_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE settings ENABLE ROW LEVEL SECURITY;

-- app_users
DROP POLICY IF EXISTS "app_users_select_scoped" ON app_users;
CREATE POLICY "app_users_select_scoped" ON app_users
FOR SELECT TO authenticated
USING (
  auth.uid() = id
  OR is_hr_or_admin()
  OR current_role_name() IN ('fuehrung', 'mitarbeitend')
);

DROP POLICY IF EXISTS "app_users_insert_self" ON app_users;
CREATE POLICY "app_users_insert_self" ON app_users
FOR INSERT TO authenticated
WITH CHECK (auth.uid() = id AND role = 'mitarbeitend');

DROP POLICY IF EXISTS "app_users_no_update" ON app_users;
CREATE POLICY "app_users_no_update" ON app_users
FOR UPDATE TO authenticated
USING (false) WITH CHECK (false);

DROP POLICY IF EXISTS "app_users_no_delete" ON app_users;
CREATE POLICY "app_users_no_delete" ON app_users
FOR DELETE TO authenticated USING (false);

-- absences
DROP POLICY IF EXISTS "absences_select_own_or_hr" ON absences;
CREATE POLICY "absences_select_own_or_hr" ON absences
FOR SELECT TO authenticated
USING (auth.uid() = user_id OR is_hr_or_admin());

DROP POLICY IF EXISTS "absences_insert_own" ON absences;
CREATE POLICY "absences_insert_own" ON absences
FOR INSERT TO authenticated
WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "absences_update_own" ON absences;
CREATE POLICY "absences_update_own" ON absences
FOR UPDATE TO authenticated
USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "absences_delete_own" ON absences;
CREATE POLICY "absences_delete_own" ON absences
FOR DELETE TO authenticated
USING (auth.uid() = user_id);

-- workload_surveys: nur INSERT, kein Lesen
DROP POLICY IF EXISTS "surveys_insert_authenticated" ON workload_surveys;
CREATE POLICY "surveys_insert_authenticated" ON workload_surveys
FOR INSERT TO authenticated WITH CHECK (true);

-- feedback_entries: anonyme Inserts, auch ohne Login
DROP POLICY IF EXISTS "feedback_insert_anon_or_auth" ON feedback_entries;
CREATE POLICY "feedback_insert_anon_or_auth" ON feedback_entries
FOR INSERT TO anon, authenticated
WITH CHECK (
  category IN ('arbeitslast', 'fuehrung', 'ergonomie', 'konflikte', 'arbeitszeit', 'privat', 'keine_angabe')
  AND char_length(message) BETWEEN 3 AND 3000
);

-- measures
DROP POLICY IF EXISTS "measures_select_authenticated" ON measures;
CREATE POLICY "measures_select_authenticated" ON measures
FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS "measures_insert_hr" ON measures;
CREATE POLICY "measures_insert_hr" ON measures
FOR INSERT TO authenticated WITH CHECK (is_hr_or_admin());

DROP POLICY IF EXISTS "measures_update_hr" ON measures;
CREATE POLICY "measures_update_hr" ON measures
FOR UPDATE TO authenticated
USING (is_hr_or_admin()) WITH CHECK (is_hr_or_admin());

DROP POLICY IF EXISTS "measures_delete_hr" ON measures;
CREATE POLICY "measures_delete_hr" ON measures
FOR DELETE TO authenticated USING (is_hr_or_admin());

-- measure_assignments
DROP POLICY IF EXISTS "assignments_select_hr_fuehrung" ON measure_assignments;
CREATE POLICY "assignments_select_hr_fuehrung" ON measure_assignments
FOR SELECT TO authenticated
USING (is_hr_or_admin() OR current_role_name() = 'fuehrung');

DROP POLICY IF EXISTS "assignments_insert_hr" ON measure_assignments;
CREATE POLICY "assignments_insert_hr" ON measure_assignments
FOR INSERT TO authenticated WITH CHECK (is_hr_or_admin());

DROP POLICY IF EXISTS "assignments_update_hr" ON measure_assignments;
CREATE POLICY "assignments_update_hr" ON measure_assignments
FOR UPDATE TO authenticated
USING (is_hr_or_admin()) WITH CHECK (is_hr_or_admin());

DROP POLICY IF EXISTS "assignments_delete_hr" ON measure_assignments;
CREATE POLICY "assignments_delete_hr" ON measure_assignments
FOR DELETE TO authenticated USING (is_hr_or_admin());

-- audit_log
DROP POLICY IF EXISTS "audit_select_hr" ON audit_log;
CREATE POLICY "audit_select_hr" ON audit_log
FOR SELECT TO authenticated USING (is_hr_or_admin());

DROP POLICY IF EXISTS "audit_insert_authenticated" ON audit_log;
CREATE POLICY "audit_insert_authenticated" ON audit_log
FOR INSERT TO authenticated WITH CHECK (auth.uid() = actor);

-- settings
DROP POLICY IF EXISTS "settings_select_authenticated" ON settings;
CREATE POLICY "settings_select_authenticated" ON settings
FOR SELECT TO authenticated USING (true);

-- ================= Grants =================

GRANT SELECT ON app_users TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON absences TO authenticated;
GRANT INSERT ON workload_surveys TO authenticated;
GRANT INSERT ON feedback_entries TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON measures TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON measure_assignments TO authenticated;
GRANT SELECT, INSERT ON audit_log TO authenticated;
GRANT SELECT ON settings TO authenticated;

-- ================= Indexe =================

CREATE INDEX IF NOT EXISTS idx_absences_user ON absences(user_id);
CREATE INDEX IF NOT EXISTS idx_absences_start ON absences(start_date);
CREATE INDEX IF NOT EXISTS idx_surveys_category ON workload_surveys(category);
CREATE INDEX IF NOT EXISTS idx_feedback_category ON feedback_entries(category);
CREATE INDEX IF NOT EXISTS idx_assignments_measure ON measure_assignments(measure_id);

-- ================= Storage: Arztzeugnisse =================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('medical-certificates', 'medical-certificates', false, 10485760,
        ARRAY['application/pdf', 'image/png', 'image/jpeg'])
ON CONFLICT (id) DO NOTHING;

DROP POLICY IF EXISTS "cert_insert_own_folder" ON storage.objects;
CREATE POLICY "cert_insert_own_folder" ON storage.objects
FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'medical-certificates'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

DROP POLICY IF EXISTS "cert_select_own_or_hr" ON storage.objects;
CREATE POLICY "cert_select_own_or_hr" ON storage.objects
FOR SELECT TO authenticated
USING (
  bucket_id = 'medical-certificates'
  AND (
    (storage.foldername(name))[1] = auth.uid()::text
    OR is_hr_or_admin()
  )
);

DROP POLICY IF EXISTS "cert_delete_own" ON storage.objects;
CREATE POLICY "cert_delete_own" ON storage.objects
FOR DELETE TO authenticated
USING (
  bucket_id = 'medical-certificates'
  AND (
    (storage.foldername(name))[1] = auth.uid()::text
    OR is_hr_or_admin()
  )
);
