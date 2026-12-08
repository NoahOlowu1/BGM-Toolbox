import { Check, Lock } from 'lucide-react';
import { availableGoals,type GoalKey,type GoalPlan } from './goals';

const priorities={Hoch:'bg-amber-100 text-amber-950',Mittel:'bg-sky-100 text-sky-950',Normal:'bg-slate-100 text-slate-700'};

export function GoalPath({plan,reached,checked,onCheck,compact=false}:{plan:GoalPlan;reached:ReadonlySet<GoalKey>;
  checked?:GoalKey[];onCheck?:(key:GoalKey)=>void;compact?:boolean}) {
  const complete=new Set([...reached,...checked??[]]);
  const eligible=availableGoals(plan,complete);
  return <section aria-label="Hauptziel und Teilziele" className="space-y-3 rounded-xl border border-slate-200 bg-white p-3 sm:p-4">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h4 className="font-semibold">Hauptziel</h4>
      {!compact&&<span className="rounded-md bg-teal-50 px-2 py-1 text-xs font-semibold text-teal-900">{complete.size} von {plan.goals.length} Teilzielen erreicht</span>}
    </div>
    <p className="text-sm text-slate-700">{plan.main}</p>
    {!compact&&<p className="text-xs text-slate-600">{eligible.length>0?'Empfohlen als Nächstes · '+eligible[0].label:'Derzeit keine offenen, verfügbaren Teilziele.'}</p>}
    <ol className="space-y-1">
      {plan.goals.map((g)=>{
        const already=reached.has(g.key);
        const selected=checked?.includes(g.key)??false;
        const missing=g.dependsOn.filter((key)=>!complete.has(key));
        const label=already?'Erreicht':selected?'Wird als erreicht gespeichert':missing.length?'Voraussetzung fehlt':'Verfügbar';
        return <li key={g.key} className="rounded-lg border border-slate-100 bg-slate-50 px-2.5 py-2 text-sm">
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="text-xs font-medium text-slate-600">{g.phase}</span>
            <span className={'rounded-md px-1.5 py-0.5 text-xs font-semibold '+priorities[g.priority]}>Priorität {g.priority.toLowerCase()}</span>
            {!compact&&<span className="inline-flex items-center gap-1 text-xs text-slate-700">{already&&<Check size={13}/>} {!!missing.length&&<Lock size={12}/>} {label}</span>}
          </div>
          {onCheck ? <label className="mt-1 flex items-start gap-2">
              <input className="mt-1 shrink-0" type="checkbox" checked={already||selected} disabled={already||(!selected&&!!missing.length)}
                onChange={()=>onCheck(g.key)}/><span>{g.label}</span></label>
            : <p className="mt-1">{g.label}</p>}
          {!!missing.length&&!compact&&<p className="mt-1 text-xs text-slate-600">Zuerst · {plan.goals.filter((option)=>missing.includes(option.key)).map((option)=>option.label).join('; ')}</p>}
        </li>;
      })}
    </ol>
  </section>;
}
