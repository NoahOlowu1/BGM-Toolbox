import {MIN_GROUP_SIZE} from './surveyRules';
import {onlineIdeas,demoIdeas,deleteLocalIdeas,closeLocalIdeas,type IdeaStore,type IdeaIndex} from './ideas';
import {demoStorageKey} from '@/lib/demoStorage';
import { supabase,getErrorMessage } from '@/lib/supabase';
import { readLegacyPlans } from '@/planning/demoStore';
import { today } from '@/planning/model';


export type Survey = {id:string;title:string;questions:string[];closes_on:string};
export type SurveyOverview = Survey & {recipients:number;responses:number|null;scores:number[]|null;closed:boolean};
export type SurveyIndexRow=SurveyOverview & {plan_id:string;agenda_month:string;team:string;slot?:string|null;ideaReady?:boolean};
export type SurveyStore = {
  ideas:IdeaStore;
  list:()=>Promise<SurveyIndexRow[]>;
  close:(id:string)=>Promise<void>;
  dismissedSignals?:()=>Promise<string[]>;
  setSignalDismissed?:(slot:string,dismissed:boolean)=>Promise<void>;
  inbox:()=>Promise<Survey[]>;
  answer:(id:string,values:number[])=>Promise<void>;
};
type Result = {data:unknown;error:unknown};
function cast<T>({data,error}:Result) {
  if(error)throw new Error(getErrorMessage(error));
  return data as T;
}
function signalTeamFromSlot(slot?:string|null):string {
  if(!slot?.startsWith('signal:'))return '';
  const raw=slot.split(':')[1]??'';
  if(!raw||raw==='all')return 'Gesamtbetrieb';
  try { return decodeURIComponent(raw); } catch { return raw; }
}
function ideaRows(rows:IdeaIndex[]):SurveyIndexRow[]{
  return rows.map(row=>({id:row.id,title:row.title,questions:row.questions,closes_on:row.deadline,
    recipients:row.invited,responses:row.responses,scores:null,closed:row.closed,plan_id:row.plan,
    agenda_month:row.deadline.slice(0,7)+'-01',team:row.team,slot:'ideen',ideaReady:row.ready}));
}
export const onlineSurveys:SurveyStore = {
  ideas:onlineIdeas,
  async list(){
    const [regular,ideas]=await Promise.all([supabase.rpc('hr_inapp_surveys'),onlineIdeas.list()]);
    return [...cast<SurveyIndexRow[]>(regular),...ideaRows(ideas)];
  },
  async close(id){cast(await supabase.rpc('close_inapp_survey',{p_id:id}));},
  async dismissedSignals() {
    const res = await supabase.rpc('list_dismissed_signals');
    if (res.error) return [];
    return (res.data as string[] | null) ?? [];
  },
  async setSignalDismissed(slot,dismissed) {
    cast(await supabase.rpc('set_signal_dismissed',{p_slot:slot,p_dismissed:dismissed}));
  },
  async inbox(){return cast<Survey[]>(await supabase.rpc('my_inapp_surveys'));},
  async answer(id,values){cast(await supabase.rpc('respond_inapp_survey',{p_id:id,p_values:values}));},
};

