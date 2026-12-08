import { useState } from 'react';
import { dateLabel, today } from '@/planning/model';
import { evidence, guideSteps, milestoneDate, type MeasureGuide } from '@/planning/restaurantGuides';

export function GuideEvidence({guide}: {guide:MeasureGuide}) {
  return <details className="mt-3 rounded-lg border bg-slate-50 p-3 text-sm">
    <summary className="cursor-pointer font-medium">Quellen und Einordnung</summary>
    <ul className="mt-2 space-y-2">{guide.sources.map(key=>{
      const source=evidence[key];
      if(!source)return null;
      return <li key={key}><strong>{source.type}</strong><p>{source.context}</p>
        <a href={source.url} target="_blank" rel="noreferrer" className="text-teal-800 underline">{source.label}</a></li>;
    })}</ul>
  </details>;
}

export function MeasureSteps({steps,guide,preview,checked,onCheck,start,end}: {
  steps:string[]; guide?:MeasureGuide; preview?:boolean; checked?:number[];
  onCheck?:(index:number)=>void; start?:string; end?:string;
}) {
  const [open,setOpen]=useState<number|null>(null);
  const required=new Map(guideSteps(guide).map(goal=>[goal,steps.indexOf(goal)]));
  const isDone=(index:number)=>index>=0 && !!checked?.includes(index);
  const milestones=guide?.milestones??[];
  const completed=milestones.filter(m=>m.goals.every(goal=>isDone(required.get(goal)??-1))).length;
  const other=steps.flatMap((step,i)=>required.get(step)===i ? [] : [{step,i}]);
  function stepLabel(step:string,index:number) {
    return checked && !preview && index>=0 ? <label className="flex items-start gap-2 text-sm">
      <input className="mt-1 accent-teal-700" type="checkbox" checked={isDone(index)} disabled={!onCheck} onChange={()=>onCheck?.(index)}/>{step}
    </label> : <span className="text-sm">{step}</span>;
  }
  return <div className="space-y-3">
    {milestones.length>0 && <>
      {!preview && <h4 className="font-semibold">Meilensteine · {completed} von {milestones.length} erreicht</h4>}
      <div className="space-y-2">{milestones.map((m,i)=>{
        const n=m.goals.filter(goal=>isDone(required.get(goal)??-1)).length;
        const date=start && end ? milestoneDate(start,end,m.fraction) : undefined;
        const late=!!date && date<today() && n<m.goals.length;
        const active=open===i;
        return <div key={m.title} className="rounded-lg border bg-white">
          <button type="button" className="flex w-full flex-wrap items-start justify-between gap-2 px-3 py-2.5 text-left text-sm" aria-expanded={active} onClick={()=>setOpen(active?null:i)}>
            <strong>{active?'▾':'▸'} {m.title}</strong>
            {!preview && <span className={late?'text-amber-900':'text-slate-600'}>
              {n===m.goals.length?'Erreicht':late?'Überfällig':'Offen'} · {n}/{m.goals.length}{date?' · '+dateLabel(date):''}
            </span>}
          </button>
          {active && <div className="space-y-2 border-t px-3 py-3 text-slate-800">
            <p className="text-sm">{m.detail}</p>
            <ul className="space-y-2">{m.goals.map(goal=><li key={goal}>{stepLabel(goal,required.get(goal)??-1)}</li>)}</ul>
          </div>}
        </div>;
      })}</div>
      <p className="text-sm text-slate-700"><strong>Wirkung prüfen</strong> · {guide?.metric}</p>
      {guide && <GuideEvidence guide={guide}/>}
    </>}
    {!preview && <>
      {other.length>0 && <><h4 className="text-sm font-semibold">{guide?'Zusätzliche Umsetzungsschritte':'Umsetzungsschritte'}</h4>
        <ul className="space-y-2">{other.map(({step,i})=><li key={i}>{stepLabel(step,i)}</li>)}</ul></>}
      {!guide && !steps.length && <p className="text-sm text-slate-600">Keine Umsetzungsschritte hinterlegt.</p>}
    </>}
  </div>;
}
