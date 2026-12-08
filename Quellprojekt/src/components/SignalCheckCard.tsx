import { useState } from 'react';
import { ArrowRight, CheckCircle2, Eye, Flag } from 'lucide-react';
import { signalSlotFor, signalTitleFor, type SignalItem } from './signals';

const PRIORITY_META: Record<
  number,
  { label: string; icon: typeof Flag; badge: string; cardBorder: string }
> = {
  1: {
    label: 'Zeitnah angehen',
    icon: Flag,
    badge: 'bg-red-50 text-red-700 border-red-200',
    cardBorder: 'border-slate-200 border-l-4 border-l-red-400',
  },
  2: {
    label: 'Empfohlen',
    icon: Eye,
    badge: 'bg-blue-50 text-blue-700 border-blue-200',
    cardBorder: 'border-slate-200 border-l-4 border-l-blue-400',
  },
  3: {
    label: 'Beobachten',
    icon: CheckCircle2,
    badge: 'bg-slate-100 text-slate-600 border-slate-200',
    cardBorder: 'border-slate-200',
  },
};

export function SignalCheckCard({signal, caseId, dismissed, onOpenCase, onTreat, onToggleDismiss}: {
  signal: SignalItem; caseId?: string; dismissed: boolean;
  onOpenCase: (id:string)=>void; onTreat?: (signal:SignalItem)=>void;
  onToggleDismiss?: (slot:string,next:boolean)=>Promise<void>;
}) {
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState('');
  const meta=PRIORITY_META[signal.priority] ?? PRIORITY_META[3];
  const Icon=meta.icon;
  async function dismiss() {
    if (!onToggleDismiss) return;
    setBusy(true); setError('');
    try { await onToggleDismiss(signalSlotFor(signal),!dismissed); }
    catch { setError('Der Hinweis konnte nicht gespeichert werden.'); }
    finally { setBusy(false); }
  }
  return <article className={'space-y-2 rounded-xl border bg-white p-4 '+meta.cardBorder}>
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h3 className="font-semibold">{signalTitleFor(signal)}</h3>
      <span className={'inline-flex items-center gap-1 rounded-full border px-2 py-1 text-xs font-medium '+meta.badge}><Icon size={13} aria-hidden="true"/> {meta.label}</span>
    </div>
    <p className="text-sm text-slate-700">{signal.detail}</p>
    <div className="flex flex-wrap items-center gap-3">
      {!dismissed && (caseId || onTreat) && <button type="button" className="inline-flex items-center gap-2 rounded-lg bg-teal-700 px-3 py-2 text-sm font-semibold text-white"
        onClick={()=>caseId ? onOpenCase(caseId) : onTreat?.(signal)}>{caseId?'Thema öffnen':'Behandeln'} <ArrowRight size={14} aria-hidden="true"/></button>}
      {onToggleDismiss && !caseId && <button type="button" disabled={busy} className="text-sm text-slate-700 underline" onClick={()=>void dismiss()}>
        {dismissed?'Wieder anzeigen':'Als geprüft markieren'}</button>}
    </div>
    {error && <p className="text-sm text-red-800" role="alert">{error}</p>}
  </article>;
}
