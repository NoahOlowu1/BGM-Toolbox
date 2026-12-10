import { readDemoLocalValue, storeDemoLocalValue } from '@/lib/demoStorage';
import { supabase, getErrorMessage } from '@/lib/supabase';
import { budget, today, type Plan } from '@/planning/model';
import { MIN_GROUP_SIZE, onlineMinimum } from '@/staff/surveyRules';
import { demoMeasures, originalMeasures, readLegacyPlans, writeLegacyPlans } from '@/planning/demoStore';
import { withGuideSteps } from '@/planning/restaurantGuides';
import { checkDates } from '@/planning/durations';
import { closeLocalPlanSurveys, deleteLocalPlanSurveys } from '@/staff/surveys';
import { needsOnlyId } from '@/planning/catalog';
import { detectPiiWarning } from '@/lib/bgmTools';
import { allTeams, caseQuestions, decisionValid, guideComplete, MIN_CLARIFY_RESPONSES, type CaseDecision, type CaseInvitation, type CaseLaunch, type CasePlan, type CaseRecord, type CaseResult, type CaseStore, type Kind } from './model';

async function rpc<T>(action: string, value: object = {}): Promise<T> {
  const {data,error} = await supabase.rpc('bgm_case', {action, payload: value});
  if (error) throw new Error(getErrorMessage(error));
  return data as T;
}
export const onlineCases: CaseStore = {
  list: () => rpc('list'), minimum: onlineMinimum, launch: draft => rpc('launch',draft),
  async update(id,version,action,value) {
    if(action==='adoptGuide') {
      const {error}=await supabase.rpc('adopt_restaurant_guide',{p_id:id,p_version:version});
      if(error)throw new Error(getErrorMessage(error));
      return;
    }
    await rpc(action,{id,version,value});
  },
  inbox: () => rpc('inbox'), answer: (id,scores,idea) => rpc('answer',{id,scores,idea}),
  publicMeasures: () => rpc('portal'),
};

