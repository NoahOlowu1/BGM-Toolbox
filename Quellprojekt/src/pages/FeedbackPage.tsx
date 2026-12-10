import { useState } from 'react';
import { CATEGORY_LABELS, type Category } from '@/lib/supabase';
import { supabase, getErrorMessage } from '@/lib/supabase';
import { Lock, Send, CheckCircle2 } from 'lucide-react';
import { detectPiiWarning } from '@/lib/bgmTools';

export function FeedbackPage({ embedded, onClose, onSubmitFeedback }: { embedded?: boolean; onClose?: () => void; onSubmitFeedback?: (category:Category,message:string)=>Promise<void> }) {
  const [category, setCategory] = useState<Category>('arbeitslast');
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const piiWarning = detectPiiWarning(message);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (message.trim().length < 3) {
      setError('Bitte gib eine Nachricht mit mindestens 3 Zeichen ein.');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      if (onSubmitFeedback) await onSubmitFeedback(category,message.trim());
      else {
        const { error: insertError } = await supabase.from('feedback_entries').insert({category,message:message.trim()});
        if (insertError) throw insertError;
      }
      setDone(true);
    } catch(e) { setError(getErrorMessage(e)); }
    finally { setBusy(false); }
  }

  if (done) {
    return (
      <div className={embedded ? 'py-8' : 'min-h-screen bg-slate-50 flex items-center justify-center p-4'}>
        <div className={`max-w-md w-full bg-white rounded-2xl border border-slate-200 shadow-sm p-8 text-center ${embedded ? '' : ''}`}>
          <CheckCircle2 className="w-12 h-12 text-teal-600 mx-auto mb-4" />
          <h1 className="text-xl font-semibold text-slate-900 mb-2">Feedback gesendet</h1>
          <p className="text-sm text-slate-600 leading-relaxed">
            Dein Feedback wurde ohne Namensfeld erfasst.             HR sieht Kategorie und Nachricht ohne Namensfeld. Text und Zeitpunkt können trotzdem Rückschlüsse auf Personen ermöglichen.
          </p>
          {embedded && onClose && (
            <button
              onClick={onClose}
              className="mt-6 rounded-lg bg-teal-700 hover:bg-teal-800 text-white font-medium px-6 py-2.5 transition-colors"
            >
              Schliessen
            </button>
          )}
        </div>
      </div>
    );
  }

  return (
    <div className={embedded ? 'max-w-lg mx-auto py-8 px-4' : 'min-h-screen bg-slate-50 flex items-start sm:items-center justify-center p-4'}>
      <div className={`max-w-lg w-full bg-white rounded-2xl border border-slate-200 shadow-sm p-8 ${embedded ? '' : 'mt-6 sm:mt-0'}`}>
        {embedded && (
          <button onClick={onClose} className="mb-4 text-sm text-slate-500 hover:text-slate-700">
            ← Zurück
          </button>
        )}
        <div className="flex items-start gap-3 mb-6">
          <div className="inline-flex items-center justify-center w-10 h-10 rounded-xl bg-teal-50 flex-shrink-0">
            <Lock className="w-5 h-5 text-teal-700" />
          </div>
          <div>
            <h1 className="text-xl font-semibold text-slate-900">Anonymes Feedback</h1>
            <p className="text-sm text-slate-500 mt-0.5">Nicht an deine Person gebunden, keine Anmeldung nötig</p>
          </div>
        </div>

        <div className="rounded-xl bg-slate-50 border border-slate-200 p-4 mb-6">
          <p className="text-xs text-slate-600 leading-relaxed">
            <strong>Was wird gespeichert?</strong> Kategorie, Nachricht und Erfassungszeitpunkt ohne Namensfeld.
            <br />
            <strong>Was sieht HR?</strong> Kategorie und Nachricht ohne Namensfeld. Text und Zeitpunkt können trotzdem Rückschlüsse auf Personen ermöglichen.
            <br />
            Bitte keine Namen oder andere Angaben eintragen, die eine Person erkennbar machen.
          </p>
        </div>

        <form onSubmit={handleSubmit} className="space-y-5">
          <div>
            <label className="block text-sm font-medium text-slate-700 mb-2">Kategorie</label>
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2">
              {(Object.keys(CATEGORY_LABELS) as Category[]).map((cat) => (
                <button
                  key={cat}
                  type="button"
                  onClick={() => setCategory(cat)}
                  className={`rounded-lg border px-3 py-2 text-sm transition-colors ${
                    category === cat
                      ? 'border-teal-600 bg-teal-50 text-teal-800 font-medium'
                      : 'border-slate-300 text-slate-700 hover:bg-slate-50'
                  }`}
                >
                  {CATEGORY_LABELS[cat]}
                </button>
              ))}
            </div>
          </div>

          <div>
            <label htmlFor="anonymous-feedback-message" className="block text-sm font-medium text-slate-700 mb-1">Deine Nachricht</label>
            <textarea
              id="anonymous-feedback-message"
              value={message}
              onChange={(e) => setMessage(e.target.value)}
              rows={5}
              maxLength={3000}
              placeholder="Was möchtest du dem BGM-Team mitteilen?"
              className="w-full rounded-lg border border-slate-300 px-3 py-2.5 focus:outline-none focus:ring-2 focus:ring-teal-600 resize-none"
              required
            />
            <p className="text-xs text-slate-400 mt-1">{message.length}/3000 Zeichen</p>
            {piiWarning && (
              <p role="status" className="mt-2 rounded-lg border border-amber-300 bg-amber-50 px-3 py-2 text-xs text-amber-950">{piiWarning}</p>
            )}
          </div>

          {error && (
            <div className="rounded-lg bg-red-50 border border-red-200 px-3 py-2 text-sm text-red-700">{error}</div>
          )}

          <button
            type="submit"
            disabled={busy}
            className="w-full rounded-lg bg-teal-700 hover:bg-teal-800 disabled:opacity-60 text-white font-medium py-2.5 transition-colors inline-flex items-center justify-center gap-2"
          >
            <Send className="w-4 h-4" />
            {busy ? 'Wird gesendet …' : 'Anonym absenden'}
          </button>
        </form>
      </div>
    </div>
  );
}
