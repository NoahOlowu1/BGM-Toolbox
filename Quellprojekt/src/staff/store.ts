import {demoStorageKey} from '@/lib/demoStorage';
import { getErrorMessage, supabase, type Role } from '@/lib/supabase';
import { addDays, today } from '@/planning/model';
import { isOpenAbsence, swissInput, validateAbsence, type Absence, type Complaint, type Person, type StaffStore } from './model';

type Result = {data:unknown;error:unknown};
function checked<T>({data,error}:Result):T {
  if (error) throw new Error(getErrorMessage(error));
  return data as T;
}
async function peopleWithRoles(roles:Role[]) {
  const people:Person[]=[];
  for(let start=0;;start+=500) {
    const result=await supabase.from('app_users').select('id,full_name,personnel_no,team')
      .in('role',roles).order('full_name').order('id').range(start,start+499);
    const page=checked<Person[]>(result)??[];
    people.push(...page);
    if(page.length<500)return people;
  }
}
export function onlineStaff(role:Role):StaffStore {
  return {
    staff:()=>role==='hr'?peopleWithRoles(['mitarbeitend']):Promise.resolve([]),
    reviewOwners:()=>role==='hr'?peopleWithRoles(['hr','geschaeftsleitung','fuehrung','mitarbeitend']):Promise.resolve([]),
    async setNumber(id,value) { checked(await supabase.rpc('set_personnel_number',{p_user:id,p_number:value})); },
    async absences(id) {
      const result=await supabase.from('absences').select('id,user_id,start_date,days,starts_at,ends_at,work_minutes,updated_at')
        .eq('user_id',id).order('start_date',{ascending:false}).order('starts_at',{ascending:false,nullsFirst:false});
      return checked<Absence[]>(result) ?? [];
    },
    async openAbsences() {
      if(role!=='hr')return [];
      const rows:Absence[]=[];
      for(let offset=0;;offset+=500) {
        const page=checked<Absence[]>(await supabase.from('absences').select('id,user_id,start_date,days,starts_at,ends_at,work_minutes,updated_at')
          .not('starts_at','is',null).is('ends_at',null).order('starts_at').order('id').range(offset,offset+499))??[];
        rows.push(...page);
        if(page.length<500)return rows;
      }
    },
    async saveAbsence(id,value,original) {
      validateAbsence(value);
      checked(await supabase.rpc('save_hr_absence',{
        p_user:id,p_start:value.start,p_end:value.end,p_work_minutes:value.workMinutes,
        p_id:original?.id ?? null,p_updated:original?.updated_at ?? null,
      }));
    },
    async complaints() { return checked<Complaint[]>(await supabase.rpc(role==='hr'?'hr_employee_complaints':'my_employee_complaints')) ?? []; },
    async submitComplaint(d) { checked(await supabase.rpc('submit_employee_complaint',{p_category:d.category,p_subject:d.subject,p_message:d.message})); },
    async setComplaintStatus(id,value) { checked(await supabase.rpc('set_employee_complaint_status',{p_id:id,p_status:value})); },
  };
}

