CREATE TABLE public.app_permissions (
  permission_key text PRIMARY KEY,
  label text NOT NULL,
  description text NOT NULL
);

CREATE TABLE public.app_roles (
  role_key text PRIMARY KEY,
  label text NOT NULL,
  data_role text NOT NULL CHECK (data_role IN ('mitarbeitend', 'hr', 'fuehrung', 'admin', 'geschaeftsleitung')),
  is_system boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT app_roles_label_not_blank CHECK (char_length(btrim(label)) BETWEEN 1 AND 80)
);

CREATE UNIQUE INDEX app_roles_label_lower_unique ON public.app_roles (lower(label));

CREATE TABLE public.app_role_permissions (
  role_key text NOT NULL REFERENCES public.app_roles(role_key) ON DELETE CASCADE,
  permission_key text NOT NULL REFERENCES public.app_permissions(permission_key) ON DELETE CASCADE,
  PRIMARY KEY (role_key, permission_key)
);

ALTER TABLE public.app_users
  ADD COLUMN app_role_key text,
  ADD COLUMN position_title text,
  ADD COLUMN department text,
  ADD COLUMN must_change_password boolean NOT NULL DEFAULT false;

INSERT INTO public.app_permissions (permission_key, label, description) VALUES
  ('users.manage', 'Benutzer verwalten', 'Benutzer einladen und Rollen sowie Profilangaben zuweisen.'),
  ('roles.manage', 'Rollen verwalten', 'Benutzerdefinierte Rollen und deren Berechtigungen verwalten.'),
  ('audit.read', 'Audit-Log einsehen', 'Protokollierte Verwaltungs- und Datenzugriffe einsehen.')
ON CONFLICT (permission_key) DO UPDATE
SET label = EXCLUDED.label, description = EXCLUDED.description;

INSERT INTO public.app_roles (role_key, label, data_role, is_system) VALUES
  ('mitarbeitend', 'Mitarbeitende', 'mitarbeitend', true),
  ('hr', 'HR / BGM', 'hr', true),
  ('fuehrung', 'Führungskraft', 'fuehrung', true),
  ('admin', 'Administration', 'admin', true),
  ('geschaeftsleitung', 'Geschäftsleitung', 'geschaeftsleitung', true)
ON CONFLICT (role_key) DO UPDATE
SET label = EXCLUDED.label, data_role = EXCLUDED.data_role, is_system = true;

INSERT INTO public.app_role_permissions (role_key, permission_key) VALUES
  ('admin', 'users.manage'),
  ('admin', 'roles.manage'),
  ('admin', 'audit.read'),
  ('hr', 'audit.read')
ON CONFLICT DO NOTHING;

UPDATE public.app_users
SET app_role_key = role
WHERE app_role_key IS NULL;

ALTER TABLE public.app_users
  ALTER COLUMN app_role_key SET NOT NULL,
  ADD CONSTRAINT app_users_app_role_key_fkey
    FOREIGN KEY (app_role_key) REFERENCES public.app_roles(role_key);

CREATE OR REPLACE FUNCTION public.has_permission(p_permission_key text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.app_users u
    JOIN public.app_role_permissions rp ON rp.role_key = u.app_role_key
    WHERE u.id = auth.uid()
      AND NOT u.must_change_password
      AND rp.permission_key = p_permission_key
  );
$$;

CREATE OR REPLACE FUNCTION public.get_my_permissions()
RETURNS TABLE (permission_key text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT rp.permission_key
  FROM public.app_users u
  JOIN public.app_role_permissions rp ON rp.role_key = u.app_role_key
  WHERE u.id = auth.uid() AND NOT u.must_change_password
  ORDER BY rp.permission_key;
$$;

CREATE OR REPLACE FUNCTION public.current_role_name()
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE WHEN must_change_password THEN NULL ELSE role END
  FROM public.app_users
  WHERE id = auth.uid();
$$;

CREATE OR REPLACE FUNCTION public.password_change_required()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.app_users
    WHERE id = auth.uid() AND must_change_password
  );
$$;

CREATE OR REPLACE FUNCTION public.is_hr_or_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.app_users
    WHERE id = auth.uid()
      AND role = 'hr'
  );
$$;

