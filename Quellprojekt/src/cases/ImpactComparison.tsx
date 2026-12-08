import { MIN_GROUP_SIZE, SMALL_GROUP_LIMIT, SMALL_GROUP_NOTE } from '@/staff/surveyRules';
import type { CaseResult } from './model';

const percent=new Intl.NumberFormat('de-CH',{maximumFractionDigits:1});
const delta=new Intl.NumberFormat('de-CH',{maximumFractionDigits:1,signDisplay:'exceptZero'});

export function ImpactComparison({before,after}:{before?:CaseResult;after:CaseResult}) {
  if (!after.closed || !after.comparable || !before?.hits || !after.hits || before.count===null || after.count===null ||
    before.count<MIN_GROUP_SIZE || after.count<MIN_GROUP_SIZE ||
    before.questions.length!==after.questions.length || before.questions.some((q,i)=>q!==after.questions[i])) return null;
  const small=before.count<SMALL_GROUP_LIMIT || after.count<SMALL_GROUP_LIMIT;
  const samples=[{name:'Vorher',n:before.count,hits:before.hits,color:'bg-sky-700'},{name:'Nachher',n:after.count,hits:after.hits,color:'bg-teal-700'}];
  return <figure className="space-y-3 rounded-lg bg-slate-50 p-3">
    <figcaption className="font-semibold">Vorher-/Nachher-Vergleich</figcaption>
    {small && <p className="text-xs text-slate-700">{SMALL_GROUP_NOTE}. Die Balken zeigen die Zustimmung innerhalb der jeweiligen Gruppe.</p>}
    {after.questions.map((q,i)=><div key={i} className="space-y-2 border-t pt-2">
      <p className="text-sm font-medium">{q}</p>
      {samples.map(s=>{
        const share=100*s.hits[i]/s.n;
        return <div key={s.name} className="grid grid-cols-[4rem_minmax(3rem,1fr)_auto] items-center gap-2 text-sm">
          <span>{s.name}</span><span aria-hidden="true" className="h-2 overflow-hidden rounded bg-slate-200"><span className={'block h-full rounded '+s.color} style={{width:share+'%'}}/></span>
          <strong>{small?s.hits[i]+' von '+s.n:percent.format(share)+' %'}</strong>
        </div>;
      })}
      {!small && <p className="text-sm">{delta.format(100*(after.hits![i]/after.count!-before.hits![i]/before.count!))} Prozentpunkte</p>}
    </div>)}
  </figure>;
}
