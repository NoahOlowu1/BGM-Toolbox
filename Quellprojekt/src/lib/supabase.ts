import { createClient } from '@supabase/supabase-js';

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL as string;
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string;

export const backendConfigured = Boolean(supabaseUrl && supabaseAnonKey);
export const supabase = createClient(supabaseUrl || 'https://demo.invalid', supabaseAnonKey || 'offline-demo', {
  auth: { persistSession: backendConfigured, autoRefreshToken: backendConfigured, detectSessionInUrl: backendConfigured },
});

export type Role = 'mitarbeitend' | 'hr' | 'fuehrung' | 'admin' | 'geschaeftsleitung';
export type PermissionKey = 'users.manage' | 'roles.manage' | 'audit.read';

export interface AppUser {
  id: string;
  full_name: string;
  role: Role;
  team: string;
  email: string | null;
  app_role_key: string;
  position_title: string | null;
  department: string | null;
  must_change_password: boolean;
  app_role_label?: string;
}

export const CATEGORIES = [
  'arbeitslast',
  'fuehrung',
  'ergonomie',
  'konflikte',
  'arbeitszeit',
  'privat',
  'keine_angabe',
] as const;

export type Category = (typeof CATEGORIES)[number];

export const CATEGORY_LABELS: Record<Category, string> = {
  arbeitslast: 'Arbeitslast',
  fuehrung: 'Führung',
  ergonomie: 'Ergonomie',
  konflikte: 'Konflikte',
  arbeitszeit: 'Arbeitszeit',
  privat: 'Privates',
  keine_angabe: 'Keine Angabe',
};

export const LEVEL_LABELS: Record<string, string> = {
  quick_win: 'Quick Win',
  team: 'Team',
  strukturell: 'Strukturell',
  extern: 'Extern',
};

export function getErrorMessage(error: unknown): string {
  if (error && typeof error === 'object' && 'message' in error && typeof (error as { message: unknown }).message === 'string') {
    return (error as { message: string }).message;
  }
  return 'Ein unerwarteter Fehler ist aufgetreten. Bitte versuchen Sie es erneut.';
}
