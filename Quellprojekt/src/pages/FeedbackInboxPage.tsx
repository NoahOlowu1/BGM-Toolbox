import { useEffect, useState } from 'react';
import { CATEGORY_LABELS, getErrorMessage, supabase, type Category } from '@/lib/supabase';

type FeedbackRow = {category: Category; entry_count: number};

export function FeedbackInboxPage({example}: {example?: FeedbackRow[]}) {
  const [rows, setRows] = useState<{category: Category; entry_count: number}[] | null>(null);
  const [error, setError] = useState('');
  useEffect(() => {
    if (example) return;
    let live=true;
    void supabase.rpc('feedback_aggregate').then((response) => {
      if (!live) return;
      if (response.error) setError(getErrorMessage(response.error));
      else setRows(response.data ?? []);
    });
    return ()=>{live=false;};
  }, [example]);
  const shown=example??rows;
  return <section className="space-y-4"><h1 className="text-2xl font-semibold">Feedback-Auswertung</h1>
    <p className="text-sm text-slate-600">Die Ansicht zeigt Kategorien ab der erforderlichen Mindestgruppengrösse.</p>
    {error ? <p role="alert">{error}</p> : shown === null ? <p>Laden …</p> : shown.length === 0 ? <p>Für die Auswertung liegen noch zu wenige Beiträge vor.</p>
      : <ul className="divide-y rounded-xl border bg-white">{shown.map((r) => <li className="flex justify-between p-3" key={r.category}>
        <span>{CATEGORY_LABELS[r.category]}</span><strong>{r.entry_count}</strong>
      </li>)}</ul>}
  </section>;
}
