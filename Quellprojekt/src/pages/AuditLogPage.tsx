import { useEffect, useState } from 'react';
import { supabase, getErrorMessage } from '@/lib/supabase';
import { FileClock } from 'lucide-react';

interface AuditEntry {
  id: string;
  actor: string | null;
  action: string;
  target: string | null;
  detail: string | null;
  created_at: string;
}

const ACTION_LABELS: Record<string, string> = {
  view_absence_list: 'Absenzenliste eingesehen',
  view_certificate: 'Arztzeugnis geöffnet',
  view_employee_absences: 'Absenzen einer Person eingesehen',
  view_feedback: 'Anonymen Feedback-Kanal geöffnet',
  create_measure: 'Massnahme erstellt',
  assign_measure: 'Massnahme zugewiesen',
  delete_measure_plan: 'Massnahme gelöscht',
};

export function AuditLogPage() {
  const [entries, setEntries] = useState<AuditEntry[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    (async () => {
      const { data, error: err } = await supabase
        .from('audit_log')
        .select('id, actor, action, target, detail, created_at')
        .order('created_at', { ascending: false })
        .limit(100);
      if (err) setError(getErrorMessage(err));
      else setEntries((data ?? []) as AuditEntry[]);
      setLoading(false);
    })();
  }, []);

  if (loading) return <p className="text-slate-500">Lade Audit-Log …</p>;
  if (error) return <p className="text-red-600">{error}</p>;

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-slate-900">Audit-Log</h1>
        <p className="text-sm text-slate-500">Wer hat wann auf welche sensiblen Daten zugegriffen (letzte 100 Einträge)</p>
      </div>

      {entries.length === 0 ? (
        <div className="flex items-start gap-3 bg-slate-100 border border-slate-200 rounded-xl p-4">
          <FileClock className="w-4 h-4 text-slate-500 flex-shrink-0 mt-0.5" />
          <p className="text-sm text-slate-600">Noch keine Zugriffe protokolliert.</p>
        </div>
      ) : (
        <div className="bg-white rounded-xl border border-slate-200 divide-y divide-slate-100">
          {entries.map((e) => (
            <div key={e.id} className="p-4 flex flex-wrap justify-between gap-2">
              <div>
                <p className="text-sm font-medium text-slate-900">{ACTION_LABELS[e.action] ?? e.action}</p>
                <p className="text-xs text-slate-500">
                  {e.target ? `Betroffen: ${e.target}` : ''}
                  {e.detail ? ` · ${e.detail}` : ''}
                </p>
              </div>
              <span className="text-xs text-slate-400 self-center">
                {new Date(e.created_at).toLocaleString('de-CH', { dateStyle: 'short', timeStyle: 'short' })}
              </span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
