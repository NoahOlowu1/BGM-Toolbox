import { FormEvent, useCallback, useEffect, useMemo, useState } from 'react';
import { supabase, getErrorMessage, type PermissionKey, type Role } from '@/lib/supabase';
import { useAuth } from '@/context/useAuth';

interface AppRole {
  role_key: string;
  label: string;
  data_role: Role;
  is_system: boolean;
  is_active: boolean;
  permissions: PermissionKey[];
}

interface ManagedUser {
  id: string;
  full_name: string;
  role: Role;
  team: string;
  email: string | null;
  app_role_key: string;
  position_title: string | null;
  department: string | null;
}

interface Permission {
  permission_key: PermissionKey;
  label: string;
  description: string;
}

const DATA_ROLE_LABELS: Record<Role, string> = {
  mitarbeitend: 'Mitarbeitendenportal',
  hr: 'HR-Datenzugriff',
  fuehrung: 'Führungskraft',
  admin: 'Administration (ohne HR-Datenzugriff)',
  geschaeftsleitung: 'Geschäftsleitung',
};

async function callUserAdmin(body: Record<string, string>) {
  const { data, error } = await supabase.functions.invoke('user-admin', { body });
  if (error) {
    const context = error.context;
    if (context instanceof Response) {
      const detail = await context.json() as { error?: string };
      if (detail.error) throw new Error(detail.error);
    }
    throw new Error(error.message);
  }
  if (data?.error) throw new Error(data.error);
  return data as { userId?: string; temporaryPassword?: string };
}

function isSensitiveRole(role: AppRole) {
  return role.data_role === 'hr' || role.data_role === 'admin'
    || role.permissions.includes('users.manage') || role.permissions.includes('roles.manage');
}

function UserRow({
  user,
  roles,
  currentUserId,
  onSave,
}: {
  user: ManagedUser;
  roles: AppRole[];
  currentUserId: string;
  onSave: (user: ManagedUser, changes: Pick<ManagedUser, 'app_role_key' | 'team' | 'position_title' | 'department'>) => Promise<void>;
}) {
  const [roleKey, setRoleKey] = useState(user.app_role_key);
  const [team, setTeam] = useState(user.team);
  const [positionTitle, setPositionTitle] = useState(user.position_title ?? '');
  const [department, setDepartment] = useState(user.department ?? '');
  const [busy, setBusy] = useState(false);
  const isSelf = user.id === currentUserId;

  async function submit(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    await onSave(user, { app_role_key: roleKey, team, position_title: positionTitle, department });
    setBusy(false);
  }

  return (
    <form onSubmit={submit} className="grid gap-3 border-t border-slate-100 p-4 md:grid-cols-[1.2fr_1fr_1fr_1fr_1.2fr_auto] md:items-end">
      <div className="min-w-0">
        <p className="truncate text-sm font-medium text-slate-900">{user.full_name}{isSelf ? ' (Sie)' : ''}</p>
        <p className="truncate text-xs text-slate-500">{user.email ?? 'Keine E-Mail hinterlegt'}</p>
      </div>
      <label className="text-xs font-medium text-slate-600">
        Rolle
        <select disabled={isSelf} value={roleKey} onChange={(event) => setRoleKey(event.target.value)} className="mt-1 w-full rounded-md border border-slate-300 px-2 py-2 text-sm">
          {roles.map((role) => <option key={role.role_key} value={role.role_key}>{role.label}</option>)}
        </select>
      </label>
      <label className="text-xs font-medium text-slate-600">
        Team
        <input disabled={isSelf} value={team} onChange={(event) => setTeam(event.target.value)} maxLength={120} required className="mt-1 w-full rounded-md border border-slate-300 px-2 py-2 text-sm" />
      </label>
      <label className="text-xs font-medium text-slate-600">
        Stelle
        <input disabled={isSelf} value={positionTitle} onChange={(event) => setPositionTitle(event.target.value)} maxLength={120} className="mt-1 w-full rounded-md border border-slate-300 px-2 py-2 text-sm" />
      </label>
      <label className="text-xs font-medium text-slate-600">
        Abteilung
        <input disabled={isSelf} value={department} onChange={(event) => setDepartment(event.target.value)} maxLength={120} className="mt-1 w-full rounded-md border border-slate-300 px-2 py-2 text-sm" />
      </label>
      <button type="submit" disabled={isSelf || busy} className="rounded-lg border border-slate-300 px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-50">
        {busy ? 'Speichert …' : 'Speichern'}
      </button>
    </form>
  );
}

