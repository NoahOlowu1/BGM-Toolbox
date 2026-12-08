import type { CasePublic, CaseStore } from '@/cases/model';
import { useEffect, useState, type FormEvent } from 'react';
import { CalendarDays, ChevronRight, ClipboardList, MessageSquare, Plus, Search } from 'lucide-react';
import { dateLabel, today } from '@/planning/model';
import {
  absenceText, isOpenAbsence, complaintStatuses, complaintTopics, swissInput,
  type Absence, type AbsenceDraft, type Complaint, type ComplaintDraft, type ComplaintStatus, type Person, type StaffStore,
} from './model';
import { WorkloadSurveyForm } from '@/pages/WorkloadSurveyForm';
import { SurveyInbox } from './SurveyInbox';
import type { SurveyStore } from './surveys';
import { FeedbackPage } from '@/pages/FeedbackPage';

const surface='rounded-xl border border-slate-200 bg-white p-4 sm:p-5';
const field='mt-1.5 block w-full min-w-0 rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-teal-600';
const primary='inline-flex items-center gap-2 rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50';
const outline='inline-flex items-center gap-2 rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm font-medium text-slate-800 hover:border-teal-600';
const errText=(e:unknown)=>e instanceof Error?e.message:'Etwas ist schiefgelaufen. Bitte versuche es erneut.';

