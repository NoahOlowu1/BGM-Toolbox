import { Catalog } from './MeasureCatalog';
import { demoMeasures } from './demoStore';
import type { View } from '@/components/AppShell';
import { FeedbackInboxPage } from '@/pages/FeedbackInboxPage';
import { CasesPage } from '@/cases/CasesPage';
import { allTeams, fromSignal, type CaseSeed } from '@/cases/model';
import { demoCases } from '@/cases/store';
import {MIN_GROUP_SIZE} from '@/staff/surveyRules';
import {readDemoLocalValue,storeDemoLocalValue} from '@/lib/demoStorage';
import {ResponsesTabs} from '@/components/ResponsesTabs';
import { useEffect, useMemo, useState } from 'react';
import { HRAbsencesPage, Complaints, StaffPortal } from '@/staff/StaffPages';
import { demoAbsenceAdditions, demoPeople, offlineStaff } from '@/staff/store';
import { CATEGORY_LABELS, type Category } from '@/lib/supabase';
import { HeartPulse } from 'lucide-react';
import { needsOnlyId } from './catalog';
import { DashboardPage, type DashboardExample } from '@/pages/DashboardPage';
import { SurveyResults } from '@/staff/SurveyResults';
import { demoSurveys } from '@/staff/surveys';
import { exportDemoBackup, importDemoBackup, resetDemoStorage } from '@/lib/bgmTools';

