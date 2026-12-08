import { useState } from 'react';
import { useAuth } from '@/context/useAuth';
import { ShieldCheck } from 'lucide-react';

export function LoginPage() {
  const { signIn, verifyTotp, totpRequired } = useAuth();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [code, setCode] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    if (totpRequired) {
      const res = await verifyTotp(code);
      if (res.error) setError(res.error);
    } else {
      const res = await signIn(email.trim(), password);
      if (res.error) setError(res.error);
      else if (!res.needsTotp) {
        // no TOTP factor registered for this demo user – session active
      }
    }
    setBusy(false);
  }

  return (
    <div className="min-h-screen bg-slate-50 flex items-center justify-center p-4">
      <div className="w-full max-w-md">
        <div className="text-center mb-8">
          <div className="inline-flex items-center justify-center w-14 h-14 rounded-2xl bg-teal-700 mb-4">
            <ShieldCheck className="w-7 h-7 text-white" />
          </div>
          <h1 className="text-2xl font-semibold text-slate-900">BGM-Toolbox</h1>
          <p className="text-sm text-slate-500 mt-1">Für KMU ohne eigene BGM-Abteilung</p>
        </div>

        <form onSubmit={handleSubmit} className="bg-white rounded-2xl shadow-sm border border-slate-200 p-8 space-y-5">
          {totpRequired ? (
            <>
              <div>
                <label className="block text-sm font-medium text-slate-700 mb-1">2FA-Code</label>
                <input
                  type="text"
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  placeholder="6-stelliger Code"
                  maxLength={6}
                  value={code}
                  onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))}
                  className="w-full rounded-lg border border-slate-300 px-3 py-2.5 tracking-[0.4em] text-center text-lg focus:outline-none focus:ring-2 focus:ring-teal-600"
                  required
                />
              </div>
              <p className="text-xs text-slate-500">
                Öffnen Sie Ihre Authenticator-App und geben Sie den aktuellen 6-stelligen Code ein.
              </p>
            </>
          ) : (
            <>
              <div>
                <label className="block text-sm font-medium text-slate-700 mb-1">E-Mail</label>
                <input
                  type="email"
                  autoComplete="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  className="w-full rounded-lg border border-slate-300 px-3 py-2.5 focus:outline-none focus:ring-2 focus:ring-teal-600"
                  required
                />
              </div>
              <div>
                <label className="block text-sm font-medium text-slate-700 mb-1">Passwort</label>
                <input
                  type="password"
                  autoComplete="current-password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  className="w-full rounded-lg border border-slate-300 px-3 py-2.5 focus:outline-none focus:ring-2 focus:ring-teal-600"
                  required
                />
              </div>
            </>
          )}

          {error && (
            <div className="rounded-lg bg-red-50 border border-red-200 px-3 py-2 text-sm text-red-700">{error}</div>
          )}

          <button
            type="submit"
            disabled={busy}
            className="w-full rounded-lg bg-teal-700 hover:bg-teal-800 disabled:opacity-60 text-white font-medium py-2.5 transition-colors"
          >
            {busy ? 'Bitte warten …' : totpRequired ? 'Anmelden' : 'Weiter'}
          </button>
        </form>

        <p className="text-xs text-slate-400 text-center mt-6">
          Zugang für autorisierte Personen
        </p>
      </div>
    </div>
  );
}