function Notices({error,notice}:{error:string;notice?:string}) {
  return <>{error&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-sm text-red-800">{error}</p>}
    {notice&&<p role="status" className="rounded-lg bg-teal-50 p-3 text-sm text-teal-900">{notice}</p>}</>;
}
function AbsenceList({items,edit}:{items:Absence[]|null;edit?:(a:Absence)=>void}) {
  if (items===null) return <p className="text-sm text-slate-600">Fehlzeiten werden geladen …</p>;
  if (!items.length) return <p className="text-sm text-slate-600">Für diese Person sind keine Fehlzeiten erfasst.</p>;
  return <ul className="divide-y divide-slate-200">{items.map((a)=><li key={a.id} className="flex flex-wrap items-center justify-between gap-2 py-3">
    <div>
      {a.starts_at&&a.ends_at ? <p className="text-sm font-semibold">Von {absenceText(a.starts_at)} bis {absenceText(a.ends_at)}</p>
        : a.starts_at ? <p className="text-sm font-semibold">Seit {absenceText(a.starts_at)}</p> : <p className="text-sm font-semibold">{dateLabel(a.start_date)} · {a.days} Kalendertag{a.days===1?'':'e'}</p>}
      {isOpenAbsence(a)&&<p className="mt-1 inline-block rounded-md bg-red-50 px-2 py-1 text-xs font-semibold text-red-800">Laufend · Enddatum fehlt</p>}
      <p className="text-sm text-slate-600">{a.work_minutes===null ? a.starts_at?'Ausgefallene Arbeitszeit offen':'Altbestand ohne Uhrzeiten'
        : 'Ausgefallene Arbeitszeit · '+Math.floor(a.work_minutes/60)+' Std. '+a.work_minutes%60+' Min.'}</p>
    </div>{edit&&<button type="button" className={outline} onClick={()=>edit(a)}>{isOpenAbsence(a)?'Enddatum ergänzen':'Korrigieren'}</button>}
  </li>)}</ul>;
}

export function HRAbsencesPage({store,onSaved}:{store:StaffStore;onSaved?:()=>void}) {
  const [people,setPeople]=useState<Person[]|null>(null);
  const [search,setSearch]=useState('');
  const [openCases,setOpenCases]=useState<Absence[]>([]);
  const [id,setId]=useState<string|null>(null);
  const [number,setNumber]=useState('');
  const [numberEdit,setNumberEdit]=useState(false);
  const [absences,setAbsences]=useState<Absence[]|null>(null);
  const [edit,setEdit]=useState<Absence|'new'|null>(null);
  const [draft,setDraft]=useState<AbsenceDraft>({start:'',end:null,workMinutes:null});
  const [error,setError]=useState('');
  const [notice,setNotice]=useState('');
  const [busy,setBusy]=useState(false);

  useEffect(()=>{
    let live=true;
    Promise.all([store.staff(),store.openAbsences()]).then(([rows,open])=>{if(live){setPeople(rows);setOpenCases(open);}}).catch((e)=>{if(live)setError(errText(e));});
    return ()=>{live=false;};
  },[store]);
  useEffect(()=>{
    if(!id)return;
    let live=true;
    store.absences(id).then((rows)=>{if(live)setAbsences(rows);}).catch((e)=>{if(live)setError(errText(e));});
    return ()=>{live=false;};
  },[id,store]);
  const selected=people?.find((p)=>p.id===id);
  const filtered=(people??[]).filter((p)=>[p.full_name,p.personnel_no,p.team].join(' ').toLowerCase().includes(search.trim().toLowerCase()));
  function choose(p:Person) {
    if (p.id===id) return;
    setId(p.id);setAbsences(null); setEdit(null);setNumberEdit(false);setError('');setNotice('');
  }
  function prepare(a:Absence|'new') {
    setEdit(a); setNotice('');setError('');
    setDraft(a==='new'?{start:swissInput(new Date().toISOString()),end:null,workMinutes:null}
      :{start:swissInput(a.starts_at)||(a.start_date+'T08:00'),end:swissInput(a.ends_at)||null,workMinutes:a.work_minutes});
  }
  async function saveAbsence(e:FormEvent) {
    e.preventDefault();if(!id||busy)return;
    setBusy(true);setError('');
    try {
      await store.saveAbsence(id,draft,edit==='new'?undefined:edit??undefined);
      setEdit(null);setNotice(draft.end?'Fehlzeit gespeichert.':'Laufende Fehlzeit gespeichert.');onSaved?.();
      const [rows,open]=await Promise.all([store.absences(id),store.openAbsences()]);
      setAbsences(rows);setOpenCases(open);
    } catch(e) {setError(errText(e));}
    finally {setBusy(false);}
  }
  async function saveNumber(e:FormEvent) {
    e.preventDefault();if(!id||busy)return;
    setBusy(true);setError('');
    try {
      await store.setNumber(id,number);setNumberEdit(false);setNotice('Personalnummer gespeichert.');setPeople(await store.staff());
    } catch(e) {setError(errText(e));} finally {setBusy(false);}
  }
  return <section className="space-y-4">
    <header><h1 className="text-2xl font-semibold">Fehlzeiten erfassen</h1><p className="mt-1 text-sm text-slate-600">Mitarbeitende nach Name oder Personalnummer auswählen und die Fehlzeit erfassen.</p></header>
    <Notices error={error} notice={notice}/>
    {openCases.length>0&&<section className="rounded-xl border border-red-200 bg-red-50 p-4">
      <h2 className="font-semibold text-red-900">Laufende Fehlzeiten · Enddatum fehlt ({openCases.length})</h2>
      <ul className="mt-2 divide-y divide-red-100">{openCases.map((item)=>{
        const person=people?.find((p)=>p.id===item.user_id);
        if(!person)return null;
        return <li key={item.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
          <span><strong>{person.full_name}</strong> · {person.team} · Seit {absenceText(item.starts_at!)}</span>
          <button className={outline} type="button" disabled={busy} onClick={()=>{choose(person);prepare(item);requestAnimationFrame(()=>document.getElementById('fehlzeitformular')?.scrollIntoView({block:'nearest'}));}}>Enddatum ergänzen</button>
        </li>;
      })}</ul>
    </section>}
    <div className="grid gap-4 lg:grid-cols-[minmax(15rem,0.8fr)_minmax(0,1.2fr)]">
      <section className={surface}>
        <label className="block text-sm font-medium"><Search size={16} className="mr-1 inline"/> Name, Personalnummer oder Team
          <input className={field} type="search" value={search} onChange={(e)=>setSearch(e.target.value)}/></label>
        <p className="mt-2 text-xs text-slate-600">{people===null?(error?'Personalliste nicht verfügbar':'Personalliste wird geladen …'):filtered.length+' von '+people.length+' Mitarbeitenden'}</p>
        <ul className="mt-2 max-h-[30rem] space-y-1 overflow-auto">
          {filtered.map((p)=><li key={p.id}><button type="button" aria-pressed={id===p.id} disabled={busy} onClick={()=>choose(p)}
            className={'flex w-full items-center justify-between gap-2 rounded-lg p-2 text-left hover:bg-teal-50 '+(id===p.id?'bg-teal-50 ring-1 ring-inset ring-teal-300':'bg-slate-50')}>
            <span className="min-w-0"><strong className="block break-words text-sm">{p.full_name}</strong>
              <span className="block text-xs text-slate-600">{p.personnel_no?'Nr. '+p.personnel_no:'Nummer offen'} · {p.team}</span></span>
            <ChevronRight size={16} className="shrink-0" aria-hidden="true"/>
          </button></li>)}
        </ul>
      </section>
      <section className={surface+' space-y-4'}>
        {!selected ? <p className="text-sm text-slate-600">Wählen Sie eine Person aus der Liste.</p> :
          <>
            <header><h2 className="text-lg font-semibold">{selected.full_name}</h2><p className="text-sm text-slate-600">{selected.team} · Personalnummer {selected.personnel_no??'offen'}</p></header>
            <div className="flex flex-wrap gap-2">
              <button type="button" className={primary} disabled={busy} onClick={()=>prepare('new')}><Plus size={17}/> Fehlzeit eintragen</button>
              <button type="button" className={outline} disabled={busy} onClick={()=>{setNumberEdit(!numberEdit);setNumber(selected.personnel_no??'');}}>Personalnummer bearbeiten</button>
            </div>
            {numberEdit&&<form onSubmit={saveNumber} className="space-y-2 rounded-lg border p-3">
              <label className="block text-sm">Personalnummer<input className={field} value={number} maxLength={32} onChange={(e)=>setNumber(e.target.value)}/></label>
              <button className={outline} disabled={busy}>Personalnummer speichern</button>
            </form>}
            {edit&&<form id="fehlzeitformular" onSubmit={saveAbsence} className="space-y-3 rounded-xl border border-teal-200 bg-teal-50/50 p-3">
              <h3 className="font-semibold">{edit==='new'?'Neue Fehlzeit':'Fehlzeit korrigieren'}</h3>
              <p className="text-xs text-slate-600">Uhrzeiten in Schweizer Ortszeit. Ist die Rückkehr noch offen, lass das Ende leer.</p>
              <div className="grid gap-3 sm:grid-cols-2">
                <label className="block min-w-0 text-sm">Beginn<input required className={field} type="datetime-local" value={draft.start} onChange={(e)=>setDraft({...draft,start:e.target.value})}/></label>
                <label className="block min-w-0 text-sm">Ende<input className={field} type="datetime-local" value={draft.end??''} onChange={(e)=>setDraft({...draft,end:e.target.value||null})}/></label>
              </div>
              <label className="block text-sm">Ausgefallene Arbeitszeit in Minuten (optional)
                <input className={field} type="number" min="1" step="1" value={draft.workMinutes??''} onChange={(e)=>setDraft({...draft,workMinutes:e.target.value===''?null:e.target.valueAsNumber})}/>
              </label><p className="text-xs text-slate-600">Nur geplante Arbeitszeit eintragen. Pausen und freie Tage abziehen.</p>
              <div className="flex flex-wrap gap-2"><button className={primary} disabled={busy}>Fehlzeit speichern</button>
                <button className={outline} type="button" disabled={busy} onClick={()=>setEdit(null)}>Abbrechen</button></div>
            </form>}
            <AbsenceList items={absences} edit={busy?undefined:prepare}/>
          </>}
      </section>
    </div>
  </section>;
}

export function Complaints({store,hr=false}:{store:StaffStore;hr?:boolean}) {
  const blank:ComplaintDraft={category:'arbeitsorganisation',subject:'',message:''};
  const [items,setItems]=useState<Complaint[]|null>(null);
  const [draft,setDraft]=useState<ComplaintDraft>(blank);
  const [error,setError]=useState('');
  const [notice,setNotice]=useState('');
  const [busy,setBusy]=useState(false);
  useEffect(()=>{
    let live=true;
    store.complaints().then((rows)=>{if(live)setItems(rows);}).catch((e)=>{if(live)setError(errText(e));});
    return ()=>{live=false;};
  },[store]);
  async function submit(e:FormEvent) {
    e.preventDefault();if(busy)return;
    setBusy(true);setError(''); setNotice('');
    try {
      const clean={...draft,subject:draft.subject.trim(),message:draft.message.trim()};
      if(clean.subject.length<3||clean.message.length<10)throw new Error('Bitte Betreff und Beschreibung ausfüllen.');
      await store.submitComplaint(clean);setDraft(blank);setNotice('Deine Beschwerde wurde an HR gesendet.');
      setItems(await store.complaints());
    } catch(e) {setError(errText(e));} finally {setBusy(false);}
  }
  async function change(id:string,next:ComplaintStatus) {
    setBusy(true);setError('');setNotice('');
    try {await store.setComplaintStatus(id,next);setItems(await store.complaints());setNotice('Status gespeichert.');}
    catch(e){setError(errText(e));} finally {setBusy(false);}
  }
  return <section className="space-y-4">
    <h2 className="text-xl font-semibold">{hr?'Beschwerden bearbeiten':'Beschwerde melden'}</h2>
    <Notices error={error} notice={notice}/>
    {!hr&&<form onSubmit={submit} className={surface+' space-y-3'}>
      <p className="text-sm text-slate-600">Dein Name wird für Rückfragen mitgesendet. Die Beschwerde und ihren Bearbeitungsstand sehen nur du und HR. Bitte keine Diagnosen oder unnötigen Angaben über andere Personen eintragen.</p>
      <label className="block text-sm font-medium">Thema<select className={field} value={draft.category} onChange={(e)=>setDraft({...draft,category:e.target.value as ComplaintDraft['category']})}>
        {Object.entries(complaintTopics).map(([id,label])=><option key={id} value={id}>{label}</option>)}</select></label>
      <label className="block text-sm font-medium">Betreff<input required minLength={3} maxLength={120} className={field} value={draft.subject} onChange={(e)=>setDraft({...draft,subject:e.target.value})}/></label>
      <label className="block text-sm font-medium">Was möchtest du melden?<textarea required minLength={10} maxLength={3000} rows={5} className={field} value={draft.message} onChange={(e)=>setDraft({...draft,message:e.target.value})}/></label>
      <button className={primary} disabled={busy}>Beschwerde an HR senden</button>
    </form>}
    {!hr&&<h3 className="font-semibold">Meine Beschwerden</h3>}
    {items===null ? <p className="text-sm text-slate-600">{error?'Beschwerden nicht verfügbar.':'Beschwerden werden geladen …'}</p>
      : !items.length ? <p className="text-sm text-slate-600">Noch keine Beschwerden vorhanden.</p>
      : <ul className="space-y-2">{items.map((item)=><li key={item.id} className={surface}>
        <div className="flex flex-wrap items-start justify-between gap-2"><div className="min-w-0">
          <p className="break-words font-semibold">{item.subject}</p>
          <p className="text-xs text-slate-600">{complaintTopics[item.category]} · {dateLabel(item.created_at)}{hr?' · '+item.full_name+(item.personnel_no?' · Nr. '+item.personnel_no:''):''}</p>
        </div>{hr?<label className="block text-xs">Bearbeitungsstand<select className={field} disabled={busy} value={item.status} onChange={(e)=>void change(item.id,e.target.value as ComplaintStatus)}>
          {Object.entries(complaintStatuses).map(([id,label])=><option key={id} value={id}>{label}</option>)}</select></label>
          : <span className="rounded bg-teal-50 px-2 py-1 text-xs font-medium text-teal-900">{complaintStatuses[item.status]}</span>}</div>
        <p className="mt-2 whitespace-pre-wrap break-words text-sm text-slate-700">{item.message}</p>
      </li>)}</ul>}
  </section>;
}

export function StaffPortal({person,store,surveys,cases,feedback,submitSurvey}:{person:Pick<Person,'id'|'full_name'|'team'>;store:StaffStore;surveys:SurveyStore;cases:CaseStore;feedback?:Parameters<typeof FeedbackPage>[0]['onSubmitFeedback'];submitSurvey?:Parameters<typeof WorkloadSurveyForm>[0]['submitSurvey']}) {
  const [view,setView]=useState<'measures'|'absence'|'complaint'|'feedback'|'surveys'>('measures');
  const [measures,setMeasures]=useState<CasePublic[]|null>(null);
  const [absences,setAbsences]=useState<Absence[]|null>(null);
  const [error,setError]=useState('');
  const [survey,setSurvey]=useState(false);
  useEffect(()=>{
    if(view==='feedback'||view==='complaint'||view==='surveys')return;
    let live=true;
    setError('');
    const run=view==='measures'?cases.publicMeasures().then(data=>{if(live)setMeasures([...new Map(data.map(m=>[m.id,m])).values()]);}):
      store.absences(person.id).then((data)=>{if(live)setAbsences(data);});
    run.catch((e)=>{if(live)setError(errText(e));});
    return ()=>{live=false;};
  },[view,store,cases,person.id]);
  const tabs=[{id:'measures',text:'Laufende Massnahmen',icon:CalendarDays},{id:'absence',text:'Meine Fehlzeiten',icon:ClipboardList},
    {id:'surveys',text:'Fragebögen',icon:ClipboardList},{id:'complaint',text:'Beschwerde melden',icon:MessageSquare},{id:'feedback',text:'Anonymes Feedback',icon:MessageSquare}] as const;
  return <section className="mx-auto max-w-4xl space-y-4">
    <header><h1 className="text-2xl font-semibold">Portal für Mitarbeitende</h1><p className="mt-1 text-sm text-slate-600">{person.full_name} · {person.team}</p></header>
    <nav aria-label="Mitarbeitendenportal" className="flex flex-wrap gap-2">
      {tabs.map(({id,text,icon:Icon})=><button type="button" key={id} aria-pressed={view===id} className={view===id?primary:outline} onClick={()=>{setError('');setView(id);}}><Icon size={16}/>{text}</button>)}
    </nav>
    <Notices error={error}/>
    {view==='measures'&&<section className={surface}>
      <h2 className="font-semibold">Massnahmen im Team und im Gesamtbetrieb</h2>
      {measures===null?<p className="mt-2 text-sm text-slate-600">{error?'Massnahmen nicht verfügbar.':'Massnahmen werden geladen …'}</p>:
       measures.length===0?<p className="mt-2 text-sm text-slate-600">Zurzeit sind für deinen Bereich keine Massnahmen erfasst.</p>:
        <ul className="divide-y">{measures.map(m=><li key={m.id} className="py-3">
          <p className="font-semibold">{m.title}</p>
          <p className="text-sm text-slate-600">{m.team} · {m.finished?'Abgeschlossen':today()<m.start?'Geplant':'Laufend'} · {dateLabel(m.start)} bis {dateLabel(m.end)}</p>
          {m.message && <p className="mt-1 whitespace-pre-wrap text-sm">{m.message}</p>}
        </li>)}</ul>}
    </section>}
    {view==='absence' &&<section className={surface}>
      <h2 className="font-semibold">Meine erfassten Fehlzeiten</h2>
      <p className="my-2 text-sm text-slate-600">Fehlzeiten werden durch HR erfasst. Für eine Korrektur wende dich bitte an HR.</p>
      <AbsenceList items={absences}/>
    </section>}
    {view==='surveys'&&<SurveyInbox store={surveys} cases={cases}/>}
    {view==='complaint'&&<Complaints store={store}/>}
    {view==='feedback'&&<><button type="button" className={outline} onClick={()=>setSurvey(true)}>Freiwilligen Belastungsfragebogen öffnen</button><FeedbackPage embedded onClose={()=>setView('measures')} onSubmitFeedback={feedback}/></>}
    {survey&&<WorkloadSurveyForm onClose={()=>setSurvey(false)} submitSurvey={submitSurvey}/>}
  </section>;
}
