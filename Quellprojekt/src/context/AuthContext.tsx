import React, { useEffect, useRef, useState } from 'react';
import { supabase, type AppUser, type PermissionKey, type Role } from '@/lib/supabase';

import { AuthContext } from './useAuth';

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [session, setSession] = useState<import('@supabase/supabase-js').Session | null>(null);
  const [profile, setProfile] = useState<AppUser | null>(null);
  const [permissions, setPermissions] = useState<PermissionKey[]>([]);
  const [loading, setLoading] = useState(true);
  const [totpRequired, setTotpRequired] = useState(false);
  const [verifiedToken, setVerifiedToken] = useState<string | null>(null);
  const [sessionError, setSessionError] = useState<string | null>(null);
  const profileLoadGeneration = useRef(0);

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session);
      if (!data.session) setLoading(false);
    });

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, newSession) => {
      (async () => {
        setSession(newSession);
        if (!newSession) {
          setProfile(null);
          setPermissions([]);
          setTotpRequired(false);
          setSessionError(null);
          setVerifiedToken(null);
          setLoading(false);
        }
      })();
    });

    return () => subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!session) return;
    const { access_token, user } = session;
    const generation = ++profileLoadGeneration.current;
    let active = true;
    void (async () => {
      setSessionError(null);
      const [profileResult, permissionResult, assurance] = await Promise.all([
        supabase.from('app_users')
          .select('id, full_name, role, team, email, app_role_key, position_title, department, must_change_password')
          .eq('id', user.id)
          .maybeSingle(),
        supabase.rpc('get_my_permissions'),
        supabase.auth.mfa.getAuthenticatorAssuranceLevel(),
      ]);
      if (!active || generation !== profileLoadGeneration.current) return;
      if (profileResult.error || permissionResult.error) {
        setProfile(null);
        setPermissions([]);
        setSessionError('Das Benutzerprofil konnte nicht geladen werden. Bitte prüfen Sie die Datenbankmigrationen.');
        setLoading(false);
        setVerifiedToken(access_token);
        return;
      }
      const baseProfile = profileResult.data as AppUser | null;
      let nextProfile = baseProfile;
      if (baseProfile) {
        const { data: role, error: roleError } = await supabase
          .from('app_roles')
          .select('label')
          .eq('role_key', baseProfile.app_role_key)
          .maybeSingle();
        if (!active || generation !== profileLoadGeneration.current) return;
        if (roleError || !role) {
          setProfile(null);
          setPermissions([]);
          setSessionError('Die zugewiesene Rolle konnte nicht geladen werden. Bitte prüfen Sie die Datenbankmigrationen.');
          setLoading(false);
          setVerifiedToken(access_token);
          return;
        }
        nextProfile = { ...baseProfile, app_role_label: role.label as string };
      }
      setProfile(nextProfile);
      setPermissions((permissionResult.data ?? []).map(({ permission_key }: { permission_key: PermissionKey }) => permission_key));
      setTotpRequired(assurance.data?.nextLevel === 'aal2' && assurance.data.currentLevel !== 'aal2');
      setSessionError(assurance.error ? 'Die Anmeldung konnte nicht geprüft werden. Bitte melden Sie sich erneut an.' : null);
      setVerifiedToken(access_token);
      setLoading(false);
    })();
    return () => { active = false; };
  }, [session]);

  async function signIn(email: string, password: string) {
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    if (error) return { needsTotp: false, error: 'Login fehlgeschlagen. Prüfen Sie E-Mail und Passwort.' };
    const { data } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
    return { needsTotp: data?.nextLevel === 'aal2' && data.currentLevel !== 'aal2' };
  }

  async function verifyTotp(code: string) {
    const { data } = await supabase.auth.mfa.listFactors();
    const factor = data?.totp?.find((item) => item.status === 'verified');
    if (!factor) return { error: 'Für dieses Konto wurde kein bestätigter Authenticator gefunden.' };
    const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId: factor.id, code });
    if (error) return { error: 'Code ungültig. Bitte erneut versuchen.' };
    return {};
  }

  async function changePassword(password: string) {
    const { error: passwordError } = await supabase.auth.updateUser({ password });
    if (passwordError) return { error: passwordError.message };

    const { error: completionError } = await supabase.rpc('complete_initial_password_change');
    if (completionError) {
      return { error: 'Das Passwort wurde geändert, aber die Freischaltung konnte nicht gespeichert werden. Bitte melden Sie sich erneut an oder wenden Sie sich an die Administration.' };
    }

    profileLoadGeneration.current += 1;
    setProfile((current) => current ? { ...current, must_change_password: false } : current);
    return {};
  }

  async function signOut() {
    await supabase.auth.signOut();
  }

  function hasRole(...roles: Role[]) {
    return !!profile && roles.includes(profile.role);
  }

  function hasPermission(...required: PermissionKey[]) {
    return required.every((permission) => permissions.includes(permission));
  }

  return (
    <AuthContext.Provider value={{ session, profile, permissions, loading: loading || (!!session && verifiedToken !== session.access_token), totpRequired, sessionError, signIn, verifyTotp, changePassword, signOut, hasRole, hasPermission }}>
      {children}
    </AuthContext.Provider>
  );
}