type Local = Survey & {plan:string;month:string;slot?:string;team?:string;people:string[];responded:string[];positives:number[];closed?:boolean;closedOn?:string};
let memory:Local[]=[];
let dismissedMemory:string[]=[];
const key='bgm-inapp-surveys-v1';
const dismissedKey='bgm-dismissed-signals-v1';
function read() {
  try { const raw=localStorage.getItem(demoStorageKey(key));if(raw)return JSON.parse(raw) as Local[]; }catch{/* browser storage optional */}
  return memory;
}
function save(records:Local[]) {
  memory=records;
  try {localStorage.setItem(demoStorageKey(key),JSON.stringify(records));}catch{/* browser storage optional */}
}
function readDismissed():string[] {
  try { const raw=localStorage.getItem(demoStorageKey(dismissedKey)); if(raw)return JSON.parse(raw) as string[]; }catch{/* optional */}
  return dismissedMemory;
}
function saveDismissed(slots:string[]) {
  dismissedMemory=slots;
  try {localStorage.setItem(demoStorageKey(dismissedKey),JSON.stringify(slots));}catch{/* optional */}
}
function localSummary(s:Local):SurveyOverview {
  const closed=!!s.closed||s.closes_on<today();
  const n=!closed||s.responded.length>=MIN_GROUP_SIZE?s.responded.length:null;
  return {id:s.id,title:s.title,questions:s.questions,closes_on:s.closes_on,recipients:s.people.length,responses:n,
    scores:closed&&n!==null?s.positives.map((v)=>Math.round(100*v/n)):null,closed};
}
export function deleteLocalPlanSurveys(plan:string) {
  deleteLocalIdeas(plan);
  save(read().filter((s)=>s.plan!==plan));
}
export function closeLocalPlanSurveys(plan:string) {
  closeLocalIdeas(plan);
  save(read().map(row=>row.plan===plan && !row.closed ? {...row,closed:true,closedOn:today()} : row));
}
export function demoSurveys(role:string,personId:string):SurveyStore {
  const ideas=demoIdeas(role,personId);
  return {ideas,
    async list() {
      if(!['hr','geschaeftsleitung'].includes(role))return [];
      const {plans}=readLegacyPlans();
      const regular=read().map((s)=>({...localSummary(s),plan_id:s.plan,agenda_month:s.month,slot:s.slot,
        team:s.team||(plans.find((p)=>p.id===s.plan)?.assigned_team??signalTeamFromSlot(s.slot))}));
      const open=role==='hr'?ideaRows(await ideas.list()).map(row=>({...row,team:plans.find(p=>p.id===row.plan_id)?.assigned_team??''})):[];
      return [...regular,...open].sort((a,b)=>Number(a.closed)-Number(b.closed)||b.closes_on.localeCompare(a.closes_on));
    },
    async close(id) {
      if(role!=='hr')throw new Error('Nur HR kann Fragebögen schliessen.');
      const entries=read();
      if(!entries.some((s)=>s.id===id&&!s.closed&&s.closes_on>=today()))throw new Error('Der Fragebogen wurde bereits beendet.');
      save(entries.map((s)=>s.id===id?{...s,closed:true,closedOn:today()}:s));
    },
    async dismissedSignals() {
      return readDismissed();
    },
    async setSignalDismissed(slot,dismissed) {
      if(role!=='hr')throw new Error('Nur HR kann Hinweise bearbeiten.');
      const cur=new Set(readDismissed());
      if(dismissed)cur.add(slot); else cur.delete(slot);
      saveDismissed([...cur]);
    },
    async inbox() {
      if(role!=='mitarbeitend')return [];
      return read().filter((row)=>!row.closed&&row.people.includes(personId)&&!row.responded.includes(personId)&&row.closes_on>=today())
        .map(({id,title,questions,closes_on})=>({id,title,questions,closes_on}));
    },
    async answer(id,values) {
      if(role!=='mitarbeitend')throw new Error('Nur eingeladene Mitarbeitende können antworten.');
      const list=read();
      const item=list.find((row)=>row.id===id&&!row.closed&&row.people.includes(personId)&&!row.responded.includes(personId)&&row.closes_on>=today());
      if(!item)throw new Error('Der Fragebogen ist nicht mehr offen.');
      if(values.length!==item.questions.length||values.some((v)=>!Number.isInteger(v)||v<1||v>5))throw new Error('Bitte jede Frage beantworten.');
      save(list.map((row)=>row.id===id?{...row,responded:[...row.responded,personId],positives:row.positives.map((n,i)=>n+(values[i]>=4?1:0))}:row));
    },
  };
}
