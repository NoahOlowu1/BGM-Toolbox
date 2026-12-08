import profiles from './goalProfiles.json';
import type { Measure } from './catalog';
import type { Review } from './model';

export type GoalKey = 'analyse'|'vorbereitung'|'umsetzung'|'kontrolle'|'wirkung';
export type GoalPriority = 'Hoch'|'Mittel'|'Normal';
export type Goal = {key:GoalKey;label:string;dependsOn:GoalKey[];priority:GoalPriority;phase:string};
export type GoalPlan = {main:string; goals:Goal[]};
const catalogue=profiles as Record<string,string[]>;
const workFirst=new Set(['arbeitszeit','arbeitslast','ergonomie']);

export function goalPlan(measure?: Measure):GoalPlan {
  const draft=measure?catalogue[measure.title]:undefined;
  const [main,analyse,prepare,implement,check]=draft??[
    measure?.design.outcome||measure?.success_metric||'Die geplante Massnahme umsetzen und ihre Wirkung prüfen.',
    measure?.design.steps[0]||'Ausgangslage und betroffenen Bereich erfassen',
    'Zuständige Personen, Zeitpunkt und Hilfsmittel abstimmen',
    measure?.design.steps[1]||'Den vereinbarten Ablauf im betroffenen Bereich einführen',
    measure?.design.steps[2]||'Die Anwendung im Alltag kontrollieren und Abweichungen erfassen',
  ];
  const first=workFirst.has(measure?.category??'');
  return {main,goals:[
    {key:'analyse',label:analyse,dependsOn:[],priority:first?'Hoch':'Mittel',phase:'Vorbereiten'},
    {key:'vorbereitung',label:prepare,dependsOn:[],priority:first?'Mittel':'Hoch',phase:'Vorbereiten'},
    {key:'umsetzung',label:implement,dependsOn:['analyse','vorbereitung'],priority:'Hoch',phase:'Umsetzen'},
    {key:'kontrolle',label:check,dependsOn:['umsetzung'],priority:'Mittel',phase:'Prüfen'},
    {key:'wirkung',label:measure?.design.outcome
      ? 'Wirkung messen und den Zielwert beurteilen: '+measure.design.outcome
      : 'Ergebnis messen, mit dem Zielwert vergleichen und den Entscheid begründen',
      dependsOn:['umsetzung'],priority:'Hoch',phase:'Prüfen'},
  ]};
}
export function reachedGoals(reviews:Review[],planId:string) {
  return new Set(reviews.filter((r)=>r.assignment_id===planId&&r.evaluated_at).flatMap((r)=>r.reached_goal_keys??[]));
}
export function availableGoals(plan:GoalPlan,reached:ReadonlySet<GoalKey>) {
  const priority={Hoch:0,Mittel:1,Normal:2};
  return plan.goals.filter((goal)=>!reached.has(goal.key)&&goal.dependsOn.every((key)=>reached.has(key)))
    .sort((a,b)=>priority[a.priority]-priority[b.priority]);
}
export function validateGoals(plan:GoalPlan,reached:ReadonlySet<GoalKey>,values:{goal_key?:GoalKey|null;reached_goal_keys?:GoalKey[];next_goal_key?:GoalKey|null;decision:string},preview:boolean) {
  if(preview) {
    if(!availableGoals(plan,reached).some((g)=>g.key===values.goal_key)) throw new Error('Bitte ein verfügbares Teilziel auswählen.');
    return;
  }
  const applied=new Set(reached);
  for(const key of values.reached_goal_keys??[]) {
    if(!availableGoals(plan,applied).some((g)=>g.key===key))throw new Error('Für ein Teilziel fehlen Voraussetzungen oder es ist bereits erreicht.');
    applied.add(key);
  }
  if(values.decision==='Abschliessen'&&!plan.goals.every((g)=>applied.has(g.key)))throw new Error('Ein Abschluss ist erst nach Erreichen aller Teilziele möglich.');
  if(values.next_goal_key&&!availableGoals(plan,applied).some((g)=>g.key===values.next_goal_key))throw new Error('Das nächste Teilziel ist noch nicht verfügbar.');
}
