import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Content-Type': 'application/json',
};

type UserAdminRequest =
  | {
      action: 'invite';
      email: string;
      fullName: string;
      team: string;
      positionTitle: string;
      department: string;
      roleKey: string;
    }
  | {
      action: 'update';
      userId: string;
      team: string;
      positionTitle: string;
      department: string;
      roleKey: string;
    };

function response(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

function requiredText(value: unknown, label: string, maxLength: number): string {
  if (typeof value !== 'string' || value.trim().length === 0 || value.trim().length > maxLength) {
    throw new Error(`${label} ist ungültig.`);
  }
  return value.trim();
}

function optionalText(value: unknown, label: string, maxLength: number): string {
  if (value === undefined || value === null || value === '') return '';
  if (typeof value !== 'string' || value.trim().length > maxLength) {
    throw new Error(`${label} ist ungültig.`);
  }
  return value.trim();
}

function randomIndex(max: number): number {
  const limit = Math.floor(256 / max) * max;
  const byte = new Uint8Array(1);
  do crypto.getRandomValues(byte); while (byte[0] >= limit);
  return byte[0] % max;
}

function temporaryPassword(length = 24): string {
  const groups = [
    'ABCDEFGHJKLMNPQRSTUVWXYZ',
    'abcdefghijkmnopqrstuvwxyz',
    '23456789',
    '!@#$%*-_',
  ];
  const alphabet = groups.join('');
  const characters = groups.map((group) => group[randomIndex(group.length)]);
  while (characters.length < length) characters.push(alphabet[randomIndex(alphabet.length)]);

  for (let index = characters.length - 1; index > 0; index -= 1) {
    const swapIndex = randomIndex(index + 1);
    [characters[index], characters[swapIndex]] = [characters[swapIndex], characters[index]];
  }
  return characters.join('');
}

const supabaseUrl = Deno.env.get('SUPABASE_URL');
const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (request.method !== 'POST') return response(405, { error: 'Methode nicht erlaubt.' });
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error('Required Supabase environment variables are missing.');
    return response(500, { error: 'Die Benutzerverwaltung ist nicht vollständig konfiguriert.' });
  }

  const authorization = request.headers.get('Authorization');
  if (!authorization?.startsWith('Bearer ')) {
    return response(401, { error: 'Anmeldung erforderlich.' });
  }

  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userResult, error: authError } = await callerClient.auth.getUser(authorization.slice(7));
  if (authError || !userResult.user) return response(401, { error: 'Sitzung ungültig. Bitte erneut anmelden.' });

  const { data: canManageUsers, error: permissionError } = await callerClient.rpc('has_permission', {
    p_permission_key: 'users.manage',
  });
  if (permissionError) {
    console.error('Could not verify user-management permission:', permissionError.message);
    return response(500, { error: 'Die Berechtigung konnte nicht geprüft werden.' });
  }
  if (!canManageUsers) return response(403, { error: 'Keine Berechtigung zur Benutzerverwaltung.' });

  let body: UserAdminRequest;
  try {
    body = await request.json() as UserAdminRequest;
  } catch {
    return response(400, { error: 'Ungültige Anfrage.' });
  }

  if (!body || typeof body !== 'object') return response(400, { error: 'Ungültige Anfrage.' });
  if (body.action !== 'invite' && body.action !== 'update') {
    return response(400, { error: 'Unbekannte Aktion.' });
  }

  try {
    const roleKey = requiredText(body.roleKey, 'Rolle', 100);
    const { data: role, error: roleError } = await serviceClient
      .from('app_roles')
      .select('role_key, data_role, is_active')
      .eq('role_key', roleKey)
      .eq('is_active', true)
      .maybeSingle();
    if (roleError) {
      console.error('Could not load assigned role:', roleError.message);
      return response(500, { error: 'Die ausgewählte Rolle konnte nicht geladen werden.' });
    }
    if (!role) return response(400, { error: 'Die ausgewählte Rolle ist nicht verfügbar.' });

    const { data: rolePermissions, error: rolePermissionsError } = await serviceClient
      .from('app_role_permissions')
      .select('permission_key')
      .eq('role_key', roleKey);
    if (rolePermissionsError) {
      console.error('Could not load assigned role permissions:', rolePermissionsError.message);
      return response(500, { error: 'Die Rollenberechtigungen konnten nicht geladen werden.' });
    }

    const grantsAdministration = role.data_role === 'hr'
      || role.data_role === 'admin'
      || (rolePermissions ?? []).some(({ permission_key }) => permission_key === 'users.manage' || permission_key === 'roles.manage');
    if (grantsAdministration) {
      const { data: canManageRoles, error: rolePermissionCheckError } = await callerClient.rpc('has_permission', {
        p_permission_key: 'roles.manage',
      });
      if (rolePermissionCheckError) {
        console.error('Could not verify role-management permission:', rolePermissionCheckError.message);
        return response(500, { error: 'Die Rollenberechtigung konnte nicht geprüft werden.' });
      }
      if (!canManageRoles) {
        return response(403, { error: 'Nur Rollenadministratoren dürfen diese Rolle zuweisen.' });
      }
    }

    if (body.action === 'update') {
      const userId = requiredText(body.userId, 'Benutzer-ID', 64);
      const team = requiredText(body.team, 'Team', 120);
      const positionTitle = optionalText(body.positionTitle, 'Stelle', 120);
      const department = optionalText(body.department, 'Abteilung', 120);
      const { error: updateError } = await callerClient.rpc('update_managed_user', {
        p_user_id: userId,
        p_role_key: roleKey,
        p_team: team,
        p_position_title: positionTitle,
        p_department: department,
      });
      if (updateError) return response(400, { error: updateError.message });
      return response(200, { success: true });
    }

    const email = requiredText(body.email, 'E-Mail', 320).toLowerCase();
    const fullName = requiredText(body.fullName, 'Name', 160);
    const team = requiredText(body.team, 'Team', 120);
    const positionTitle = optionalText(body.positionTitle, 'Stelle', 120);
    const department = optionalText(body.department, 'Abteilung', 120);
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return response(400, { error: 'Bitte eine gültige E-Mail-Adresse eingeben.' });
    }

    const password = temporaryPassword();
    const { data: createdUser, error: createError } = await serviceClient.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: fullName },
    });
    if (createError || !createdUser.user) {
      return response(createError?.status === 422 ? 409 : 400, {
        error: createError?.message ?? 'Das Auth-Konto konnte nicht angelegt werden.',
      });
    }

    const { error: profileError } = await callerClient.rpc('create_invited_user_profile', {
      p_user_id: createdUser.user.id,
      p_full_name: fullName,
      p_email: email,
      p_team: team,
      p_position_title: positionTitle,
      p_department: department,
      p_role_key: roleKey,
    });
    if (profileError) {
      const { error: rollbackError } = await serviceClient.auth.admin.deleteUser(createdUser.user.id);
      if (rollbackError) {
        console.error('Failed to remove auth user after profile creation failed:', rollbackError.message);
      }
      return response(400, { error: profileError.message });
    }

    return response(201, {
      userId: createdUser.user.id,
      temporaryPassword: password,
    });
  } catch (error) {
    return response(400, { error: error instanceof Error ? error.message : 'Ungültige Anfrage.' });
  }
});
