import { supabase } from '@/lib/supabase';
import { dateLabel, type History, type PrecheckData } from '@/planning/model';

export const MIN_GROUP_SIZE=1;
export const SMALL_GROUP_LIMIT=20;
export const SMALL_GROUP_NOTE='Kleine Gruppe, nur als Tendenz lesen';
export const isSmallGroup=(n:number|null|undefined)=>n!=null&&n<SMALL_GROUP_LIMIT;
export const isPercentUnit=(unit:string|undefined)=>unit==='%'||unit?.toLowerCase()==='prozent';
export async function onlineMinimum(){
  const {data,error}=await supabase.from('settings').select('min_group_size').eq('id',1).maybeSingle();
  if(error)throw new Error(error.message);
  return Math.max(MIN_GROUP_SIZE,data?.min_group_size??MIN_GROUP_SIZE);
}
export const responseCount=(score:number,n:number)=>Math.round(score*n/100);
export function consent(score:number,n?:number|null){
  return n!=null&&isSmallGroup(n)?`${responseCount(score,n)} von ${n} stimmen zu · ${SMALL_GROUP_NOTE}`:`${score} % Zustimmung`;
}
export function measurement(value:number|null|undefined,unit:string|undefined,n?:number|null){
  if(value==null)return 'Offen';
  return isPercentUnit(unit)&&n!=null&&isSmallGroup(n)
    ?`${responseCount(value,n)} von ${n} · ${SMALL_GROUP_NOTE}`
    :[new Intl.NumberFormat('de-CH',{maximumFractionDigits:1}).format(value),unit].filter(Boolean).join(' ');
}
export const turnout=(n:number|null,minimum:number)=>`Rücklauf: ${n??0} von mindestens ${minimum} nötig`;
export function inviteWarning(count:number,minimum:number){
  if(count===0||count>=2*minimum)return null;
  const consequence=count<minimum?'Die Mindestgrösse kann mit dieser Auswahl nicht erreicht werden.'
    :count===minimum?'Für die Auswertung müssen alle Eingeladenen antworten.':'Für die Auswertung ist ein hoher Rücklauf nötig.';
  return consequence+' Ziehe mehrere Bereiche oder den Gesamtbetrieb in Betracht.';
}
export function parsePrecheck(reason:string):PrecheckData|undefined{
  const m=reason.match(/^Vorab-Befragung · (\d+) % Zustimmung \((\d+) Antworten, (\d{4}-\d{2}-\d{2})\) · «([\s\S]+)»$/u);
  if(!m||Number(m[1])>100||Number(m[2])<MIN_GROUP_SIZE||!Number.isFinite(Date.parse(m[3])))return;
  return {score:Number(m[1]),responses:Number(m[2]),date:m[3],question:m[4],signalDetail:''};
}
export function findPrecheck(history:History[],id:string){
  return history.filter(h=>h.assignment_id===id).map(h=>parsePrecheck(h.reason??'')).find(Boolean);
}
export function readableSource(source:string){
  const prior=parsePrecheck(source);
  if(prior)return `Vorab-Befragung · ${consent(prior.score,prior.responses)} · ${dateLabel(prior.date)} · «${prior.question}»`;
  return source.replace(/^(\d+) % Zustimmung bei (\d+) Antworten/u,(_,score,n)=>consent(Number(score),Number(n)));
}
