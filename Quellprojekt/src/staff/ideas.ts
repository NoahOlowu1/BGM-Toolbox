import {MIN_GROUP_SIZE} from './surveyRules';
import { supabase, getErrorMessage } from '@/lib/supabase';
import { readDemoLocalValue, storeDemoLocalValue } from '@/lib/demoStorage';
import { today } from '@/planning/model';

export type IdeaSurvey={id:string;plan:string;title:string;deadline:string;questions:string[];problem?:string};
export type IdeaSummary=IdeaSurvey & {closed:boolean;invited:number;responses:number|null;answers:string[][]|null};
export type IdeaIndex=IdeaSurvey & {team:string;closed:boolean;invited:number;responses:number|null;ready:boolean};
export type IdeaStore={
  list:()=>Promise<IdeaIndex[]>;
  summary:(plan:string)=>Promise<IdeaSummary|null>;
  inbox:()=>Promise<IdeaSurvey[]>;
  answer:(id:string,values:string[])=>Promise<void>;
  close:(id:string)=>Promise<void>;
};

async function rpc<T>(action:string,payload:object={}):Promise<T>{
  const {data,error}=await supabase.rpc('measure_ideas',{p_action:action,p:payload});
  if(error)throw new Error(getErrorMessage(error));
  return data as T;
}
export const onlineIdeas:IdeaStore={
  list:()=>rpc('list'),
  summary:plan=>rpc('summary',{plan}),
  inbox:()=>rpc('inbox'),
  answer:(id,values)=>rpc('answer',{id,values}),
  close:id=>rpc('close',{id}),
};

type LocalSurvey=IdeaSurvey & {people:string[];answered:string[];answers:string[][];closed:boolean};
const key='measure-ideas-v1';
let memory:LocalSurvey[]=[];
const read=()=>readDemoLocalValue(key,memory);
function write(rows:LocalSurvey[]){memory=rows;storeDemoLocalValue(key,rows);}
const isClosed=(row:LocalSurvey)=>row.closed||row.deadline<today();
const publicSurvey=({id,plan,title,deadline,questions,problem}:IdeaSurvey)=>({id,plan,title,deadline,questions,problem});
export function deleteLocalIdeas(plan:string){write(read().filter(row=>row.plan!==plan));}

export function closeLocalIdeas(plan:string){write(read().map(row=>row.plan===plan?{...row,closed:true}:row));}

export function demoIdeas(role:string,person:string):IdeaStore{
  function hr(){if(role!=='hr')throw new Error('Diese Aktion ist HR vorbehalten.');}
  return {
    async list(){
      hr();
      return read().map(row=>({...publicSurvey(row),team:'',closed:isClosed(row),invited:row.people.length,
        responses:!isClosed(row)||row.answers.length>=MIN_GROUP_SIZE?row.answers.length:null,
        ready:row.deadline<today()&&row.answers.length>=MIN_GROUP_SIZE}));
    },
    async summary(plan){
      hr();
      const row=read().find(s=>s.plan===plan);if(!row)return null;
      return {...publicSurvey(row),closed:isClosed(row),invited:row.people.length,responses:!isClosed(row)||row.answers.length>=MIN_GROUP_SIZE?row.answers.length:null,
        answers:row.deadline<today()&&row.answers.length>=MIN_GROUP_SIZE?[...row.answers].sort((a,b)=>a.join().localeCompare(b.join(),'de')):null};
    },
    async close(id){hr();write(read().map(row=>row.id===id?{...row,closed:true}:row));},
    async inbox(){
      if(role!=='mitarbeitend')return [];
      return read().filter(row=>!isClosed(row)&&row.people.includes(person)&&!row.answered.includes(person)).map(publicSurvey);
    },
    async answer(id,values){
      const rows=read();const row=rows.find(r=>r.id===id);
      if(role!=='mitarbeitend'||!row||isClosed(row)||!row.people.includes(person)||row.answered.includes(person))throw new Error('Diese Einladung ist nicht mehr offen.');
      const clean=values.map(v=>v.trim());
      if(clean.length!==row.questions.length||!clean.some(Boolean)||clean.some(v=>v.length>800))throw new Error('Bitte mindestens eine Frage beantworten. Pro Antwort sind 800 Zeichen möglich.');
      write(rows.map(r=>r.id===id?{...r,answered:[...r.answered,person],answers:[...r.answers,clean]}:r));
    },
  };
}
