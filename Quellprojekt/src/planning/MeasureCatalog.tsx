import { cloneElement, useId, useState, type ReactElement } from 'react';
import { MeasureSteps } from '@/cases/MeasureSteps';
import { categoryLabels, levelLabels, needsOnlyId, type Measure } from './catalog';

const input = 'w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 focus:border-teal-700 focus:outline-none focus:ring-2 focus:ring-teal-200 disabled:bg-slate-100';
const primary = 'inline-flex items-center justify-center gap-2 rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50';
const secondary = 'inline-flex items-center justify-center gap-2 rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50';
const surface = 'rounded-xl border border-slate-200 bg-white p-4 sm:p-5';
function Field({ label, children }: { label: string; children: ReactElement<{id?:string}> }) {
  const id = useId();
  return <div className="space-y-1.5"><label htmlFor={id} className="block text-sm font-medium text-slate-700">{label}</label>{cloneElement(children,{id})}</div>;
}
export function Catalog({ measures, onPlan, focusId }: { measures: Measure[]; onPlan: (id: string) => void; focusId?: string | null }) {
  const [query,setQuery] = useState('');
  const [category,setCategory] = useState('');
  const [level,setLevel] = useState('');
  const [compare,setCompare] = useState<string[]>([]);
  const filtered = measures.filter((m) => m.id!==needsOnlyId&&(!category || m.category === category) && (!level || m.level === level) &&
    (m.title+' '+m.description+' '+m.design.setting).toLowerCase().includes(query.toLowerCase().trim()));
  const matches = compare.map((id) => measures.find((m) => m.id === id)).filter((m): m is Measure => !!m);
  return <section className="space-y-4">
    <header><h1 className="text-3xl font-semibold tracking-tight">Massnahmenbibliothek</h1><p className="mt-1 text-sm text-slate-600">{measures.filter((m)=>m.id!==needsOnlyId).length} Praxisvorschläge für Restaurants</p></header>
    <div className={surface+' grid gap-3 sm:grid-cols-3'}>
      <Field label="Suchen"><input className={input} value={query} onChange={(e) => setQuery(e.target.value)} placeholder="z. B. Küche, Hitze oder Pausen"/></Field>
      <Field label="Thema"><select className={input} value={category} onChange={(e) => setCategory(e.target.value)}><option value="">Alle Themen</option>{Object.entries(categoryLabels).map(([k,v]) => <option key={k} value={k}>{v}</option>)}</select></Field>
      <Field label="Stufe"><select className={input} value={level} onChange={(e) => setLevel(e.target.value)}><option value="">Alle Stufen</option>{Object.entries(levelLabels).map(([k,v]) => <option key={k} value={k}>{v}</option>)}</select></Field>
    </div>
    {matches.length > 0 && <div className={surface}><h2 className="mb-3 font-semibold">Vergleich ({matches.length}/3)</h2>
      <div className="grid gap-3 sm:grid-cols-3">{matches.map((m) => <div key={m.id} className="rounded-lg bg-slate-50 p-3 text-sm">
        <strong>{m.title}</strong><p>{m.design.setting} · {levelLabels[m.level]}</p><p>{m.effort_time} · {m.effort_cost}</p>
        <p className="mt-1">{m.design.outcome || m.success_metric}</p><p className="mt-1 text-xs">{m.design.interval} · {m.effort_responsibility}</p>
        <button className={secondary+' mt-2'} onClick={() => setCompare((ids) => ids.filter((id) => id !== m.id))}>Aus Vergleich entfernen</button></div>)}</div></div>}
    <div className="grid gap-3 xl:grid-cols-2">
      {filtered.map(m => <article className={surface+(focusId === m.id ? ' ring-2 ring-teal-600' : '')} key={m.id}>
        <p className="mb-1 text-xs font-medium text-teal-800">{categoryLabels[m.category]} · {levelLabels[m.level]} · {m.design.setting}</p>
        <h2 className="font-semibold">{m.title}</h2>
        <p className="mt-1 text-sm text-slate-600">{m.description}</p>
        <p className="mt-2 text-xs text-slate-600">{m.effort_time} · {m.effort_cost}</p>
        <details className="my-3 text-sm" open={focusId === m.id || undefined}><summary className="cursor-pointer font-medium">Meilensteine, Zwischenziele und Wirkung</summary>
          <div className="mt-3 space-y-3">
            <p>{m.effort_responsibility}{m.design.guide && ' · Pilotdauer ca. '+m.design.guide.days+' Tage'}</p>
            <MeasureSteps steps={m.design.steps} guide={m.design.guide} preview/>
          </div>
        </details>
        <div className="flex flex-wrap gap-2"><button className={primary} onClick={() => onPlan(m.id)}>Als Thema starten</button>
          <button className={secondary} disabled={compare.length >= 3 && !compare.includes(m.id)} aria-pressed={compare.includes(m.id)} onClick={() => setCompare((ids) => ids.includes(m.id) ? ids.filter((id) => id !== m.id) : [...ids, m.id])}>{compare.includes(m.id) ? 'Aus Vergleich entfernen' : 'Vergleichen'}</button></div>
      </article>)}
    </div>
    {!filtered.length && <p>Keine passenden Massnahmen gefunden.</p>}
  </section>;
}
