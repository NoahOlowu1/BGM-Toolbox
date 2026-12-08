import React, { useEffect, useState } from 'react';
import { supabase, type AppUser, type Role } from '@/lib/supabase';

import { AuthContext } from './useAuth';

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [session, setSession] = useState<import('@supabase/supabase-js').Session | null>(null);
  const [profile, setProfile] = useState<AppUser | null>(null);
  const [loading, setLoading] = useState(true);
  const [totpRequired, setTotpRequired] = useState(false);
  const [verifiedToken, setVerifiedToken] = useState<string | null>(null);
  const [sessionError, setSessionError] = useState<string | null>(null);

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
          setTotpRequired(false);
          setLoading(false);
        }
      })();
    });

    return () => subscription.unsubscribe();
  }, []);

  useEffect(() => {
    if (!session) return;
    const { access_token, user } = session;
    let active = true;
    void (async () => {
      setSessionError(null);
      const [profileResult, assurance] = await Promise.all([
        supabase.from('app_users').select('id, full_name, role, team, email').eq('id', user.id).maybeSingle(),
        supabase.auth.mfa.getAuthenticatorAssuranceLevel(),
      ]);
      if (!active) return;
      setProfile((profileResult.data as AppUser | null) ?? null);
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

  async function signOut() {
    await supabase.auth.signOut();
  }

  function hasRole(...roles: Role[]) {
    return !!profile && roles.includes(profile.role);
  }

  return (
    <AuthContext.Provider value={{ session, profile, loading: loading || (!!session && verifiedToken !== session.access_token), totpRequired, sessionError, signIn, verifyTotp, signOut, hasRole }}>
      {children}
    </AuthContext.Provider>
  );
}
