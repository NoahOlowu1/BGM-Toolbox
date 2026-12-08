import { ideaQuestion, type CaseInvitation, type CaseStore } from '@/cases/model';
import {detectPiiWarning} from '@/lib/bgmTools';
import type { IdeaSurvey } from './ideas';
import { useEffect,useState,type FormEvent } from 'react';
import { dateLabel } from '@/planning/model';

const control='block w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-teal-600';
const primary='rounded-lg bg-teal-700 px-3 py-2 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-50';
const secondary='rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm font-medium text-slate-800 hover:border-teal-600';
const errorText=(error:unknown)=>error instanceof Error?error.message:'Die Aktion konnte nicht abgeschlossen werden.';
import type { Survey, SurveyStore } from './surveys';

const choices=['Stimme überhaupt nicht zu','Stimme eher nicht zu','Teils, teils','Stimme eher zu','Stimme voll zu'];

type PortalSurvey={kind:'scale';survey:Survey}|{kind:'ideas';survey:IdeaSurvey}|{kind:'case';survey:CaseInvitation};
export function SurveyInbox({store,cases}:{store:SurveyStore;cases:CaseStore}) {
  const [rows,setRows]=useState<PortalSurvey[]>();
  const [active,setActive]=useState<PortalSurvey|null>(null);
  const [answers,setAnswers]=useState<number[]>([]);
  const [ideas,setIdeas]=useState<string[]>([]);
  const [error,setError]=useState('');
  const [notice,setNotice]=useState('');
  const [busy,setBusy]=useState(false);
  useEffect(()=>{
    let live=true;
    Promise.all([store.inbox(),store.ideas.inbox(),cases.inbox()]).then(([scales,open,topics])=>{
      if(live)setRows([...scales.map(s=>({kind:'scale' as const,survey:s})),...open.map(s=>({kind:'ideas' as const,survey:s})),...topics.map(s=>({kind:'case' as const,survey:s}))]);
    }).catch(e=>{if(live)setError(errorText(e));});
    return()=>{live=false;};
  },[store,cases]);
  async function submit(e:FormEvent){
    e.preventDefault();if(!active||busy)return;
    setBusy(true);setError('');
    try{
      if(active.kind==='ideas')await store.ideas.answer(active.survey.id,ideas);
      else if(active.kind==='case')await cases.answer(active.survey.id,answers,ideas[0]);
      else await store.answer(active.survey.id,answers);
      setRows(rows=>rows?.filter(row=>row.survey.id!==active.survey.id));setActive(null);
      setNotice('Danke, deine Antworten sind gespeichert.');
    }catch(e){setError(errorText(e));}finally{setBusy(false);}
  }
  const casePurpose='Deine Teilnahme ist freiwillig. HR nutzt die Antworten zur Auswahl von Verbesserungen und zur Wirkungsmessung. Ergebnisse werden erst nach Ende der Befragung und ab der Mindestgrösse ohne Namen angezeigt.';
  const purpose='Deine Teilnahme ist freiwillig. HR verwendet die Antworten für die weitere Planung. Ergebnisse erscheinen ab der Mindestgrösse ohne Namen. Bei Ideenfragebögen werden Texte erst nach Ablauf der Antwortfrist freigegeben.';
  return <section className="space-y-3 rounded-xl border bg-white p-4">
    <h2 className="text-lg font-semibold">Offene Befragungen</h2>
    {error&&<p role="alert" className="text-sm text-red-800">{error}</p>}
    {notice&&<p role="status" className="text-sm text-teal-800">{notice}</p>}
    {active?<form className="space-y-4" onSubmit={submit}>
      <h3 className="font-semibold">{active.kind==='ideas'?'Deine Ideen für den Arbeitsalltag · ':''}{active.survey.title}</h3>
      {(active.kind==='ideas'||active.kind==='case')&&<p className="text-sm">{active.survey.problem||'Im Team gibt es Verbesserungspotenzial bei diesem Thema.'}</p>}
      <p className="text-sm text-slate-700">{active.kind==='case'?casePurpose:purpose}</p>
      {active.kind==='ideas'?active.survey.questions.map((q,i)=><label key={i} className="block text-sm font-medium">{q}
        <textarea rows={4} className={control} maxLength={800} value={ideas[i]} onChange={e=>setIdeas(ideas.map((v,j)=>i===j?e.target.value:v))}/>
        {detectPiiWarning(ideas[i])&&<span className="text-amber-950">{detectPiiWarning(ideas[i])}</span>}
      </label>):active.survey.questions.map((q,i)=><fieldset className="space-y-1 rounded-lg border p-3" key={i}><legend className="px-1 text-sm font-semibold">{q}</legend>
        {((active.kind==='case'&&active.survey.options)||choices).map((choice,j)=><label className="flex gap-2 text-sm" key={choice}><input type="radio" name={'survey-'+i} required checked={answers[i]===j+1}
          onChange={()=>setAnswers(old=>old.map((n,index)=>i===index?j+1:n))}/>{active.kind==='case'&&active.survey.kind==='vote'?choice:(j+1)+' · '+choice}</label>)}
      </fieldset>)}
      {active.kind==='case'&&active.survey.kind==='clarify'&&<label className="block text-sm font-medium">{ideaQuestion} (freiwillig)
        <textarea className={control} maxLength={800} rows={4} value={ideas[0]??''} onChange={e=>setIdeas([e.target.value])}/>
        <span className="text-xs text-slate-600">Bitte verwende keine Namen oder Kontaktdaten.</span>
        {detectPiiWarning(ideas[0]??'')&&<span className="block text-amber-950">{detectPiiWarning(ideas[0]??'')}</span>}
      </label>}
      <div className="flex gap-2"><button className={primary} disabled={busy||(active.kind==='ideas'&&!ideas.some(v=>v.trim()))}>{active.kind==='ideas'?'Vorschlag senden':'Antworten absenden'}</button><button className={secondary} type="button" onClick={()=>setActive(null)}>Zurück</button></div>
    </form>:rows?.length?<ul className="space-y-3">{rows.map(row=><li key={row.survey.id} className="space-y-1 rounded-lg border p-3">
      <button type="button" className={secondary} onClick={()=>{setActive(row);setAnswers(row.survey.questions.map(()=>0));setIdeas(row.survey.questions.map(()=>''));setError('');setNotice('');}}>
        {row.kind==='ideas'?'Deine Ideen für den Arbeitsalltag · ':''}{row.survey.title} · bis {dateLabel(row.kind==='ideas'?row.survey.deadline:row.survey.closes_on)}
      </button>
      {(row.kind==='ideas'||row.kind==='case')&&<><p className="text-sm">{row.survey.problem||'Im Team gibt es Verbesserungspotenzial bei diesem Thema.'}</p><p className="text-xs text-slate-600">{row.kind==='case'?casePurpose:purpose}</p></>}
    </li>)}</ul>:<p className="text-sm text-slate-600">{rows?'Keine offenen Befragungen.':error?'':'Befragungen werden geladen …'}</p>}
  </section>;
}
