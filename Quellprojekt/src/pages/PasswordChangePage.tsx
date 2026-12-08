import { FormEvent, useState } from 'react';
import { useAuth } from '@/context/useAuth';

export function PasswordChangePage() {
  const { changePassword } = useAuth();
  const [password, setPassword] = useState('');
  const [confirmation, setConfirmation] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(event: FormEvent) {
    event.preventDefault();
    setError(null);
    if (password.length < 12) {
      setError('Das neue Passwort muss mindestens 12 Zeichen lang sein.');
      return;
    }
    if (password !== confirmation) {
      setError('Die Passwörter stimmen nicht überein.');
      return;
    }

    setBusy(true);
    const result = await changePassword(password);
    setBusy(false);
    if (result.error) setError(result.error);
  }

  return (
    <main className="min-h-screen bg-slate-50 px-4 py-12">
      <form onSubmit={submit} className="mx-auto max-w-md space-y-5 rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
        <div>
          <h1 className="text-xl font-semibold text-slate-900">Temporäres Passwort ersetzen</h1>
          <p className="mt-2 text-sm text-slate-600">
            Legen Sie ein persönliches Passwort fest. Erst danach wird der Zugriff auf die App freigeschaltet.
          </p>
        </div>
        <label className="block text-sm font-medium text-slate-700">
          Neues Passwort
          <input
            type="password"
            autoComplete="new-password"
            minLength={12}
            required
            value={password}
            onChange={(event) => setPassword(event.target.value)}
            className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2"
          />
        </label>
        <label className="block text-sm font-medium text-slate-700">
          Passwort wiederholen
          <input
            type="password"
            autoComplete="new-password"
            minLength={12}
            required
            value={confirmation}
            onChange={(event) => setConfirmation(event.target.value)}
            className="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2"
          />
        </label>
        {error && <p role="alert" className="text-sm text-red-700">{error}</p>}
        <button
          type="submit"
          disabled={busy}
          className="w-full rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-medium text-white hover:bg-teal-800 disabled:opacity-60"
        >
          {busy ? 'Wird gespeichert …' : 'Passwort festlegen'}
        </button>
      </form>
    </main>
  );
}
