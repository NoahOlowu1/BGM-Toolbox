import { useEffect,useState } from 'react';
import { ClipboardList } from 'lucide-react';
import { caseStatus, surveyNames, type CaseRecord, type CaseStore } from '@/cases/model';
import { dateLabel } from '@/planning/model';
import { getErrorMessage } from '@/lib/supabase';
import { consent, MIN_GROUP_SIZE, turnout } from './surveyRules';
import { MIN_CLARIFY_RESPONSES } from '@/cases/model';
import type { SurveyIndexRow, SurveyStore } from './surveys';

const button='rounded-lg border bg-white px-3 py-2 text-sm font-medium hover:border-teal-600';

export function SurveyResults({cases, legacy, onOpenCase}:{
  cases:CaseStore; legacy:SurveyStore; onOpenCase:(id:string)=>void;
}) {
  const [records,setRecords]=useState<CaseRecord[]>();
  const [old,setOld]=useState<SurveyIndexRow[]>([]);
  const [minimum,setMinimum]=useState(MIN_GROUP_SIZE);
  const [filter,setFilter]=useState('all');
  const [query,setQuery]=useState('');
  const [error,setError]=useState('');
  const [legacyError,setLegacyError]=useState('');
  const [busy,setBusy]=useState(false);
  useEffect(()=>{
    let active=true;
    Promise.all([cases.list(),cases.minimum()]).then(([rows,n])=>{if(active){setRecords(rows);setMinimum(n);}})
      .catch(e=>{if(active)setError(getErrorMessage(e));});
    legacy.list().then(rows=>{if(active)setOld(rows);}).catch(e=>{if(active)setLegacyError(getErrorMessage(e));});
    return ()=>{active=false;};
  },[cases,legacy]);
  async function close(row:SurveyIndexRow) {
    if (!window.confirm('Befragung beenden? Danach sind keine weiteren Antworten möglich.')) return;
    setBusy(true);setLegacyError('');
    try {await (row.slot==='ideen'?legacy.ideas.close(row.id):legacy.close(row.id));setOld(await legacy.list());}
    catch(e){setLegacyError(getErrorMessage(e));}finally{setBusy(false);}
  }
  const match=(title:string,team:string,closed:boolean)=>(filter==='all'||closed===(filter==='closed')) &&
    (title+' '+team).toLocaleLowerCase('de-CH').includes(query.trim().toLocaleLowerCase('de-CH'));
  const shown=(records??[]).flatMap(r=>Object.values(r.surveys)
    .filter(s=>match(r.title,r.team,s.closed)).map(s=>({r,s}))).sort((a,b)=>Number(a.s.closed)-Number(b.s.closed)||a.s.closes_on.localeCompare(b.s.closes_on));
  const oldShown=old.filter(s=>match(s.title,s.team,s.closed));
  return <section className="space-y-4">
    <h1 className="flex items-center gap-2 text-2xl font-semibold"><ClipboardList size={22} aria-hidden="true"/> Fragebögen und Ergebnisse</h1>
    <div className="grid gap-3 rounded-xl border bg-white p-3 sm:grid-cols-2">
      <label className="text-sm">Thema oder Bereich suchen<input className="mt-1 block w-full rounded-lg border px-3 py-2" type="search" value={query} onChange={e=>setQuery(e.target.value)}/></label>
      <label className="text-sm">Status<select className="mt-1 block w-full rounded-lg border px-3 py-2" value={filter} onChange={e=>setFilter(e.target.value)}>
        <option value="all">Alle</option><option value="open">Offen</option><option value="closed">Beendet</option>
      </select></label>
    </div>
    {error && <p role="alert" className="text-sm text-red-800">{error}</p>}
    {!records && !error && <p className="text-sm text-slate-600">Fragebögen werden geladen …</p>}
    {records && !shown.length && !oldShown.length && <p className="rounded-xl border bg-white p-4 text-sm">Keine passenden Fragebögen vorhanden.</p>}
    {shown.map(({r,s})=><article key={s.id} className="flex flex-wrap items-start justify-between gap-3 rounded-xl border bg-white p-4">
      <div>
        <h2 className="font-semibold">{surveyNames[s.kind]} · {r.title}</h2>
        <p className="text-sm text-slate-700">{r.team} · Frist {dateLabel(s.closes_on)} · {s.closed?'Beendet':caseStatus(r)==='eingefroren'?'Pausiert':'Offen'}</p>
        <p className="text-sm text-slate-700">{s.closed ? s.count===null?'Mindestgrösse nicht erreicht':s.count+' Antworten' : turnout(s.count,s.kind==='clarify'?MIN_CLARIFY_RESPONSES:minimum)}</p>
      </div><button type="button" className={button} onClick={()=>onOpenCase(r.id)}>Thema öffnen</button>
    </article>)}
    {legacyError && <p role="alert" className="text-sm text-red-800">{legacyError}</p>}
    {oldShown.length>0 && <section className="space-y-2"><h2 className="text-lg font-semibold">Frühere Befragungen</h2>
      {oldShown.map(row=><details key={row.id} className="rounded-xl border bg-white p-4">
        <summary className="cursor-pointer font-medium">{row.title} · {row.team}</summary>
        <p className="my-2 text-sm">Frist {dateLabel(row.closes_on)} · {row.closed?'Beendet':'Offen'} · {row.closed ? row.responses===null?'Mindestgrösse nicht erreicht':row.responses+' Antworten' : turnout(row.responses,minimum)}</p>
        <ol className="mb-2 list-decimal space-y-1 pl-5 text-sm">{row.questions.map((q,i)=><li key={i}>{q}{row.scores && ' · '+consent(row.scores[i],row.responses)}</li>)}</ol>
        <div className="flex flex-wrap gap-2">
          {records?.some(r=>r.id===row.plan_id||r.key===row.slot) && <button type="button" className={button}
            onClick={()=>onOpenCase(records.find(r=>r.id===row.plan_id||r.key===row.slot)!.id)}>Thema öffnen</button>}
          {!row.closed && <button type="button" className={button} disabled={busy} onClick={()=>void close(row)}>Befragung beenden</button>}
        </div>
      </details>)}
    </section>}
  </section>;
}
