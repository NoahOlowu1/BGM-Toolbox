import { ReactNode, useState } from 'react';
import { useAuth } from '@/context/useAuth';
import { LayoutDashboard, Briefcase, MessageSquare, ClipboardList, FileClock, CalendarDays, HeartPulse, LogOut, Menu, X, UserRoundCog } from 'lucide-react';
import { UpdaterControl } from '@/components/UpdaterControl';

export type View = 'dashboard' | 'feedback' | 'measures' | 'audit' | 'absences' | 'complaints' | 'surveys' | 'cases' | 'users' | 'portal';

interface Props {
  view?: View;
  setView?: (v: View) => void;
  children: ReactNode;
}

interface NavItem {
  key: string;
  label: string;
  icon: typeof LayoutDashboard;
}

export function AppShell({ view, setView, children }: Props) {
  const { profile, signOut, hasPermission } = useAuth();
  const [menuOpen, setMenuOpen] = useState(false);

  if (!profile) return null;

  const items: NavItem[] = [];
  if (profile.role === 'hr' || profile.role === 'geschaeftsleitung') {
    items.push({ key: 'cases', label: 'Themen', icon: Briefcase });
  }
  if (profile.role === 'fuehrung') {
    items.push({ key: 'cases', label: 'Mein Team', icon: Briefcase });
  }
  if (profile.role === 'geschaeftsleitung') {
    items.push({ key: 'dashboard', label: 'Dashboard', icon: LayoutDashboard });
  }
  if (profile.role === 'hr') {
    items.push(
      { key: 'dashboard', label: 'Dashboard', icon: LayoutDashboard },
      { key: 'absences', label: 'Fehlzeiten', icon: CalendarDays },
      { key: 'complaints', label: 'Beschwerden', icon: MessageSquare },
      { key: 'surveys', label: 'Rückmeldungen', icon: ClipboardList },
      { key: 'measures', label: 'Massnahmenbibliothek', icon: ClipboardList },
    );
  }
  if (hasPermission('audit.read')) {
    items.push({ key: 'audit', label: 'Audit-Log', icon: FileClock });
  }
  if (hasPermission('users.manage')) {
    items.push({ key: 'users', label: 'Benutzerverwaltung', icon: UserRoundCog });
  }
  if (profile.role === 'mitarbeitend' && hasPermission('users.manage')) {
    items.push({ key: 'portal', label: 'Mitarbeitendenportal', icon: Briefcase });
  }

  const activeKey = view==='feedback'?'surveys':view??'dashboard';

  const nav = (
    <nav className="flex flex-col gap-1">
      {items.map((item) => {
        const Icon = item.icon;
        return (
          <button
            key={item.key}
            onClick={() => {
              setView?.(item.key as View);
              setMenuOpen(false);
            }}
            className={`flex items-center gap-3 rounded-lg px-3 py-2.5 text-sm transition-colors text-left ${
              activeKey === item.key ? 'bg-teal-50 text-teal-800 font-medium' : 'text-slate-600 hover:bg-slate-100'
            }`}
          >
            <Icon className="w-4 h-4" />
            {item.label}
          </button>
        );
      })}
    </nav>
  );

  return (
    <div className="min-h-screen bg-slate-50">
      {import.meta.env.VITE_TEST_ENVIRONMENT === 'true' && (
        <div role="status" className="bg-amber-100 px-4 py-2 text-center text-sm font-semibold text-amber-950">
          TESTUMGEBUNG · Nur synthetische Daten verwenden
        </div>
      )}
      <header className="sticky top-0 z-40 bg-white border-b border-slate-200">
        <div className="max-w-7xl mx-auto px-4 sm:px-6 h-16 flex items-center justify-between">
          <div className="flex items-center gap-3">
            {items.length > 0 && (
              <button
                className="sm:hidden p-2 -ml-2 text-slate-600"
                onClick={() => setMenuOpen(!menuOpen)}
                aria-label="Menü"
              >
                {menuOpen ? <X className="w-5 h-5" /> : <Menu className="w-5 h-5" />}
              </button>
            )}
            <div className="flex items-center gap-2">
              <div className="w-8 h-8 rounded-lg bg-teal-700 flex items-center justify-center">
                <HeartPulse className="w-4 h-4 text-white" />
              </div>
              <span className="font-semibold text-slate-900 hidden sm:block">BGM-Toolbox</span>
            </div>
          </div>

          <div className="flex items-center gap-3">
            <UpdaterControl />
            <div className="text-right hidden sm:block">
              <p className="text-sm font-medium text-slate-900 leading-tight">{profile.full_name}</p>
              <p className="text-xs text-slate-500 leading-tight">
                {profile.app_role_label ?? (profile.role === 'hr'
                  ? 'HR / BGM'
                  : profile.role === 'fuehrung'
                  ? 'Führungskraft'
                  : profile.role === 'admin'
                  ? 'Admin'
                  : profile.role === 'geschaeftsleitung' ? 'Geschäftsleitung' : 'Mitarbeitende')}
              </p>
              {(profile.position_title || profile.department) && (
                <p className="text-xs text-slate-400 leading-tight">
                  {[profile.position_title, profile.department].filter(Boolean).join(' · ')}
                </p>
              )}
            </div>
            <button
              onClick={signOut}
              className="p-2 rounded-lg text-slate-500 hover:bg-slate-100 transition-colors"
              aria-label="Abmelden"
            >
              <LogOut className="w-4 h-4" />
            </button>
          </div>
        </div>
        {menuOpen && <div className="sm:hidden border-t border-slate-200 bg-white px-4 py-3">{nav}</div>}
      </header>

      <div className="max-w-7xl mx-auto px-4 sm:px-6 flex">
        <aside className="hidden sm:block w-56 flex-shrink-0 py-8 pr-6">
          <div className="sticky top-24">{nav}</div>
        </aside>
        <main className="flex-1 min-w-0 py-8">{children}</main>
      </div>
    </div>
  );
}
