import { createContext, useContext } from 'react';
import type { AppUser, PermissionKey, Role } from '@/lib/supabase';

interface AuthState {
  session: import('@supabase/supabase-js').Session | null;
  profile: AppUser | null;
  permissions: PermissionKey[];
  loading: boolean;
  totpRequired: boolean;
  sessionError: string | null;
  signIn: (email: string, password: string) => Promise<{ needsTotp: boolean; error?: string }>;
  verifyTotp: (code: string) => Promise<{ error?: string }>;
  changePassword: (password: string) => Promise<{ error?: string }>;
  signOut: () => Promise<void>;
  hasRole: (...roles: Role[]) => boolean;
  hasPermission: (...permissions: PermissionKey[]) => boolean;
}

export const AuthContext = createContext<AuthState | null>(null);

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used within AuthProvider');
  return ctx;
}
