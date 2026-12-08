import { needsOnlyId } from './catalog';
import { checkpoints } from './durations';
import type { GoalKey } from './goals';
import { addMonths, type History, type Plan, type Review } from './model';

export type AgendaKind = Review['kind'];
export type AgendaItem = { plan:Plan; kind:AgendaKind; review?:Review; firstGoal?:GoalKey; carry:boolean; checkpoint?:string; blocked?:boolean; archived?:boolean };
export const slot = (item:AgendaItem) => item.checkpoint ? item.kind+':'+item.checkpoint : undefined;
export const agendaItemKey = (item:AgendaItem) => item.plan.id+(slot(item)?':'+slot(item):'');
export const needConfirmed = (reviews:Review[],plan:Plan) => reviews.some((r)=>r.assignment_id===plan.id&&
  r.kind==='bedarf'&&r.checkpoint_on===plan.needs_on&&!!r.evaluated_at&&r.need_assessment?.decision==='bestaetigt');
export const agendaSections = [
  { kind:'bedarf', label:'Bedarf klären', instruction:'Bedürfnisse erfassen, Handlungsbedarf und Ressourcen beurteilen und über die Umsetzung entscheiden.' },
  { kind:'zwischen', label:'Zwischenprüfungen', instruction:'Fortschritt prüfen und das nächste Teilziel festlegen.' },
  { kind:'abschluss', label:'Abschlüsse', instruction:'Abschlussziel, Ergebnis und weiteren Entscheid festhalten.' },
  { kind:'monatlich', label:'Laufende Massnahmen', instruction:'Teilziel dieses Monats und nächsten Schritt festhalten.' },
  { kind:'ausblick', label:'Start im nächsten Monat', instruction:'Erstes Teilziel und Zuständigkeit vereinbaren.' },
] as const;

export function planDates(plan:Plan,history:History[],current:string) {
  const start=plan.start_date??plan.created_at.slice(0,10);
  const closed=plan.status==='abgeschlossen'||plan.status==='gestoppt';
  const recordedEnd=closed?history.reduce<string|undefined>((latest,item)=>
    item.assignment_id===plan.id&&item.details.status?.nachher===plan.status&&(!latest||item.occurred_at>latest)
      ?item.occurred_at:latest,undefined)?.slice(0,10):undefined;
  const candidate=recordedEnd??plan.end_date??plan.follow_up_date??(closed?start:current);
  return {start,end:candidate<start?start:candidate};
}

export function monthAgenda(plans:Plan[],reviews:Review[],history:History[],month:string,current:string):AgendaItem[] {
  const after=addMonths(month,1);
  const previewEnd=addMonths(month,2);
  const previous=addMonths(month,-1);
  const byPlan=new Map<string,Review[]>();
  for(const r of reviews) {
    const bucket=byPlan.get(r.assignment_id)??[];
    bucket.push(r);byPlan.set(r.assignment_id,bucket);
  }
  const items:AgendaItem[]=[];
  for(const plan of plans) {
    const all=byPlan.get(plan.id)??[];
    const saved=all.find((r)=>r.agenda_month===month&&r.evaluated_at);
    const {start,end}=planDates(plan,history,current);
    const closed=plan.status==='abgeschlossen'||plan.status==='gestoppt';
    const finishedInMonth=end>=month&&end<after;
    const completionDone=all.some((r)=>r.evaluated_at&&(r.decision==='Abschliessen'||(r.kind==='abschluss'&&r.decision==='Stoppen')));
    const carry=closed&&end>=previous&&end<month&&!completionDone;
    if(plan.cadence==='bedarf_14tage') {
      const archived=all.filter((r)=>r.evaluated_at&&(r.checkpoint_on??r.agenda_month??r.due_on).slice(0,7)===month.slice(0,7));
      for(const review of archived)items.push({plan,kind:review.kind,review,carry:false,checkpoint:review.checkpoint_on??undefined});
      const needs=plan.needs_on;
      if(plan.status==='vorgemerkt'||plan.status==='eingefroren'||!needs||!plan.start_date||!plan.end_date)continue;
      const add=(kind:AgendaKind,date:string,blocked=false)=>{
        if(date<month||date>=after||archived.some((r)=>r.kind===kind&&r.checkpoint_on===date))return;
        const prior=all.filter((r)=>r.evaluated_at&&r.due_on<=date)
          .sort((a,b)=>b.due_on.localeCompare(a.due_on))[0];
        items.push({plan,kind,checkpoint:date,firstGoal:prior?.next_goal_key??undefined,carry:false,blocked});
      };
      if(plan.measure_id===needsOnlyId) {
        if(!closed)add('bedarf',needs);
        continue;
      }
      const allowed=needConfirmed(all,plan);
      if(!closed) {
        add('bedarf',needs);
        for(const date of checkpoints(plan))add('zwischen',date,!allowed);
      }
      if(!completionDone&&(allowed||!closed))add('abschluss',end,!allowed);
      continue;
    }
    let kind:AgendaKind;
    if(saved)kind=saved.kind;
    else if(plan.status==='vorgemerkt'||plan.status==='eingefroren')continue;
    else if(finishedInMonth||carry)kind='abschluss';
    else if(start<after&&end>=after)kind='monatlich';
    else if(!closed&&start>=after&&start<previewEnd)kind='ausblick';
    else continue;

    const original=all.filter((r)=>!r.agenda_month&&r.kind===kind&&(carry
      ?r.due_on>=previous&&r.due_on<after:r.due_on>=month&&r.due_on<after))
      .sort((a,b)=>Number(!!b.evaluated_at)-Number(!!a.evaluated_at)||b.due_on.localeCompare(a.due_on))[0];
    // A completed old monthly entry belongs to the archive, but does not replace a pending closing review.
    if(kind==='abschluss'&&completionDone&&!saved&&!original?.evaluated_at)continue;
    const review=saved??original;
    const prior=all.filter((r)=>r.evaluated_at&&(r.agenda_month??r.due_on)<month)
      .sort((a,b)=>(b.agenda_month??b.due_on).localeCompare(a.agenda_month??a.due_on))[0];
    const firstGoal=kind==='ausblick'?undefined:prior?.next_goal_key??(prior?.kind==='ausblick'?prior.goal_key??undefined:undefined);
    items.push({plan,kind,review,firstGoal,carry});
  }
  return items.sort((a,b)=>(a.checkpoint??a.review?.due_on??month).localeCompare(b.checkpoint??b.review?.due_on??month));
}
