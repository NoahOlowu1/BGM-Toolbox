import { addMonths, dateLabel, statuses, type Status } from './model';

const DAY = 86_400_000;
const dateAt = (value: number) => new Date(value).toISOString().slice(0, 10);
const after = (date: string) => dateAt(Date.parse(date) + DAY);

const monthLabel = (date: string, format: 'short' | 'long' = 'short') =>
  new Intl.DateTimeFormat('de-CH', { month: format, year: 'numeric', timeZone: 'UTC' }).format(new Date(date));

const visual: Record<Status, {bar: string; dot: string}> = {
  vorgemerkt: { bar: 'bg-slate-100 text-slate-800', dot: 'bg-slate-300' },
  zugewiesen: { bar: 'border border-sky-300 bg-sky-100 text-sky-950', dot: 'bg-sky-400' },
  laufend: { bar: 'bg-teal-700 text-white', dot: 'bg-teal-700' },
  eingefroren: { bar: 'border border-cyan-400 bg-cyan-50 text-cyan-950', dot: 'bg-cyan-500' },
  abgeschlossen: { bar: 'bg-slate-600 text-white', dot: 'bg-slate-600' },
  gestoppt: { bar: 'border border-amber-300 bg-amber-100 text-amber-950', dot: 'bg-amber-500' },
};

export type ScheduleRow = {
  id: string; title: string; team: string; owner: string; status: Status; start: string; end: string;
};

type Props = {
  start: string; months: number; current: string; rows: ScheduleRow[];
  onOpen: (id: string) => void;
};

export function Gantt({start,months,current,rows,onOpen}: Props) {
  const columns = Array.from({length:months}, (_,i) => {
    const date = addMonths(start,i);
    const cutoff = dateAt(Date.parse(addMonths(start,i+1))-DAY);
    return { date, cutoff };
  });
  const end = addMonths(start,months);
  // Use equal-width months and the exact position within each month.
  function position(date: string) {
    if (date <= start) return 0;
    if (date >= end) return 100;
    const index = columns.findIndex((col) => col.date.slice(0,7) === date.slice(0,7));
    const col = columns[index];
    return (index + (Date.parse(date)-Date.parse(col.date))/(Date.parse(after(col.cutoff))-Date.parse(col.date))) / months * 100;
  }
  const groups = [
    { title: 'Laufend und geplant', rows: rows.filter((plan) => ['laufend','zugewiesen'].includes(plan.status)) },
    { title: 'Eingefroren (pausiert)', rows: rows.filter((plan) => plan.status === 'eingefroren') },
    { title: 'Abgeschlossen und gestoppt', rows: rows.filter((plan) => ['abgeschlossen','gestoppt'].includes(plan.status)) },
  ];
  const showToday = current >= start && current < end;
  const trackGuides = () => <>
    <div aria-hidden="true" className="pointer-events-none absolute inset-0 grid" style={{gridTemplateColumns:'repeat('+months+', minmax(0,1fr))'}}>
      {columns.map((col) => <span key={col.date} className={'border-r border-slate-200 '+(col.date.slice(0,7) === current.slice(0,7) ? 'bg-teal-50/60' : '')} />)}
    </div>
    {showToday && <span aria-hidden="true" className="pointer-events-none absolute inset-y-0 z-10 border-l-2 border-rose-500/90" style={{left:position(current)+'%'}}/>}
  </>;
  return <div className="space-y-3">
    <div className="overflow-hidden rounded-xl border border-slate-200 bg-white">
      <div className="gantt-scroll max-h-[34rem] overflow-auto" tabIndex={0} aria-label="Gantt-Zeitplan horizontal verschieben">
        <div className="gantt-grid grid w-full" style={{ minWidth:168+months*96, gridTemplateColumns:'var(--gantt-label) minmax(0,1fr)' }}>
          <div className="sticky left-0 top-0 z-30 flex min-h-12 items-center border-b border-r border-slate-200 bg-slate-50 px-3 text-sm font-semibold sm:px-4">Massnahme</div>
          <div className="sticky top-0 z-20 grid border-b border-slate-200 bg-slate-50" style={{gridTemplateColumns:'repeat('+months+', minmax(0,1fr))'}}>
            {columns.map((col) => <div key={col.date} className="border-r border-slate-200 px-2 py-2">
              <p className="whitespace-nowrap text-xs font-semibold uppercase tracking-wide text-slate-700">{monthLabel(col.date)}</p>
            </div>)}
          </div>
          {groups.filter((g) => g.rows.length).map((group) => <div key={group.title} className="contents">
            <div className="sticky left-0 z-10 border-b border-r border-slate-200 bg-slate-100 px-3 py-2 text-xs font-semibold text-slate-700 sm:px-4">{group.title} <span className="ml-1 text-slate-500">{group.rows.length}</span></div>
            <div className="relative border-b border-slate-200 bg-slate-100">{trackGuides()}</div>
            {group.rows.map(plan => {
              const left = position(plan.start);
              const right = position(after(plan.end));
              const rowHeight = 'min-h-16';
              return <div key={plan.id} className="contents">
                <button type="button" id={'gantt-row-'+plan.id} aria-label={'Massnahme öffnen: '+plan.title+' · '+statuses[plan.status]+' · '+plan.team}
                  onClick={() => onOpen(plan.id)} className={'sticky left-0 z-10 flex flex-col justify-center gap-1 border-b border-r border-slate-200 px-3 py-2 text-left outline-offset-[-2px] hover:bg-teal-50 sm:px-4 '+rowHeight+' '+'bg-white'}>
                  <span className="text-sm font-semibold leading-tight text-slate-950">{plan.title}</span>
                  <span className="flex items-center gap-1.5 text-xs text-slate-600"><span aria-hidden="true" className={'h-2 w-2 shrink-0 rounded-full '+visual[plan.status].dot}/>{statuses[plan.status]} · {plan.team}</span>
                </button>
                <div className={'relative border-b border-slate-200 '+rowHeight+' '+'bg-white'}>
                  {trackGuides()}
                  {right > left && <button type="button" id={'gantt-bar-'+plan.id} aria-label={'Balken öffnen: '+plan.title} title={plan.title+' · '+dateLabel(plan.start)+' bis '+dateLabel(plan.end)}
                    onClick={() => onOpen(plan.id)}
                    className={'absolute top-3 z-[5] flex max-w-full items-center overflow-hidden rounded-md px-2 text-left text-xs font-semibold shadow-sm hover:brightness-110 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-indigo-500 '+'h-7'+' '+visual[plan.status].bar}
                    style={{left:'min('+left+'%, calc(100% - 26px))',width:'max(26px, '+(right-left)+'%)'}}>
                      <span className="truncate">{plan.title}</span>
                  </button>}
                </div>
              </div>;
            })}
          </div>)}
          {!rows.length && <p className="col-span-2 px-4 py-6 text-sm text-slate-600">Keine Massnahmen im gewählten Zeitraum.</p>}
        </div>
      </div>
    </div>
    <div className="flex flex-wrap items-center gap-x-4 gap-y-2 text-xs text-slate-600">
      {(['laufend','zugewiesen','eingefroren','abgeschlossen','gestoppt'] as const).map((key) => <span key={key} className="inline-flex items-center gap-1.5"><span className={'size-2.5 rounded-full '+visual[key].dot}/>{statuses[key]}</span>)}
      {showToday && <span className="inline-flex items-center gap-1.5"><span className="h-3 border-l-2 border-rose-500"/> Heute</span>}
    </div>
  </div>;
}
