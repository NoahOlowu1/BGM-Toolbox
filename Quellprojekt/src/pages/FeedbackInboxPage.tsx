import { useEffect, useState } from 'react';
import { CATEGORY_LABELS, getErrorMessage, supabase, type Category } from '@/lib/supabase';

type FeedbackRow = {category: Category; entry_count: number};
type FeedbackMessage = {id: string; category: Category; message: string; created_at: string};

export function FeedbackInboxPage({example}: {example?: FeedbackRow[]}) {
  const [rows, setRows] = useState<FeedbackRow[] | null>(null);
  const [messages, setMessages] = useState<FeedbackMessage[] | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    if (example) return;
    let live=true;
    void Promise.all([
      supabase.rpc('feedback_aggregate'),
      supabase.rpc('feedback_detailed'),
    ]).then(([aggregate, detailed]) => {
      if (!live) return;
      const failure = aggregate.error ?? detailed.error;
      if (failure) {
        setError(getErrorMessage(failure));
        return;
      }
      setRows(aggregate.data ?? []);
      setMessages(detailed.data ?? []);
    });
    return ()=>{live=false;};
  }, [example]);
  const shown=example??rows;
  return <section className="space-y-4"><h1 className="text-2xl font-semibold">Feedback-Auswertung</h1>
    {!example && <p className="text-sm text-amber-900">Die Beiträge sind keinem Benutzerkonto zugeordnet. Angaben im Freitext können trotzdem Rückschlüsse auf Personen ermöglichen.</p>}
    {error ? <p role="alert">{error}</p> : shown === null ? <p>Laden …</p> : shown.length === 0 ? <p>Noch keine anonymen Rückmeldungen vorhanden.</p>
      : <ul className="divide-y rounded-xl border bg-white">{shown.map((r) => <li className="flex justify-between p-3" key={r.category}>
        <span>{CATEGORY_LABELS[r.category]}</span><strong>{r.entry_count}</strong>
      </li>)}</ul>}
    {!example && messages && <section className="space-y-3">
      <h2 className="text-lg font-semibold">Einzelne Rückmeldungen</h2>
      {messages.length === 0 ? <p className="text-sm text-slate-600">Noch keine Rückmeldungen vorhanden.</p>
        : <ul className="space-y-3">{messages.map((item) => <li key={item.id} className="rounded-xl border bg-white p-4">
          <div className="mb-2 flex items-center justify-between gap-3 text-xs text-slate-500">
            <span>{CATEGORY_LABELS[item.category]}</span>
            <time dateTime={item.created_at}>{new Date(item.created_at).toLocaleString('de-CH')}</time>
          </div>
          <p className="whitespace-pre-wrap text-sm text-slate-800">{item.message}</p>
        </li>)}</ul>}
    </section>}
  </section>;
}
