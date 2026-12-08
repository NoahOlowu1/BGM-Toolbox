import { useState } from 'react';
import { ChevronLeft, ChevronRight, Download, Printer } from 'lucide-react';
import { Gantt, type ScheduleRow } from '@/planning/Gantt';
import { addMonths, statuses, today } from '@/planning/model';
import { downloadFile } from '@/lib/bgmTools';
import { casePhase, caseStatus, phases, type CaseRecord } from './model';

const button='inline-flex items-center gap-1 rounded-lg border bg-white px-2.5 py-2 text-sm hover:border-teal-600';

export function CaseTimeline({records,writable,onSelectCase,onNewCase}: {
  records: CaseRecord[]; writable: boolean; onSelectCase:(id:string)=>void; onNewCase?:()=>void;
}) {
  const day=today();
  const month=day.slice(0,7)+'-01';
  const [start,setStart]=useState(month);
  const [months,setMonths]=useState(6);
  const [team,setTeam]=useState('');
  const [status,setStatus]=useState('');
  const end=addMonths(start,months);
  const shown=records.filter(r=>(!team || r.team===team) && (!status || caseStatus(r,day)===status));
  const rows:ScheduleRow[]=shown.flatMap(r=>{
    const state=caseStatus(r,day);
    return r.plan && state!=='abklaerung' && r.plan.start<end && r.plan.end>=start
      ? [{id:r.id,title:r.plan.title,team:r.team,owner:r.decision?.owner??'',status:state,start:r.plan.start,end:r.plan.end}] : [];
  }).sort((a,b)=>a.start.localeCompare(b.start)||a.title.localeCompare(b.title,'de-CH'));
  const pending=shown.filter(r=>!r.plan && !r.finished);
  const teams=[...new Set(records.map(r=>r.team))].sort((a,b)=>a.localeCompare(b,'de-CH'));
  const active=records.filter(r=>r.plan && ['laufend','zugewiesen'].includes(caseStatus(r,day)) && r.plan.start<end && r.plan.end>=start);
  const overloaded=teams.filter(name=>!team || name===team).flatMap(name=>{
    const group=active.filter(r=>r.team===name);
    const peak=group.reduce((max,r)=>{
      const date=r.plan!.start<start?start:r.plan!.start;
      return Math.max(max,group.filter(x=>x.plan!.start<=date && x.plan!.end>=date).length);
    },0);
    return peak>2 ? [name+' ('+peak+')'] : [];
  });
  function exportCsv() {
    const cell=(v:string)=>{
      const safe=/^[\s]*[=+@-]|^[\t\r\n]/.test(v)?"'"+v:v;
      return '"'+safe.replace(/"/g,'""')+'"';
    };
    const data=[['Thema','Bereich','Status','Start','Abschluss'],...shown.map(r=>{
      const status=caseStatus(r,day);
      return [r.plan?.title??r.title,r.team,status==='abklaerung'?phases[casePhase(r)]:statuses[status],r.plan?.start??'',r.plan?.end??''];
    })];
    downloadFile('BGM-Themen-'+day+'.csv','\uFEFF'+data.map(row=>row.map(cell).join(';')).join('\r\n'),'text/csv;charset=utf-8');
  }
  return <section id="dashboard-zeitplan" tabIndex={-1} className="space-y-3 scroll-mt-24 rounded-xl border bg-white p-4">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h2 className="text-lg font-semibold">Massnahmen-Zeitplan</h2>
      <div className="no-print flex flex-wrap gap-2">
        {writable && onNewCase && <button type="button" className={button} onClick={onNewCase}>Thema erfassen</button>}
        <button type="button" className={button} onClick={exportCsv}><Download size={15} aria-hidden="true"/> CSV-Export</button>
        <button type="button" className={button} onClick={()=>window.print()}><Printer size={15} aria-hidden="true"/> Drucken / PDF</button>
      </div>
    </div>
    <div className="no-print flex flex-wrap items-end gap-2">
      <label className="text-xs">Zeitraum<select className={'ml-1 '+button} value={months} onChange={e=>setMonths(Number(e.target.value))}>
        {[3,6,12].map(n=><option key={n} value={n}>{n} Monate</option>)}</select></label>
      <button type="button" className={button} aria-label="Zeitraum zurück" onClick={()=>setStart(addMonths(start,-months))}><ChevronLeft size={16}/></button>
      <button type="button" className={button} onClick={()=>setStart(month)}>Heute</button>
      <button type="button" className={button} aria-label="Zeitraum vor" onClick={()=>setStart(addMonths(start,months))}><ChevronRight size={16}/></button>
      <label className="text-xs">Bereich<select className={'ml-1 '+button} value={team} onChange={e=>setTeam(e.target.value)}>
        <option value="">Alle Bereiche</option>{teams.map(t=><option key={t}>{t}</option>)}</select></label>
      <label className="text-xs">Status<select className={'ml-1 '+button} value={status} onChange={e=>setStatus(e.target.value)}>
        <option value="">Alle Status</option><option value="abklaerung">In Abklärung</option>
        {(['zugewiesen','laufend','eingefroren','abgeschlossen','gestoppt'] as const).map(key=><option key={key} value={key}>{statuses[key]}</option>)}</select></label>
    </div>
    {pending.length>0 && <div className="rounded-lg bg-slate-50 p-3"><h3 className="text-sm font-semibold">Themen in Abklärung</h3>
      <ul className="mt-2 flex flex-wrap gap-2">{pending.map(r=><li key={r.id}><button type="button" className={button} onClick={()=>onSelectCase(r.id)}>
        <strong>{r.title}</strong><span className="text-xs text-slate-600">· {r.team} · {phases[casePhase(r)]}</span></button></li>)}</ul></div>}
    {overloaded.length>0 && <p className="rounded-lg bg-amber-50 p-2 text-sm text-amber-900">Kapazität prüfen: Mehr als zwei parallele Massnahmen in {overloaded.join(', ')}.</p>}
    <Gantt start={start} months={months} current={day} rows={rows} onOpen={onSelectCase}/>
  </section>;
}
