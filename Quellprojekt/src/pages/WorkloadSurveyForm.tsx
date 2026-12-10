import { useState } from 'react';
import { supabase, getErrorMessage, CATEGORY_LABELS, type Category } from '@/lib/supabase';
import { CheckCircle2, SkipForward } from 'lucide-react';
import { detectPiiWarning } from '@/lib/bgmTools';

interface Props {
  onClose: () => void;
  submitSurvey?: (category:Category,level:number)=>Promise<void>;
}

export function WorkloadSurveyForm({ onClose, submitSurvey }: Props) {
  const [category, setCategory] = useState<Category>('arbeitslast');
  const [stressLevel, setStressLevel] = useState(3);
  const [comments, setComments] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const piiWarning = detectPiiWarning(comments);

  async function submit() {
    setBusy(true);
    setError(null);
    try {
      if (submitSurvey) await submitSurvey(category,stressLevel);
      else {
        const { error: insertError } = await supabase.from('workload_surveys').insert({
          category,stress_level:stressLevel,comments:comments.trim()||null,
        });
        if (insertError) throw insertError;
      }
      onClose();
    } catch(e) {setError(getErrorMessage(e));} finally {setBusy(false);}
  }

  return (
    <div className="fixed inset-0 bg-black/40 flex items-end sm:items-center justify-center z-50 sm:p-4">
      <div className="bg-white w-full sm:max-w-lg rounded-t-2xl sm:rounded-2xl shadow-xl p-6 sm:p-8 max-h-[90vh] overflow-y-auto">
        <h2 className="text-lg font-semibold text-slate-900 mb-2">Belastungs-Fragebogen (freiwillig)</h2>

        <div className="rounded-xl bg-amber-50 border border-amber-200 p-4 mb-6">
          <p className="text-xs text-amber-900 leading-relaxed">
            <strong>Freiwillige Rückmeldung zur Arbeitsbelastung.</strong> Deine Antworten werden in einer separaten Umfrage erfasst,
            ohne Bezug zu deiner Person oder Fehlzeit. HR sieht aggregierte Auswertungen nach Fristende bereits ab einer Antwort.
            Teilnahme ist freiwillig und jederzeit überspringbar.
          </p>
        </div>

        <form
          onSubmit={(e) => {
            e.preventDefault();
            submit();
          }}
          className="space-y-5"
        >
          <div>
            <label className="block text-sm font-medium text-slate-700 mb-2">Was belastet dich am stärksten?</label>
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
            <label className="block text-sm font-medium text-slate-700 mb-2">
              Wie stark fühlt sich das an? (1 = kaum, 5 = sehr stark)
            </label>
            <div className="flex gap-2">
              {[1, 2, 3, 4, 5].map((n) => (
                <button
                  key={n}
                  type="button"
                  onClick={() => setStressLevel(n)}
                  className={`flex-1 rounded-lg border py-2 text-sm font-medium transition-colors ${
                    stressLevel === n
                      ? 'border-teal-600 bg-teal-600 text-white'
                      : 'border-slate-300 text-slate-700 hover:bg-slate-50'
                  }`}
                >
                  {n}
                </button>
              ))}
            </div>
          </div>

          <div>
            <label className="block text-sm font-medium text-slate-700 mb-1">Kommentar (optional)</label>
            <textarea
              value={comments}
              onChange={(e) => setComments(e.target.value)}
              rows={3}
              className="w-full rounded-lg border border-slate-300 px-3 py-2 focus:outline-none focus:ring-2 focus:ring-teal-600 resize-none"
              placeholder="Möchtest du etwas genauer erklären?"
            />
            {piiWarning && (
              <p role="status" className="mt-2 rounded-lg border border-amber-300 bg-amber-50 px-3 py-2 text-xs text-amber-950">{piiWarning}</p>
            )}
          </div>

          {error && (
            <div className="rounded-lg bg-red-50 border border-red-200 px-3 py-2 text-sm text-red-700">{error}</div>
          )}

          <div className="flex flex-col gap-2 pt-2">
            <button
              type="submit"
              disabled={busy}
              className="w-full rounded-lg bg-teal-700 hover:bg-teal-800 disabled:opacity-60 text-white font-medium py-2.5 transition-colors inline-flex items-center justify-center gap-2"
            >
              <CheckCircle2 className="w-4 h-4" />
              {busy ? 'Wird gespeichert …' : 'Antwort absenden'}
            </button>
            <button
              type="button"
              onClick={onClose}
              className="w-full rounded-lg border border-slate-300 text-slate-600 py-2 hover:bg-slate-50 transition-colors inline-flex items-center justify-center gap-2 text-sm"
            >
              <SkipForward className="w-4 h-4" />
              Komplett überspringen
            </button>
          </div>
        </form>
      </div>
    </div>
  );
}