type LocalSurvey = CaseInvitation & { people: string[]; answered: string[]; hits: number[]; ideas: string[]; closed?: boolean; comparable?: boolean };
type LocalCase = Omit<CaseRecord,'surveys'> & { forms: Partial<Record<Kind,LocalSurvey>> };
const key = 'bgm-cases-v1';
const legacyKey = 'bgm-legacy-checks-v1';
function legacyCase(p: Plan, role: string): CaseRecord {
  const {reviews,history}=readLegacyPlans();
  const checks=readDemoLocalValue<Record<string,string[]>>(legacyKey,{});
  const m=demoMeasures.find(item=>item.id===p.measure_id);
  const title=originalMeasures.find(item=>item.id===p.measure_id)?.title??m?.title??'Massnahme';
  const steps=p.custom_steps?.trim() ? p.custom_steps.split('\n').map(s=>s.trim()).filter(Boolean) : originalMeasures.find(item=>item.id===p.measure_id)?.design.steps??[];
  const start=p.start_date??p.created_at.slice(0,10);
  const end=p.end_date??p.follow_up_date??start;
  const stopped=p.status==='gestoppt';
  const legacyPlan=p.status!=='vorgemerkt' && p.measure_id!==needsOnlyId;
  return {id:p.id,key:'',category:m?.category??'allgemein',measureId:p.measure_id===needsOnlyId?undefined:p.measure_id,title,problem:role==='hr'?p.goal??'':'',team:p.assigned_team,
    version:p.version,legacy:true,legacyStatus:p.status,stopped,frozen:p.status==='eingefroren',
    finished:p.status==='abgeschlossen'||stopped,surveys:{},checkpoints:p.unified_checkpoints??[],
    stop_reason:role==='hr' && stopped ? p.unified_stop_reason??history.find(h=>h.assignment_id===p.id&&h.details.status?.nachher==='gestoppt')?.reason : undefined,
    legacyReviews:role==='hr'?reviews.filter(r=>r.assignment_id===p.id && r.evaluated_at):undefined,
    checked:steps.flatMap((step,i)=>checks[p.id]?.includes(i+':'+step)?[i]:[]),
    plan:legacyPlan?{title,measure:p.measure_id,start,end:end<start?start:end,steps,
      budget:role==='hr'?(p.unified_budget??budget(p)):0,message:role==='hr'?p.unified_message??'':''}:undefined};
}
function validSchedule(value: unknown) {
  const v=value as {start:string;end:string;budget:number};
  const iso=(d:string)=>/^\d{4}-\d{2}-\d{2}$/.test(d) && !Number.isNaN(Date.parse(d)) &&
    new Date(d).toISOString().slice(0,10)===d;
  if (!v || !iso(v.start) || !iso(v.end) || v.end<v.start || Date.parse(v.end)-Date.parse(v.start)>3650*86400000 ||
    !Number.isFinite(v.budget) || v.budget<0 || v.budget>999999999) throw new Error('Bitte Termine und Budget prüfen.');
  return v;
}
function stopReason(value:unknown) {
  if (typeof value!=='string' || !value.trim() || value.trim().length>600) throw new Error('Bitte eine kurze Begründung angeben.');
  return value.trim();
}
function deleteLegacy(id:string) {
  const data=readLegacyPlans();
  const checks=readDemoLocalValue<Record<string,string[]>>(legacyKey,{});
  delete checks[id];
  deleteLocalPlanSurveys(id);
  storeDemoLocalValue(legacyKey,checks);
  writeLegacyPlans({plans:data.plans.filter(p=>p.id!==id),reviews:data.reviews.filter(r=>r.assignment_id!==id),history:data.history.filter(h=>h.assignment_id!==id)});
}
function setLegacyState(p:Plan, action:string, value:unknown) {
  const data=readLegacyPlans();
  const old=legacyCase(p,'hr');
  let patch: Partial<Plan>={};
  if (action==='check') {
    const index=Number(value);
    const step=old.plan?.steps[index];
    if(!step)throw new Error('Umsetzungsschritt fehlt.');
    const checks=readDemoLocalValue<Record<string,string[]>>(legacyKey,{});
    const existing=checks[p.id]??[];
    const key=index+':'+step;
    checks[p.id]=existing.includes(key)?existing.filter(s=>s!==key):[...existing,key];
    storeDemoLocalValue(legacyKey,checks);
  } else if (action==='freeze' && old.plan && typeof value==='boolean') {
    patch={status:value?'eingefroren':old.plan.start<=today()?'laufend':'zugewiesen'};
  } else if (action==='schedule' && old.plan) {
    const v=validSchedule(value);
    patch={start_date:v.start,end_date:v.end,unified_budget:v.budget,
      status:old.frozen?'eingefroren':v.start<=today()?'laufend':'zugewiesen'};
  } else if (action==='stop') {
    patch={status:'gestoppt',unified_stop_reason:stopReason(value)};
    closeLocalPlanSurveys(p.id);
  } else if (action==='message' && old.plan && typeof value==='string' && value.length<=1000) {
    patch={unified_message:value};
  } else if (action==='checkpoint' && old.plan && typeof value==='string' && value<=today() && checkDates(old.plan.start,old.plan.end).includes(value)) {
    patch={unified_checkpoints:[...new Set([...(old.checkpoints??[]),value])]};
  } else if (action==='finish' && old.plan && today()>=old.plan.end) {
    patch={status:'abgeschlossen'};
  } else {
    throw new Error('Diese Aktion ist für die Massnahme nicht verfügbar.');
  }
  const details=Object.fromEntries(Object.entries(patch).map(([key,next])=>[key,{vorher:p[key as keyof Plan]??null,nachher:next}]));
  writeLegacyPlans({...data,plans:data.plans.map(row=>row.id===p.id?{...p,...patch,version:p.version+1}:row),
    history:action==='check'?data.history:[...data.history,{id:crypto.randomUUID(),assignment_id:p.id,actor_label:'Demo',occurred_at:new Date().toISOString(),
      event:action,reason:patch.unified_stop_reason??'',details}]});
}
const read = () => readDemoLocalValue<LocalCase[]>(key,[]);
const write = (rows: LocalCase[]) => storeDemoLocalValue(key,rows);
const closed = (s: LocalSurvey) => !!s.closed || s.closes_on < today();
function makeSurvey(draft: Pick<CaseLaunch,'questions'|'people'|'closes_on'>, row: LocalCase, kind: Kind, options?: string[]): LocalSurvey {
  return { id: crypto.randomUUID(), kind, title: row.title, problem: row.problem, options, questions: draft.questions,
    people: [...new Set(draft.people)], closes_on: draft.closes_on, answered: [], hits: (options ?? draft.questions).map(() => 0), ideas: [] };
}
const result = (s: LocalSurvey, role: string): CaseResult => {
  const minimum = s.kind === 'clarify' ? MIN_CLARIFY_RESPONSES : MIN_GROUP_SIZE;
  const ready = closed(s) && s.answered.length >= minimum;
  return { id:s.id, title:s.title, kind:s.kind, questions:s.questions, closes_on:s.closes_on, options:s.options, comparable:s.comparable,
    closed:closed(s), invited:role === 'hr' ? s.people.length : 0,
    count:ready || (!closed(s) && role === 'hr') ? s.answered.length : null,
    hits:ready ? s.hits : null, ideas:ready && role === 'hr' ? [...new Set(s.ideas)].sort() : undefined };
};
function visible(r: LocalCase, role: string, team: string, teamFor: (id:string)=>string|undefined): CaseRecord {
  const {forms,...record} = r;
  const surveys: CaseRecord['surveys'] = {};
  for (const survey of Object.values(forms)) {
    if (role !== 'fuehrung' || survey.people.every(id => team === teamFor(id))) surveys[survey.kind] = result(survey,role);
  }
  if (role === 'hr') return {...record,surveys};
  const plan = record.plan && {...record.plan, budget: 0, message:''};
  return {id:record.id,key:role==='geschaeftsleitung' && record.key.startsWith('signal:')?record.key:'',category:'',title:record.title,problem:'',team:record.team,
    version:record.version,checked:record.checked,checkpoints:record.checkpoints,finished:record.finished,frozen:record.frozen,stopped:record.stopped,plan,surveys};
}
export function demoCases(role: string, person: {id:string;team:string}, people: {id:string;team:string}[]): CaseStore {
  const teamFor = (id:string) => people.find(p => p.id === id)?.team;
  const assertHr = () => {if (role !== 'hr') throw new Error('Diese Aktion ist HR vorbehalten.');};
  return {
    minimum: async () => MIN_GROUP_SIZE,
    async list() {
      const rows=read();
      const result:CaseRecord[]=rows.filter(r=>role==='hr' || role==='geschaeftsleitung' || (role==='fuehrung' && !!r.plan && r.team===person.team))
        .map(r=>({...visible(r,role,person.team,teamFor),legacyReviews:role==='hr'?readLegacyPlans().reviews.filter(v=>v.assignment_id===r.id&&v.evaluated_at):undefined}));
      if (['hr','geschaeftsleitung','fuehrung'].includes(role)) {
        const ids=new Set(rows.map(r=>r.id));
        result.push(...readLegacyPlans().plans.filter(p=>!ids.has(p.id) && (role!=='fuehrung' || (p.assigned_team===person.team && p.status!=='vorgemerkt' && p.measure_id!==needsOnlyId)))
          .map(p=>legacyCase(p,role)));
      }
      return result;
    },
    async launch(draft) {
      assertHr();
      const rows = read();
      const old = rows.find(r => r.key === draft.key && !r.finished);
      if (old) return old.id;
      const {people: invites,questions,closes_on,...seed} = draft;
      if (!seed.title.trim() || !seed.problem.trim() || (invites.length && (questions.length!==3 || questions.some(q=>q.trim().length<5) || closes_on<today()))) throw new Error('Bitte Thema, Problem und gültige Fragen angeben.');
      const row: LocalCase = {...seed,id:crypto.randomUUID(),version:1,checked:[],forms:{}};
      if (invites.length) row.forms.clarify = makeSurvey({people:invites,questions,closes_on},row,'clarify');
      write([...rows,row]); return row.id;
    },
    async update(id,version,action,value) {
      if (action !== 'check' || role !== 'fuehrung') assertHr();
      const rows = read();
      let row = rows.find(r=>r.id===id);
      const previous=readLegacyPlans().plans.find(p=>p.id===id);
      if (!row && previous) {
        const old=legacyCase(previous,role);
        if (old.version!==version || (role==='fuehrung' && old.team!==person.team)) throw new Error('Diese Massnahme ist nicht verfügbar.');
        if (action==='delete') {deleteLegacy(id);return;}
        if (old.finished || (old.frozen && !['freeze','schedule','stop'].includes(action))) throw new Error('Diese Massnahme kann derzeit nicht bearbeitet werden.');
        if ((action==='decision' && !old.plan) || (['impact','adoptGuide'].includes(action) && old.plan)) {
          const {surveys: _surveys,...rest}=old;
          void _surveys;
          row={...rest,key:'legacy:'+id,legacy:false,legacyStatus:undefined,legacyReviews:undefined,forms:{}};
          rows.push(row);
        } else {
          setLegacyState(previous,action,value);
          return;
        }
      }
      if (!row || row.version!==version) throw new Error('Das Thema wurde geändert. Bitte lade es erneut.');
      if (role==='fuehrung' && (row.team!==person.team || !row.plan)) throw new Error('Dieses Thema ist nicht verfügbar.');
      if (action==='delete') {if(previous)deleteLegacy(id);write(rows.filter(r=>r.id!==id));return;}
      if (row.finished || (row.frozen && !['freeze','schedule','stop'].includes(action))) throw new Error('Dieses Thema kann derzeit nicht bearbeitet werden.');
      switch (action) {
        case 'freeze':
          if (!row.plan || typeof value!=='boolean') throw new Error('Eine geplante Massnahme ist erforderlich.');
          row.frozen=value; break;
        case 'schedule':
          if (!row.plan) throw new Error('Eine geplante Massnahme ist erforderlich.');
          row.plan={...row.plan,...validSchedule(value)};break;
        case 'stop':
          row.stop_reason=stopReason(value);row.stopped=true;row.finished=true;row.frozen=false;
          if(previous)closeLocalPlanSurveys(id);
          for(const survey of Object.values(row.forms)) survey.closed=true;
          break;
        case 'close': {
          const survey = row.forms[value as Kind];
          if (!survey) throw new Error('Befragung fehlt.');
          survey.closed = true; break;
        }
        case 'groups': row.groups = value as CaseRecord['groups']; break;
        case 'ideaStep': {
          const base=row.forms.clarify;
          if (row.plan || !base || !closed(base) || base.answered.length<MIN_CLARIFY_RESPONSES || !base.ideas.includes(String(value))) throw new Error('Diese Idee ist nicht verfügbar.');
          row.ideaSteps=[...new Set([...(row.ideaSteps??[]),String(value)])];
          break;
        }
        case 'decision': {
          const d = value as CaseDecision;
          if (!decisionValid(d) || Object.values(row.forms).some(s => !closed(s)) || row.plan) throw new Error('Bitte einen gültigen Entscheid erfassen.');
          row.decision = d;
          row.finished = d.outcome === 'abschliessen'; break;
        }
        case 'adoptGuide': {
          const guide=demoMeasures.find(m=>m.id===row.plan?.measure)?.design.guide;
          if(!row.plan || row.plan.guide || !guide)throw new Error('Für diese Massnahme sind keine neuen Meilensteine verfügbar.');
          row.plan=withGuideSteps(row.plan,guide);
          break;
        }
        case 'plan': {
          const plan = value as CasePlan;
          if (row.plan || row.decision?.outcome !== 'umsetzen' || !plan.steps.length || !plan.title.trim() || plan.start < today() || plan.end < plan.start || !Number.isFinite(plan.budget) || plan.budget < 0) throw new Error('Bitte einen gültigen Plan erfassen.');
          const guide=demoMeasures.find(m=>m.id===plan.measure)?.design.guide;
          row.plan = guide ? withGuideSteps(plan,guide) : {...plan,guide:undefined}; break;
        }
        case 'message': if (row.plan) row.plan.message = String(value); break;
        case 'check': {
          const index = Number(value);
          if (!row.plan || !Number.isInteger(index) || !row.plan.steps[index]) throw new Error('Umsetzungsschritt fehlt.');
          row.checked = row.checked.includes(index) ? row.checked.filter(i => i !== index) : [...row.checked,index];
          break;
        }
        case 'checkpoint': row.checkpoints = [...new Set([...(row.checkpoints ?? []),String(value)])]; break;
        case 'vote':
        case 'impact': {
          const base = row.forms.clarify;
          if ((base && !closed(base)) || row.forms[action] || (action === 'vote' ? !base || !!row.decision : !row.plan || row.plan.end>today())) throw new Error('Diese Befragung kann noch nicht starten.');
          const draft = value as {closes_on:string;options?:string[]};
          const invited = base?.people ?? people.filter(p=>row.team===allTeams || p.team===row.team).map(p=>p.id);
          if (!invited.length || draft.closes_on<today() || (action==='vote' && (!draft.options || draft.options.length<2 || draft.options.length>3))) throw new Error('Bitte die Einladung und Antwortfrist prüfen.');
          row.forms[action] = makeSurvey({...draft,people:invited,questions:action === 'vote' ? ['Welche Massnahme sollen wir ausprobieren?'] : base?.questions ?? caseQuestions.allgemein},row,action,draft.options);
          row.forms[action]!.comparable = action==='impact' && !!base;
          break;
        }
        case 'finish':
          if(row.plan && !guideComplete(row.plan,row.checked))throw new Error('Hake zuerst die Zwischenziele der Meilensteine ab.');
          if (!row.plan || row.plan.end>today() || ((row.forms.clarify || people.some(p=>p.team===row.team || row.team===allTeams)) && (!row.forms.impact || !closed(row.forms.impact)))) throw new Error('Schliesse zuerst die Wirkungsmessung ab.');
          row.finished = true; break;
        default: throw new Error('Unbekannte Aktion.');
      }
      row.version++; write(rows);
    },
    async inbox() {
      if (role !== 'mitarbeitend') return [];
      return read().filter(r=>!r.frozen&&!r.stopped).flatMap(r => Object.values(r.forms)).filter(s => !closed(s) && s.people.includes(person.id) && !s.answered.includes(person.id))
        .map(({id,kind,title,problem,questions,closes_on,options}) => ({id,kind,title,problem,questions,closes_on,options}));
    },
    async answer(id,scores,idea) {
      if (role !== 'mitarbeitend') throw new Error('Nur eingeladene Mitarbeitende können antworten.');
      const rows = read();
      const survey = rows.filter(r=>!r.frozen&&!r.stopped).flatMap(r=>Object.values(r.forms)).find(s=>s.id===id);
      if (!survey || closed(survey) || !survey.people.includes(person.id) || survey.answered.includes(person.id)) throw new Error('Befragung ist nicht mehr offen.');
      if (scores.length !== survey.questions.length || scores.some(n => !Number.isInteger(n) || n < 1 || n > (survey.options?.length ?? 5))) throw new Error('Bitte beantworte alle Fragen.');
      if (idea && detectPiiWarning(idea)) throw new Error('Bitte entferne personenbezogene Angaben.');
      survey.answered.push(person.id);
      survey.hits = survey.hits.map((n,i) => n + Number(survey.kind === 'vote' ? scores[0] === i + 1 : scores[i] >= 4));
      if (survey.kind === 'clarify' && idea?.trim()) survey.ideas.push(idea.trim().slice(0,800));
      write(rows);
    },
    async simulateSurvey(id,kind,mode) {
      assertHr();
      const rows=read();
      const row=rows.find(r=>r.id===id);
      const survey=row?.forms[kind];
      if(!row || row.frozen || row.finished || !survey || closed(survey)) throw new Error('Die Befragung ist nicht offen.');
      const minimum=kind==='clarify'?MIN_CLARIFY_RESPONSES:MIN_GROUP_SIZE;
      const needed=Math.max(0,minimum-survey.answered.length);
      const participants=survey.people.filter(p=>!survey.answered.includes(p)).slice(0,needed);
      if(participants.length<needed)throw new Error(`Für ${minimum} Antworten müssen mindestens ${minimum} Personen eingeladen sein.`);
      survey.answered.push(...participants);
      survey.hits=survey.hits.map((n,i)=>n+(kind==='vote'?(i===(mode==='ok'?0:1)?needed:0):Math.min(needed,mode==='ok'?Math.max(0,needed-i):Math.min(2,i))));
      if(kind==='clarify' && needed && !survey.ideas.length) survey.ideas.push(mode==='problem'
        ?'Abläufe früher abstimmen und im Team testen.':'Die neue Regelmässigkeit im Team beibehalten.');
      survey.closed=true;
      row.version++;write(rows);
    },
    async publicMeasures() {
      if (role!=='mitarbeitend') return [];
      const rows=read();
      const ids=new Set(rows.map(r=>r.id));
      const inScope=(team:string)=>[person.team,allTeams,'Alle Bereiche'].some(t=>t.trim().toLowerCase()===team.trim().toLowerCase());
      const live=rows.flatMap(r=>r.plan && !r.frozen && !r.stopped && inScope(r.team)
        ? [{id:r.id,title:r.plan.title,team:r.team,start:r.plan.start,end:r.plan.end,message:r.plan.message,finished:!!r.finished}] : []);
      return [...live,...readLegacyPlans().plans.filter(p=>!ids.has(p.id) && p.status!=='vorgemerkt' && p.status!=='eingefroren' &&
        p.status!=='gestoppt' && inScope(p.assigned_team)).flatMap(p=>{
          const r=legacyCase(p,'hr');
          return r.plan?[{id:r.id,title:r.plan.title,team:r.team,start:r.plan.start,end:r.plan.end,message:r.plan.message,finished:!!r.finished}]:[];
        })];
    },
  };
}