export function UserManagementPage() {
  const { profile, hasPermission } = useAuth();
  const canManageRoles = hasPermission('roles.manage');
  const [users, setUsers] = useState<ManagedUser[]>([]);
  const [roles, setRoles] = useState<AppRole[]>([]);
  const [permissions, setPermissions] = useState<Permission[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [temporaryPassword, setTemporaryPassword] = useState<string | null>(null);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [team, setTeam] = useState('');
  const [positionTitle, setPositionTitle] = useState('');
  const [department, setDepartment] = useState('');
  const [inviteRoleKey, setInviteRoleKey] = useState('mitarbeitend');
  const [editingRoleKey, setEditingRoleKey] = useState<string | null>(null);
  const [roleLabel, setRoleLabel] = useState('');
  const [dataRole, setDataRole] = useState<Role>('mitarbeitend');
  const [rolePermissions, setRolePermissions] = useState<PermissionKey[]>([]);

  const assignableRoles = useMemo(
    () => roles.filter((role) => role.is_active && (canManageRoles || !isSensitiveRole(role))),
    [roles, canManageRoles],
  );
  const visibleUsers = canManageRoles
    ? users
    : users.filter((user) => assignableRoles.some((role) => role.role_key === user.app_role_key));

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    const [userResult, roleResult, permissionResult, rolePermissionResult] = await Promise.all([
      supabase.from('app_users')
        .select('id, full_name, role, team, email, app_role_key, position_title, department')
        .order('full_name'),
      supabase.from('app_roles')
        .select('role_key, label, data_role, is_system, is_active')
        .order('label'),
      supabase.from('app_permissions')
        .select('permission_key, label, description')
        .order('permission_key'),
      supabase.from('app_role_permissions').select('role_key, permission_key'),
    ]);

    const failed = [userResult.error, roleResult.error, permissionResult.error, rolePermissionResult.error].find(Boolean);
    if (failed) {
      setError(getErrorMessage(failed));
      setLoading(false);
      return;
    }

    const assignments = (rolePermissionResult.data ?? []) as { role_key: string; permission_key: PermissionKey }[];
    const nextRoles = ((roleResult.data ?? []) as Omit<AppRole, 'permissions'>[]).map((role) => ({
      ...role,
      permissions: assignments.filter((item) => item.role_key === role.role_key).map((item) => item.permission_key),
    }));
    setUsers((userResult.data ?? []) as ManagedUser[]);
    setRoles(nextRoles);
    setPermissions((permissionResult.data ?? []) as Permission[]);
    setInviteRoleKey((selected) => nextRoles.some((role) => role.role_key === selected && role.is_active && (canManageRoles || !isSensitiveRole(role)))
      ? selected
      : nextRoles.find((role) => role.role_key === 'mitarbeitend' && role.is_active)?.role_key ?? '');
    setLoading(false);
  }, [canManageRoles]);

  useEffect(() => {
    void load();
  }, [load]);

  async function saveUser(user: ManagedUser, changes: Pick<ManagedUser, 'app_role_key' | 'team' | 'position_title' | 'department'>) {
    setError(null);
    setNotice(null);
    try {
      await callUserAdmin({
        action: 'update',
        userId: user.id,
        roleKey: changes.app_role_key,
        team: changes.team,
        positionTitle: changes.position_title ?? '',
        department: changes.department ?? '',
      });
      setNotice(`Benutzerdaten für ${user.full_name} wurden gespeichert.`);
      await load();
    } catch (saveError) {
      setError(getErrorMessage(saveError));
    }
  }

  async function inviteUser(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    setNotice(null);
    setTemporaryPassword(null);
    try {
      const result = await callUserAdmin({
        action: 'invite',
        email,
        fullName: name,
        team,
        positionTitle,
        department,
        roleKey: inviteRoleKey,
      });
      if (!result.temporaryPassword) throw new Error('Das Konto wurde erstellt, aber es wurde kein temporäres Passwort zurückgegeben.');
      setTemporaryPassword(result.temporaryPassword);
      setNotice('Benutzerkonto erstellt. Kopieren Sie das temporäre Passwort jetzt; es wird nicht erneut angezeigt.');
      setName('');
      setEmail('');
      setTeam('');
      setPositionTitle('');
      setDepartment('');
      await load();
    } catch (inviteError) {
      setError(getErrorMessage(inviteError));
    } finally {
      setBusy(false);
    }
  }

  function editRole(role: AppRole) {
    setEditingRoleKey(role.role_key);
    setRoleLabel(role.label);
    setDataRole(role.data_role);
    setRolePermissions(role.permissions);
  }

  function newRole() {
    setEditingRoleKey(null);
    setRoleLabel('');
    setDataRole('mitarbeitend');
    setRolePermissions([]);
  }

  async function saveRole(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      const roleKey = editingRoleKey ?? `custom-${crypto.randomUUID()}`;
      const { error: saveError } = await supabase.rpc('save_app_role', {
        p_role_key: roleKey,
        p_label: roleLabel,
        p_data_role: dataRole,
        p_permissions: rolePermissions,
      });
      if (saveError) throw saveError;
      setNotice(`Rolle „${roleLabel}“ wurde gespeichert.`);
      newRole();
      await load();
    } catch (saveError) {
      setError(getErrorMessage(saveError));
    } finally {
      setBusy(false);
    }
  }

  if (loading) return <p className="text-slate-500">Lade Benutzer und Rollen …</p>;

  return (
    <div className="space-y-8">
      <header>
        <h1 className="text-2xl font-semibold text-slate-900">Benutzerverwaltung</h1>
        <p className="mt-1 text-sm text-slate-600">Benutzer werden nur auf Einladung angelegt. Stelle und Abteilung sind unabhängig von der Sicherheitsrolle.</p>
      </header>

      {error && <p role="alert" className="rounded-lg border border-red-200 bg-red-50 p-3 text-sm text-red-800">{error}</p>}
      {notice && <p role="status" className="rounded-lg border border-teal-200 bg-teal-50 p-3 text-sm text-teal-900">{notice}</p>}

      {temporaryPassword && (
        <section className="space-y-3 rounded-xl border border-amber-300 bg-amber-50 p-4">
          <h2 className="font-semibold text-amber-950">Temporäres Passwort – jetzt sicher übermitteln</h2>
          <p className="text-sm text-amber-900">Das Passwort wird nur hier einmal angezeigt. Der Benutzer muss es bei der ersten Anmeldung ändern.</p>
          <input readOnly value={temporaryPassword} onFocus={(event) => event.currentTarget.select()} aria-label="Temporäres Passwort" className="w-full rounded-lg border border-amber-300 bg-white px-3 py-2 font-mono" />
          <button type="button" onClick={() => setTemporaryPassword(null)} className="text-sm font-medium text-amber-950 underline">Passwort ausgeblendet</button>
        </section>
      )}

      <section className="rounded-xl border border-slate-200 bg-white p-5">
        <h2 className="text-lg font-semibold text-slate-900">Benutzer einladen</h2>
        <p className="mt-1 text-sm text-slate-500">Es wird ein Konto mit temporärem Passwort erstellt. Übermitteln Sie es dem Benutzer auf sicherem Weg.</p>
        <form onSubmit={inviteUser} className="mt-4 grid gap-4 sm:grid-cols-2">
          <label className="text-sm font-medium text-slate-700">Name
            <input required maxLength={160} value={name} onChange={(event) => setName(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2" />
          </label>
          <label className="text-sm font-medium text-slate-700">E-Mail
            <input required type="email" maxLength={320} value={email} onChange={(event) => setEmail(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2" />
          </label>
          <label className="text-sm font-medium text-slate-700">Team
            <input required maxLength={120} value={team} onChange={(event) => setTeam(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2" />
          </label>
          <label className="text-sm font-medium text-slate-700">Rolle
            <select required value={inviteRoleKey} onChange={(event) => setInviteRoleKey(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2">
              {assignableRoles.map((role) => <option key={role.role_key} value={role.role_key}>{role.label} · {DATA_ROLE_LABELS[role.data_role]}</option>)}
            </select>
          </label>
          <label className="text-sm font-medium text-slate-700">Stelle (optional)
            <input maxLength={120} value={positionTitle} onChange={(event) => setPositionTitle(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2" />
          </label>
          <label className="text-sm font-medium text-slate-700">Abteilung (optional)
            <input maxLength={120} value={department} onChange={(event) => setDepartment(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2" />
          </label>
          <button disabled={busy || !inviteRoleKey} className="rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-60 sm:col-span-2">
            {busy ? 'Konto wird erstellt …' : 'Benutzerkonto erstellen'}
          </button>
        </form>
      </section>

      <section className="overflow-hidden rounded-xl border border-slate-200 bg-white">
        <div className="p-5">
          <h2 className="text-lg font-semibold text-slate-900">Bestehende Benutzer</h2>
          <p className="mt-1 text-sm text-slate-500">Das eigene Konto kann hier nicht umgestellt werden.</p>
        </div>
        {visibleUsers.map((user) => (
          <UserRow key={user.id} user={user} roles={assignableRoles} currentUserId={profile?.id ?? ''} onSave={saveUser} />
        ))}
        {visibleUsers.length === 0 && <p className="border-t border-slate-100 p-5 text-sm text-slate-500">Keine Benutzerprofile gefunden.</p>}
      </section>

      {canManageRoles && (
        <section className="space-y-4 rounded-xl border border-slate-200 bg-white p-5">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div>
              <h2 className="text-lg font-semibold text-slate-900">Rollen und Berechtigungen</h2>
              <p className="mt-1 text-sm text-slate-600">Der fachliche Datenbereich ist von Verwaltungsrechten getrennt. „HR-Datenzugriff“ gewährt HR-Zugriff; die Admin-Rolle nicht.</p>
            </div>
            <button type="button" onClick={newRole} className="rounded-lg border border-slate-300 px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50">Neue Rolle</button>
          </div>

          <div className="divide-y divide-slate-100 rounded-lg border border-slate-200">
            {roles.map((role) => (
              <div key={role.role_key} className="flex flex-wrap items-center justify-between gap-3 p-3">
                <div>
                  <p className="text-sm font-medium text-slate-900">{role.label}{role.is_system ? ' · Systemrolle' : ''}</p>
                  <p className="text-xs text-slate-500">{DATA_ROLE_LABELS[role.data_role]} · {role.permissions.length} zusätzliche Berechtigungen</p>
                </div>
                {!role.is_system && (
                  <button type="button" onClick={() => editRole(role)} className="rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-700 hover:bg-slate-50">Bearbeiten</button>
                )}
              </div>
            ))}
          </div>

          <form onSubmit={saveRole} className="space-y-4 rounded-lg bg-slate-50 p-4">
            <h3 className="font-medium text-slate-900">{editingRoleKey ? `Rolle bearbeiten: ${roleLabel}` : 'Neue benutzerdefinierte Rolle'}</h3>
            <div className="grid gap-4 sm:grid-cols-2">
              <label className="text-sm font-medium text-slate-700">Rollenname
                <input required minLength={1} maxLength={80} value={roleLabel} onChange={(event) => setRoleLabel(event.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 bg-white px-3 py-2" />
              </label>
              <label className="text-sm font-medium text-slate-700">Datenbereich
                <select value={dataRole} onChange={(event) => setDataRole(event.target.value as Role)} className="mt-1 w-full rounded-lg border border-slate-300 bg-white px-3 py-2">
                  {Object.entries(DATA_ROLE_LABELS).map(([key, label]) => <option key={key} value={key}>{label}</option>)}
                </select>
              </label>
            </div>
            <fieldset className="space-y-2">
              <legend className="text-sm font-medium text-slate-700">Zusätzliche Verwaltungsrechte</legend>
              {permissions.map((permission) => (
                <label key={permission.permission_key} className="flex items-start gap-2 rounded-md bg-white p-3 text-sm">
                  <input
                    type="checkbox"
                    checked={rolePermissions.includes(permission.permission_key)}
                    onChange={(event) => setRolePermissions((current) => event.target.checked
                      ? [...current, permission.permission_key]
                      : current.filter((key) => key !== permission.permission_key))}
                    className="mt-0.5"
                  />
                  <span><span className="font-medium text-slate-800">{permission.label}</span><span className="block text-xs text-slate-500">{permission.description}</span></span>
                </label>
              ))}
            </fieldset>
            {dataRole === 'admin' && !rolePermissions.includes('users.manage') && (
              <p className="text-sm text-amber-800">Eine Administrationsrolle muss „Benutzer verwalten“ enthalten.</p>
            )}
            <div className="flex gap-2">
              <button disabled={busy} className="rounded-lg bg-teal-700 px-4 py-2 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-60">{busy ? 'Speichert …' : 'Rolle speichern'}</button>
              {editingRoleKey && <button type="button" onClick={newRole} className="rounded-lg border border-slate-300 px-4 py-2 text-sm text-slate-700">Abbrechen</button>}
            </div>
          </form>
        </section>
      )}
    </div>
  );
}