CREATE OR REPLACE FUNCTION public.save_app_role(
  p_role_key text,
  p_label text,
  p_data_role text,
  p_permissions text[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_permission text;
BEGIN
  IF p_data_role IS NULL OR p_data_role NOT IN ('mitarbeitend', 'hr', 'fuehrung', 'admin', 'geschaeftsleitung') THEN
    RAISE EXCEPTION 'Ungültiger fachlicher Berechtigungsbereich.';
  END IF;
  IF NOT public.has_permission('roles.manage') THEN
    RAISE EXCEPTION 'Nicht autorisiert.' USING ERRCODE = '42501';
  END IF;
  IF p_role_key IS NULL OR p_role_key !~ '^custom-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RAISE EXCEPTION 'Ungültiger Rollenschlüssel.';
  END IF;
  IF p_label IS NULL OR char_length(btrim(p_label)) NOT BETWEEN 1 AND 80 THEN
    RAISE EXCEPTION 'Der Rollenname muss 1 bis 80 Zeichen lang sein.';
  END IF;
  IF p_permissions IS NULL THEN
    p_permissions := ARRAY[]::text[];
  END IF;
  IF EXISTS (
    SELECT 1
    FROM unnest(p_permissions) permission
    LEFT JOIN public.app_permissions known ON known.permission_key = permission
    WHERE known.permission_key IS NULL
  ) THEN
    RAISE EXCEPTION 'Die Rolle enthält eine unbekannte Berechtigung.';
  END IF;
  IF p_data_role = 'admin' AND NOT ('users.manage' = ANY(p_permissions)) THEN
    RAISE EXCEPTION 'Eine Administrationsrolle muss Benutzer verwalten können.';
  END IF;

  INSERT INTO public.app_roles (role_key, label, data_role, is_system, created_by)
  VALUES (p_role_key, btrim(p_label), p_data_role, false, auth.uid())
  ON CONFLICT (role_key) DO UPDATE
  SET label = EXCLUDED.label, data_role = EXCLUDED.data_role
  WHERE NOT public.app_roles.is_system;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Systemrollen können nicht geändert werden.';
  END IF;

  DELETE FROM public.app_role_permissions WHERE role_key = p_role_key;
  FOREACH v_permission IN ARRAY p_permissions LOOP
    INSERT INTO public.app_role_permissions (role_key, permission_key)
    VALUES (p_role_key, v_permission);
  END LOOP;

  INSERT INTO public.audit_log (actor, action, target, detail)
  VALUES (auth.uid(), 'save_app_role', p_role_key, btrim(p_label));
END;
$$;

CREATE OR REPLACE FUNCTION public.create_invited_user_profile(
  p_user_id uuid,
  p_full_name text,
  p_email text,
  p_team text,
  p_position_title text,
  p_department text,
  p_role_key text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_role public.app_roles%ROWTYPE;
BEGIN
  IF NOT public.has_permission('users.manage') THEN
    RAISE EXCEPTION 'Nicht autorisiert.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_role
  FROM public.app_roles
  WHERE role_key = p_role_key AND is_active
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Die ausgewählte Rolle ist nicht verfügbar.';
  END IF;
  IF (v_role.data_role IN ('hr', 'admin')
      OR EXISTS (
        SELECT 1 FROM public.app_role_permissions
        WHERE role_key = p_role_key AND permission_key IN ('users.manage', 'roles.manage')
      ))
     AND NOT public.has_permission('roles.manage') THEN
    RAISE EXCEPTION 'Nur Rollenadministratoren dürfen diese Rolle zuweisen.' USING ERRCODE = '42501';
  END IF;
  IF p_user_id IS NULL OR p_full_name IS NULL OR char_length(btrim(p_full_name)) NOT BETWEEN 1 AND 160
     OR p_email IS NULL OR char_length(btrim(p_email)) > 320
     OR p_team IS NULL OR char_length(btrim(p_team)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'Benutzername, E-Mail und Team sind erforderlich.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE id = p_user_id AND lower(email) = lower(btrim(p_email))) THEN
    RAISE EXCEPTION 'Das Auth-Konto passt nicht zur angegebenen E-Mail.';
  END IF;

  INSERT INTO public.app_users (
    id, full_name, role, team, email, app_role_key, position_title, department, must_change_password
  ) VALUES (
    p_user_id, btrim(p_full_name), v_role.data_role, btrim(p_team), lower(btrim(p_email)),
    p_role_key, nullif(btrim(p_position_title), ''), nullif(btrim(p_department), ''), true
  );

  INSERT INTO public.audit_log (actor, action, target, detail)
  VALUES (auth.uid(), 'invite_user', p_user_id::text, p_role_key);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_managed_user(
  p_user_id uuid,
  p_role_key text,
  p_team text,
  p_position_title text,
  p_department text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_role public.app_roles%ROWTYPE;
  v_existing public.app_users%ROWTYPE;
  v_existing_role public.app_roles%ROWTYPE;
BEGIN
  IF NOT public.has_permission('users.manage') THEN
    RAISE EXCEPTION 'Nicht autorisiert.' USING ERRCODE = '42501';
  END IF;
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Das eigene Konto kann hier nicht umgestellt werden.';
  END IF;
  SELECT * INTO v_role
  FROM public.app_roles
  WHERE role_key = p_role_key AND is_active
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Die ausgewählte Rolle ist nicht verfügbar.';
  END IF;
  SELECT * INTO v_existing
  FROM public.app_users
  WHERE id = p_user_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Das Benutzerprofil wurde nicht gefunden.';
  END IF;
  SELECT * INTO v_existing_role
  FROM public.app_roles
  WHERE role_key = v_existing.app_role_key
  FOR SHARE;
  IF (v_role.data_role IN ('hr', 'admin')
      OR EXISTS (
        SELECT 1 FROM public.app_role_permissions
        WHERE role_key = p_role_key AND permission_key IN ('users.manage', 'roles.manage')
      )
      OR v_existing_role.data_role IN ('hr', 'admin')
      OR EXISTS (
        SELECT 1 FROM public.app_role_permissions existing_permission
        WHERE existing_permission.role_key = v_existing_role.role_key
          AND existing_permission.permission_key IN ('users.manage', 'roles.manage')
      ))
     AND NOT public.has_permission('roles.manage') THEN
    RAISE EXCEPTION 'Nur Rollenadministratoren dürfen diese Rolle zuweisen.' USING ERRCODE = '42501';
  END IF;
  IF p_team IS NULL OR char_length(btrim(p_team)) NOT BETWEEN 1 AND 120 THEN
    RAISE EXCEPTION 'Das Team muss 1 bis 120 Zeichen lang sein.';
  END IF;

  UPDATE public.app_users
  SET role = v_role.data_role,
      app_role_key = p_role_key,
      team = btrim(p_team),
      position_title = nullif(btrim(p_position_title), ''),
      department = nullif(btrim(p_department), '')
  WHERE id = p_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Das Benutzerprofil wurde nicht gefunden.';
  END IF;

  INSERT INTO public.audit_log (actor, action, target, detail)
  VALUES (auth.uid(), 'update_user_access', p_user_id::text, p_role_key);
END;
$$;

CREATE OR REPLACE FUNCTION public.complete_initial_password_change()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.app_users
  SET must_change_password = false
  WHERE id = auth.uid() AND must_change_password;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Für dieses Konto ist kein Passwortwechsel ausstehend.';
  END IF;
END;
$$;

ALTER TABLE public.app_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_role_permissions ENABLE ROW LEVEL SECURITY;

CREATE POLICY "app_roles_select_authenticated" ON public.app_roles
FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);

CREATE POLICY "app_permissions_select_authenticated" ON public.app_permissions
FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);

CREATE POLICY "app_role_permissions_select_authenticated" ON public.app_role_permissions
FOR SELECT TO authenticated USING (auth.uid() IS NOT NULL);

GRANT SELECT ON public.app_roles, public.app_permissions, public.app_role_permissions TO authenticated;

CREATE POLICY "app_users_select_user_managers" ON public.app_users
FOR SELECT TO authenticated USING (
  public.has_permission('users.manage')
  AND (
    public.has_permission('roles.manage')
    OR NOT EXISTS (
      SELECT 1
      FROM public.app_roles assigned_role
      WHERE assigned_role.role_key = app_users.app_role_key
        AND (
          assigned_role.data_role IN ('hr', 'admin')
          OR EXISTS (
            SELECT 1 FROM public.app_role_permissions assigned_permission
            WHERE assigned_permission.role_key = assigned_role.role_key
              AND assigned_permission.permission_key IN ('users.manage', 'roles.manage')
          )
        )
    )
  )
);

CREATE POLICY "audit_log_select_permission" ON public.audit_log
FOR SELECT TO authenticated USING (public.has_permission('audit.read'));

DO $$
DECLARE
  target record;
BEGIN
  FOR target IN
    SELECT schemaname, tablename
    FROM pg_tables
    WHERE schemaname = 'public'
      AND rowsecurity
      AND tablename NOT IN ('app_users', 'app_roles', 'app_permissions', 'app_role_permissions')
  LOOP
    EXECUTE format(
      'CREATE POLICY app_password_change_gate ON %I.%I AS RESTRICTIVE FOR ALL TO authenticated USING (NOT public.password_change_required()) WITH CHECK (NOT public.password_change_required())',
      target.schemaname,
      target.tablename
    );
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.has_permission(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_my_permissions() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.password_change_required() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.save_app_role(text, text, text, text[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_invited_user_profile(uuid, text, text, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_managed_user(uuid, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.complete_initial_password_change() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_user_role(uuid, text) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.has_permission(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_permissions() TO authenticated;
GRANT EXECUTE ON FUNCTION public.password_change_required() TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_app_role(text, text, text, text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_invited_user_profile(uuid, text, text, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_managed_user(uuid, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.complete_initial_password_change() TO authenticated;
