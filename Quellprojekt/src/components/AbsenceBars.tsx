import { useState } from 'react';

type AbsenceGroup = { label: string; duration: string; value: number; bar: string };

const share = new Intl.NumberFormat('de-CH', { style:'percent', maximumFractionDigits:1 });

export function AbsenceBars({ groups }: { groups: AbsenceGroup[] }) {
  const [selected,setSelected] = useState<string | null>(null);
  const total = groups.reduce((sum,row) => sum+row.value,0);
  return <section id="absenzverteilung" className="min-w-0 rounded-xl border border-slate-200 bg-white p-4 sm:p-6">
    <div className="mb-4 flex flex-wrap items-baseline justify-between gap-2">
      <h2 className="text-lg font-semibold text-slate-900">Verteilung der Absenzen</h2>
      <p className="text-sm text-slate-600"><strong className="text-slate-900">{total}</strong> erfasste Fälle</p>
    </div>
    <ul className="space-y-2" aria-label="Absenzfälle nach Dauer">
      {groups.map((item) => {
        const active = selected === item.label;
        const fraction = total ? item.value/total : 0;
        return <li key={item.label}>
          <button type="button" aria-pressed={active} disabled={!total}
            onClick={() => setSelected(active ? null : item.label)}
            className={'w-full min-w-0 rounded-lg border p-3 text-left transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-teal-700 disabled:cursor-default '+(active ? 'border-teal-400 bg-teal-50' : 'border-slate-100 bg-slate-50 enabled:hover:border-slate-300')}>
            <span className="flex flex-wrap items-baseline justify-between gap-x-2 gap-y-0.5 text-sm">
              <span className="font-semibold text-slate-900">{item.label} <span className="whitespace-nowrap text-xs font-normal text-slate-600">· {item.duration}</span></span>
              <span className="shrink-0 tabular-nums text-slate-700"><strong>{item.value}</strong> · {total ? share.format(fraction) : '–'}</span>
            </span>
            <span aria-hidden="true" className="mt-2 block h-2.5 overflow-hidden rounded-full bg-slate-200">
              <span className={'block h-full rounded-full '+item.bar} style={{width:fraction*100+'%'}}/>
            </span>
          </button>
        </li>;
      })}
    </ul>
    {!total && <p className="mt-3 text-sm text-slate-600">Für die ausgewerteten Teams liegen keine Absenzfälle vor.</p>}
  </section>;
}