const roles = { hr:'HR/BGM', geschaeftsleitung:'Geschäftsleitung', fuehrung:'Führungskraft', mitarbeitend:'Mitarbeitende', admin:'Technischer Admin' };
type Role = keyof typeof roles;
const seedFeedback: DashboardExample['feedback'] = [{category:'arbeitszeit',entry_count:MIN_GROUP_SIZE}];
const departments=[...new Set(demoPeople.map(person=>person.team))].map(team=>({
  team, employee_count:demoPeople.filter(person=>person.team===team).length,
}));
export function Demo() {
  const [role, setRole] = useState<Role>('hr');
  const [view,setView]=useState<View>('dashboard');
  const [caseSeed,setCaseSeed] = useState<CaseSeed|null>(null);
  const [personId,setPersonId]=useState(demoPeople[0].id);
  const person=demoPeople.find((p)=>p.id===personId)??demoPeople[0];
  const staff = useMemo(() => offlineStaff(role,personId),[role,personId]);
  const cases = useMemo(() => demoCases(role,person,demoPeople),[role,person]);
  const [entered,setEntered]=useState(demoAbsenceAdditions);
  const [feedback,setFeedback]=useState<Record<string,number>>(()=>readDemoLocalValue('feedback-counts',{}));
  const [surveys,setSurveys]=useState<Record<string,{n:number;sum:number}>>(()=>readDemoLocalValue('workload-counts',{}));
  useEffect(()=>storeDemoLocalValue('feedback-counts',feedback),[feedback]);
  useEffect(()=>storeDemoLocalValue('workload-counts',surveys),[surveys]);
  const currentExample=useMemo<DashboardExample>(() => {
    const counts=new Map<Category,number>(seedFeedback.map((row)=>[row.category,row.entry_count]));
    for (const [key,value] of Object.entries(feedback)) counts.set(key as Category,(counts.get(key as Category)??0)+value);
    const scores=new Map<Category,{n:number;sum:number}>();
    for (const [key,value] of Object.entries(surveys)) {
      const start=scores.get(key as Category)??{n:0,sum:0};
      scores.set(key as Category,{n:start.n+value.n,sum:start.sum+value.sum});
    }
    const absences=departments.map((row)=>{
      const additions=entered.filter((item)=>item.team===row.team);
      return {...row,absence_days:additions.reduce((sum,item)=>sum+item.elapsed,0),
        total_absence_count:additions.length,open_count:additions.filter((item)=>item.open).length,
        short_term_count:additions.filter((item)=>item.days!==null&&item.days<=3).length,
        long_term_count:additions.filter((item)=>item.days!==null&&item.days>10).length};
    });
    const recommendations=[...counts].filter(([,count])=>count>=MIN_GROUP_SIZE)
      .map(([category,count])=>({source:'feedback',team:null,priority:2,pattern:'feedback_'+category,
        detail:category==='arbeitszeit'?count+' anonyme Beispielrückmeldungen zur Planbarkeit von Schichten. Wähle für die Prüfung einen Bereich aus.':count+' Rückmeldungen zu '+CATEGORY_LABELS[category]+'. Bedarf im betroffenen Bereich klären.',
        suggested_measure_ids:demoMeasures.filter((m)=>m.id!==needsOnlyId&&m.category===category).slice(0,3).map((m)=>m.id)}));
    return {absences,recommendations,feedback:[...counts].filter(([,n])=>n>=MIN_GROUP_SIZE).map(([category,entry_count])=>({category,entry_count})),
      surveys:[...scores].filter(([,value])=>value.n>=MIN_GROUP_SIZE).map(([category,value])=>({category,response_count:value.n,avg_stress:value.sum/value.n}))};
  },[feedback,surveys,entered]);
  const [selectedCaseId,setSelectedCaseId]=useState<string|null>(null);
  const [fromDashboard,setFromDashboard]=useState(false);
  const inboxStore=useMemo(()=>demoSurveys(role,personId),[role,personId]);
  const hr=role==='hr';
  const allowed=hr || role==='geschaeftsleitung';
  function navigate(next:View) {
    setCaseSeed(null);setSelectedCaseId(null);setFromDashboard(false);setView(next);
    window.scrollTo(0,0);
  }
  function detail(id:string,dashboard=false) {
    navigate('cases');setSelectedCaseId(id);setFromDashboard(dashboard);
  }
  function launch(seed:CaseSeed,dashboard=false) {
    navigate('cases');setCaseSeed(seed);setFromDashboard(dashboard);
  }
  function openMeasureCase(id:string) {
    const m=demoMeasures.find(item=>item.id===id);
    if(m)launch({key:crypto.randomUUID(),category:m.category,title:m.title,problem:'',team:allTeams,measureId:id});
  }
  const navigation:{id:View;label:string}[]=[
    ...(allowed?[{id:'dashboard' as const,label:'Dashboard'}]:[]),
    {id:'cases',label:role==='fuehrung'?'Mein Team':'Themen'},
    ...(hr?([{id:'absences',label:'Fehlzeiten'},{id:'complaints',label:'Beschwerden'},{id:'surveys',label:'Rückmeldungen'},{id:'measures',label:'Bibliothek'}] as const):[]),
  ];
  return <div className="min-h-screen bg-slate-50 text-slate-900">
    <header className="bg-gradient-to-r from-slate-950 via-slate-900 to-teal-900 text-white"><div className="mx-auto flex max-w-7xl flex-wrap items-center justify-between gap-3 px-4 py-4 sm:px-7">
      <div className="flex items-center gap-2 font-semibold"><HeartPulse size={21} className="text-teal-300"/> BGM-Toolbox <span className="ml-1 rounded bg-teal-950 px-2 py-1 text-xs text-teal-200">Testversion</span></div>
      <label className="flex items-center gap-2 text-sm">Demo-Rolle <select aria-label="Demo-Rolle" className="rounded-md bg-slate-800 px-2 py-1.5" value={role} onChange={e=>{const next=e.target.value as Role;setRole(next);navigate(next==='fuehrung'?'cases':'dashboard');}}>
        {Object.entries(roles).map(([id,label]) => <option key={id} value={id}>{label}</option>)}
      </select></label>
      {['mitarbeitend','fuehrung'].includes(role)&&<label className="flex items-center gap-2 text-sm">{role==='fuehrung'?'Demo-Team':'Demo-Person'}
        <select aria-label="Demo-Person" className="rounded-md bg-slate-800 px-2 py-1.5" value={personId} onChange={(e)=>setPersonId(e.target.value)}>
          {(role==='fuehrung'?demoPeople.filter((p,i)=>demoPeople.findIndex(q=>q.team===p.team)===i):demoPeople).map((p)=><option key={p.id} value={p.id}>{role==='fuehrung'?p.team:p.full_name+' ('+p.team+')'}</option>)}
        </select></label>}
    </div></header>
    <main className="mx-auto max-w-7xl space-y-5 px-4 py-5 sm:px-7">
      {role==='hr'&&<details className="no-print rounded-lg border border-slate-200 bg-white p-2 text-sm text-slate-700"><summary className="cursor-pointer font-medium">Demo-Einstellungen</summary>
        <p><strong>Lokale Demo (Testdaten):</strong> Änderungen werden lokal in diesem Browser gespeichert. Sichere deinen Stand bei Bedarf als JSON-Datei.</p>
        <div className="mt-2 flex flex-wrap gap-2">
          <button type="button" onClick={exportDemoBackup} className="rounded-md border border-teal-300 bg-white px-2.5 py-1.5 text-xs font-semibold text-teal-900 hover:bg-teal-100">JSON-Backup speichern</button>
          <label className="cursor-pointer rounded-md border border-teal-300 bg-white px-2.5 py-1.5 text-xs font-semibold text-teal-900 hover:bg-teal-100">
            Backup laden
            <input type="file" accept="application/json,.json" className="sr-only" onChange={async (e) => {
              const file = e.target.files?.[0];
              if (!file) return;
              try { await importDemoBackup(file); window.location.reload(); }
              catch (err) { window.alert(err instanceof Error ? err.message : 'Import fehlgeschlagen.'); }
            }}/>
          </label>
          <button type="button" onClick={() => { if (window.confirm('Alle lokalen Demo-Änderungen auf den Ausgangszustand zurücksetzen?')) { resetDemoStorage(); window.location.reload(); } }} className="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100">Zurücksetzen</button>
        </div>
      </details>}
      {(allowed || role==='fuehrung') && <nav className="no-print flex flex-wrap gap-2" aria-label="BGM-Navigation">
        {navigation.map(({id,label})=><button key={id} type="button" onClick={()=>navigate(id)}
            className={'rounded-lg px-3 py-2 text-sm font-medium '+(view===id || (id==='surveys'&&view==='feedback')?'bg-slate-900 text-white':'border bg-white')}>{label}</button>)}
      </nav>}
      {role==='mitarbeitend' ? <StaffPortal key={personId} person={person} store={staff} surveys={inboxStore} cases={cases}
        feedback={async category=>setFeedback(prev=>({...prev,[category]:(prev[category]??0)+1}))}
        submitSurvey={async (category,level)=>setSurveys(prev=>({...prev,[category]:{n:(prev[category]?.n??0)+1,sum:(prev[category]?.sum??0)+level}}))}/>
      : view==='cases' && (allowed || role==='fuehrung') ? <CasesPage key={role+':'+(selectedCaseId??caseSeed?.key??'list')} store={cases} staff={staff}
          seed={caseSeed} measures={demoMeasures} role={role} initialCaseId={selectedCaseId} onBackToDashboard={fromDashboard?()=>navigate('dashboard'):undefined}/>
      : view==='dashboard' && allowed ? <DashboardPage example={currentExample} cases={cases} surveys={inboxStore} writable={hr}
          onSelectCase={id=>detail(id,true)} onOpenCases={()=>navigate('cases')} onTreatSignal={signal=>launch(fromSignal(signal),true)}
          onNewCase={()=>launch({key:crypto.randomUUID(),category:'allgemein',title:'',problem:'',team:allTeams},true)} onOpenFeedback={hr?()=>navigate('feedback'):undefined}/>
      : view==='absences' && hr ? <HRAbsencesPage store={staff} onSaved={()=>setEntered(demoAbsenceAdditions())}/>
      : view==='complaints' && hr ? <Complaints store={staff} hr/>
      : view==='surveys' && hr ? <><ResponsesTabs tab="surveys" onSelect={navigate}/><SurveyResults cases={cases} legacy={inboxStore} onOpenCase={detail}/></>
      : view==='feedback' && hr ? <><ResponsesTabs tab="feedback" onSelect={navigate}/><FeedbackInboxPage example={currentExample.feedback}/></>
      : view==='measures' && hr ? <Catalog measures={demoMeasures} onPlan={openMeasureCase}/>
      : <p className="rounded-xl border bg-white p-4">Für diese Rolle sind keine Themen freigegeben.</p>}
    </main>
  </div>;
}
