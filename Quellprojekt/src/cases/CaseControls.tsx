import { useState } from 'react';
import { milestoneDate } from '@/planning/restaurantGuides';
import { checkDates } from '@/planning/durations';
import { dateLabel } from '@/planning/model';
import { downloadFile } from '@/lib/bgmTools';
import type { CaseRecord } from './model';

const button='rounded-lg border bg-white px-3 py-2 text-sm font-medium hover:border-teal-600 disabled:opacity-50';
const field='mt-1 block w-full rounded-lg border px-3 py-2 text-sm';

function exportCalendar(record: CaseRecord) {
  const plan=record.plan;
  if (!plan) return;
  const when=plan.start.replace(/-/g,'');
  const stamp=new Date().toISOString().replace(/[-:]/g,'').slice(0,15)+'Z';
  const event=(key:string, date:string, label:string)=>{
    const name=(label+' · '+plan.title+' · '+record.team).replace(/[\\;,]/g,'\\$&').replace(/\r?\n/g,'\\n');
    const summary='SUMMARY:'+name;
    const lines:string[]=[];
    let line='';
    const bytes=new TextEncoder();
    for (const char of summary) {
      if (bytes.encode(line+char).length>75) {lines.push(line);line=' ';}
      line+=char;
    }
    lines.push(line);
    return ['BEGIN:VEVENT','UID:'+record.id+'-'+key+'@bgm-toolbox.local','DTSTAMP:'+stamp,
      'DTSTART;VALUE=DATE:'+date.replace(/-/g,''),...lines,'END:VEVENT'];
  };
  const events=[...event('start',when,'Start'),...(plan.guide
      ? plan.guide.milestones.flatMap((m,i)=>event('milestone-'+i,milestoneDate(plan.start,plan.end,m.fraction),m.title))
      : [...checkDates(plan.start,plan.end).flatMap(day=>event('check-'+day,day,'Zwischenprüfung')),...event('end',plan.end,'Abschlussprüfung')])];
  downloadFile('BGM-Termine-'+record.id+'.ics',['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//BGM-Toolbox//DE',...events,'END:VCALENDAR',''].join('\r\n'),'text/calendar;charset=utf-8');
}

export function CaseControls({record,busy,save}: {
  record: CaseRecord; busy:boolean; save:(action:string,value?:unknown)=>Promise<boolean|undefined>;
}) {
  const [form,setForm]=useState<'schedule'|'stop'|null>(null);
  const {plan}=record;
  return <div className="no-print space-y-3 border-t pt-3">
    <div className="flex flex-wrap gap-2">
      {plan && !record.finished && <>
        <button type="button" className={button} disabled={busy} onClick={()=>void save('freeze',!record.frozen)}>{record.frozen?'Fortsetzen':'Einfrieren'}</button>
        <button type="button" className={button} disabled={busy} onClick={()=>setForm('schedule')}>Termine / Budget bearbeiten</button>
      </>}
      {plan && <button type="button" className={button} onClick={()=>exportCalendar(record)}>.ics Kalenderexport</button>}
      {!record.finished && <button type="button" className={button} disabled={busy} onClick={()=>setForm('stop')}>Stoppen</button>}
      <button type="button" className={button+' text-red-800'} disabled={busy} onClick={()=>{
        if (window.confirm('Thema «'+record.title+'» samt Befragungen und Verlauf endgültig löschen?')) void save('delete');
      }}>Löschen</button>
    </div>
    {form==='schedule' && plan && <form className="space-y-3 rounded-lg bg-slate-50 p-3" onSubmit={async e=>{
      e.preventDefault();
      const data=new FormData(e.currentTarget);
      const start=String(data.get('start'));
      const end=String(data.get('end'));
      if (await save('schedule',{start,end,budget:Number(data.get('budget'))})) setForm(null);
    }}>
      <p className="text-sm">Aktueller Zeitraum {dateLabel(plan.start)} bis {dateLabel(plan.end)}</p>
      <div className="grid gap-2 sm:grid-cols-3">
        <label className="text-sm">Startdatum<input type="date" name="start" required className={field} defaultValue={plan.start}/></label>
        <label className="text-sm">Enddatum<input type="date" name="end" required className={field} defaultValue={plan.end}/></label>
        <label className="text-sm">Budget (CHF)<input type="number" name="budget" required min="0" max="999999999" step=".01" className={field} defaultValue={plan.budget}/></label>
      </div>
      <button className={button} disabled={busy}>Änderungen speichern</button>{' '}
      <button type="button" className={button} onClick={()=>setForm(null)}>Abbrechen</button>
    </form>}
    {form==='stop' && <form className="space-y-2 rounded-lg bg-amber-50 p-3" onSubmit={async e=>{
      e.preventDefault();
      const reason=String(new FormData(e.currentTarget).get('reason')).trim();
      if (reason && await save('stop',reason)) setForm(null);
    }}>
      <label className="text-sm">Begründung<textarea required name="reason" maxLength={600} className={field}/></label>
      <button className={button} disabled={busy}>Thema stoppen</button>{' '}
      <button type="button" className={button} onClick={()=>setForm(null)}>Abbrechen</button>
    </form>}
  </div>;
}