export const demoPeople:Person[] = [
  {id:'staff-1',full_name:'Mia Keller',personnel_no:'1001',team:'Logistik'},
  {id:'staff-2',full_name:'Luca Steiner',personnel_no:'1002',team:'Administration'},
  {id:'staff-3',full_name:'Nora Meier',personnel_no:'1003',team:'Werkhof'},
  {id:'staff-4',full_name:'Elif Kaya',personnel_no:'1004',team:'Logistik'},
  {id:'staff-5',full_name:'Sven Frei',personnel_no:'1005',team:'Logistik'},
  {id:'staff-6',full_name:'Aylin Vogel',personnel_no:'1006',team:'Logistik'},
  {id:'staff-7',full_name:'Dario Bernasconi',personnel_no:'1007',team:'Logistik'},
  {id:'staff-8',full_name:'Reto Brunner',personnel_no:'1008',team:'Werkhof'},
  {id:'staff-9',full_name:'Marco Huber',personnel_no:'1009',team:'Werkhof'},
  {id:'staff-10',full_name:'Tanja Schmid',personnel_no:'1010',team:'Werkhof'},
  {id:'staff-11',full_name:'Beat Zimmermann',personnel_no:'1011',team:'Werkhof'},
  {id:'staff-12',full_name:'Nina Gerber',personnel_no:'1012',team:'Administration'},
  {id:'staff-13',full_name:'Simon Wyss',personnel_no:'1013',team:'Administration'},
  {id:'staff-14',full_name:'Laura Baumann',personnel_no:'1014',team:'Administration'},
  {id:'staff-15',full_name:'Janis Moser',personnel_no:'1015',team:'Administration'},
];
type DemoState = {people:Person[];absences:Absence[];complaints:(Complaint&{user_id:string})[]};
const demoKey='bgm-staff-portal-v1';
const now=today();
const shortDay=addDays(now,-12);
const longerDay=addDays(now,-22);
const openDay=addDays(now,-1);
let memory:DemoState={people:demoPeople,complaints:[],absences:[
  {id:'test-absence-1',user_id:'staff-1',start_date:shortDay,days:1,starts_at:shortDay+'T08:00',ends_at:shortDay+'T17:00',work_minutes:480,updated_at:shortDay+'T17:00'},
  {id:'test-absence-2',user_id:'staff-7',start_date:longerDay,days:4,starts_at:longerDay+'T08:00',ends_at:addDays(longerDay,3)+'T17:00',work_minutes:1920,updated_at:addDays(longerDay,3)+'T17:00'},
  {id:'test-absence-3',user_id:'staff-2',start_date:openDay,days:null,starts_at:openDay+'T08:00',ends_at:null,work_minutes:null,updated_at:openDay+'T08:00'},
]};
function getDemo(): DemoState {
  try {
    const raw=localStorage.getItem(demoStorageKey(demoKey));
    if (raw) {
      const parsed = JSON.parse(raw) as DemoState;
      const known = new Set(parsed.people.map((p)=>p.id));
      const missing = demoPeople.filter((p)=>!known.has(p.id));
      return missing.length ? {...parsed, people:[...parsed.people, ...missing]} : parsed;
    }
  } catch { /* optional device storage */ }
  return memory;
}
function saveDemo(value:DemoState) {
  memory=value;
  try { localStorage.setItem(demoStorageKey(demoKey),JSON.stringify(value)); } catch { /* in-memory fallback */ }
}
export function demoAbsenceAdditions() {
  const data=getDemo();
  const finalDay=today();
  const earliest=addDays(finalDay,-89);
  const teamFor=new Map(data.people.map((p)=>[p.id,p.team]));
  return data.absences.filter((absence)=>absence.start_date<=finalDay).flatMap((absence)=>{
    const open=isOpenAbsence(absence);
    const end=open?finalDay:addDays(absence.start_date,(absence.days??1)-1);
    if(end<earliest)return [];
    const from=absence.start_date<earliest?earliest:absence.start_date;
    const to=end>finalDay?finalDay:end;
    return [{team:teamFor.get(absence.user_id),days:absence.days,elapsed:(Date.parse(to)-Date.parse(from))/86_400_000+1,open}];
  });
}
export function offlineStaff(role:Role,userId:string):StaffStore {
  const requireHR=()=>{ if(role!=='hr') throw new Error('Nur HR darf diese Daten bearbeiten.'); };
  return {
    async staff() { return role==='hr'?getDemo().people:[]; },
    async reviewOwners() { return role==='hr'?getDemo().people:[]; },
    async setNumber(id,value) {
      requireHR();
      const data=getDemo();
      const clean=value.trim();
      if (clean && data.people.some((p)=>p.id!==id && p.personnel_no?.toLowerCase()===clean.toLowerCase())) {
        throw new Error('Diese Personalnummer ist bereits vergeben.');
      }
      saveDemo({...data,people:data.people.map((p)=>p.id===id?{...p,personnel_no:clean||null}:p)});
    },
    async absences(id) {
      if(role!=='hr' && (role!=='mitarbeitend'||userId!==id)) return [];
      return getDemo().absences.filter(a=>a.user_id===id).sort((a,b)=>(b.starts_at??b.start_date).localeCompare(a.starts_at??a.start_date));
    },
    async openAbsences() {return role==='hr'?getDemo().absences.filter(isOpenAbsence).sort((a,b)=>a.start_date.localeCompare(b.start_date)):[];},
    async saveAbsence(id,value,original) {
      requireHR(); validateAbsence(value);
      const data=getDemo();
      if (value.workMinutes!==null && value.workMinutes>(Date.parse((value.end??swissInput(new Date().toISOString()))+'Z')-Date.parse(value.start+'Z'))/60000) {
        throw new Error('Die ausgefallenen Arbeitsminuten überschreiten den Zeitraum.');
      }
      if (data.absences.some((a)=>a.user_id===id && a.id!==original?.id && a.starts_at
        && (!value.end||swissInput(a.starts_at)<value.end) && (!a.ends_at||swissInput(a.ends_at)>value.start))) {
        throw new Error('Für diese Person besteht bereits eine überlappende Fehlzeit.');
      }
      if (original && !data.absences.some((a)=>a.id===original.id && a.user_id===id && a.updated_at===original.updated_at)) throw new Error('Die Fehlzeit wurde inzwischen geändert.');
      const date=value.start.slice(0,10);
      const days=value.end?Math.ceil((Date.parse(value.end+'Z')-Date.parse(date+'T00:00Z'))/86400000):null;
      const item={id:original?.id??crypto.randomUUID(),user_id:id,start_date:date,days,starts_at:value.start,
        ends_at:value.end,work_minutes:value.workMinutes,updated_at:new Date().toISOString()};
      saveDemo({...data,absences:[item,...data.absences.filter((a)=>a.id!==item.id)]});
    },
    async complaints() {
      const data=getDemo();
      return data.complaints.filter((c)=>role==='hr'||(role==='mitarbeitend'&&c.user_id===userId))
        .map((item)=>role==='hr'?{...item,...data.people.find((p)=>p.id===item.user_id),id:item.id}:item);
    },
    async submitComplaint(d) {
      if(role!=='mitarbeitend') throw new Error('Diese Funktion steht Mitarbeitenden zur Verfügung.');
      const data=getDemo();
      saveDemo({...data,complaints:[{...d,id:crypto.randomUUID(),user_id:userId,status:'neu',created_at:new Date().toISOString()},...data.complaints]});
    },
    async setComplaintStatus(id,value) {
      requireHR();
      const data=getDemo();
      saveDemo({...data,complaints:data.complaints.map((c)=>c.id===id?{...c,status:value}:c)});
    },
  };
}
