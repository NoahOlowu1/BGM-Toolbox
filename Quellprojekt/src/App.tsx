import { CasesPage } from '@/cases/CasesPage';
import { fromSignal, type CaseSeed } from '@/cases/model';
import { onlineCases } from '@/cases/store';
import {ResponsesTabs} from '@/components/ResponsesTabs';
import { useEffect, useMemo, useState } from 'react';
import { AuthProvider } from '@/context/AuthContext';
import { useAuth } from '@/context/useAuth';
import { LoginPage } from '@/pages/LoginPage';
import { HRAbsencesPage, StaffPortal } from '@/staff/StaffPages';
import { onlineStaff } from '@/staff/store';
import { DashboardPage } from '@/pages/DashboardPage';
import { FeedbackInboxPage } from '@/pages/FeedbackInboxPage';
import { AuditLogPage } from '@/pages/AuditLogPage';
import { FeedbackPage } from '@/pages/FeedbackPage';
import { AppShell, type View } from '@/components/AppShell';
import { backendConfigured } from '@/lib/supabase';
import { Demo } from '@/planning/Demo';
import { PollResponse } from '@/planning/PollResponse';
import { onlineSurveys } from '@/staff/surveys';
import { SurveyResults } from '@/staff/SurveyResults';
import { PasswordChangePage } from '@/pages/PasswordChangePage';
import { UserManagementPage } from '@/pages/UserManagementPage';

import { Catalog } from '@/planning/MeasureCatalog';
import { loadMeasures } from '@/planning/online';
import type { Measure } from '@/planning/catalog';
import { allTeams } from '@/cases/model';
import { ThemeProvider, ThemeToggle } from '@/context/ThemeContext';

function AuthenticatedApp() {
  const {profile,hasPermission,signOut}=useAuth();
  const role=profile?.role??'mitarbeitend';
  const staff=useMemo(()=>onlineStaff(role),[role]);
  const hr=role==='hr';
  const [view,setView]=useState<View>(()=>role==='mitarbeitend'&&hasPermission('users.manage')?'portal':hasPermission('users.manage')?'users':role==='fuehrung'?'cases':'dashboard');
  const [seed,setSeed]=useState<CaseSeed|null>(null);
  const [selectedCaseId,setSelectedCaseId]=useState<string|null>(null);
  const [fromDashboard,setFromDashboard]=useState(false);
  const [measures,setMeasures]=useState<Measure[]>([]);
  const [error,setError]=useState('');
  useEffect(()=>{
    if(!hr||profile?.must_change_password)return;
    let active=true;
    loadMeasures().then(rows=>{if(active)setMeasures(rows);}).catch(e=>{if(active)setError(e.message);});
    return ()=>{active=false;};
  },[hr,profile?.must_change_password]);
  if(!profile)return <div className="p-5"><p>Ihr Konto ist noch nicht vollständig eingerichtet.</p><button className="mt-2 underline" onClick={signOut}>Abmelden</button></div>;
  if(profile.must_change_password)return <PasswordChangePage/>;
  if(role==='mitarbeitend'&&!hasPermission('users.manage'))return <AppShell><StaffPortal person={profile} store={staff} surveys={onlineSurveys} cases={onlineCases}/></AppShell>;
  const active=view;
  function navigate(next:View) {
    setSeed(null);setSelectedCaseId(null);setFromDashboard(false);setView(next);
    window.scrollTo(0,0);
  }
  function detail(id:string, dashboard=false) {
    navigate('cases');setSelectedCaseId(id);setFromDashboard(dashboard);
  }
  function launch(draft:CaseSeed, dashboard=false) {
    navigate('cases');setSeed(draft);setFromDashboard(dashboard);
  }
  function openMeasureCase(id:string) {
    const m=measures.find(item=>item.id===id);
    if(m)launch({key:crypto.randomUUID(),category:m.category,title:m.title,problem:'',team:allTeams,measureId:id});
  }
  return <AppShell view={active} setView={navigate}>
    {error && <p role="alert" className="text-sm text-red-800">{error}</p>}
    {active==='dashboard' && (hr || role==='geschaeftsleitung') && <DashboardPage cases={onlineCases} surveys={onlineSurveys} writable={hr}
      onSelectCase={id=>detail(id,true)} onOpenCases={()=>navigate('cases')} onTreatSignal={signal=>launch(fromSignal(signal),true)}
      onNewCase={()=>launch({key:crypto.randomUUID(),category:'allgemein',title:'',problem:'',team:allTeams},true)} onOpenFeedback={hr?()=>navigate('feedback'):undefined}/>}
    {active==='cases' && <CasesPage key={selectedCaseId??seed?.key??'list'} store={onlineCases} staff={staff} seed={seed} measures={measures} role={role}
      initialCaseId={selectedCaseId} onBackToDashboard={fromDashboard?()=>navigate('dashboard'):undefined}/>}
    {active==='portal' && role==='mitarbeitend' && <StaffPortal person={profile} store={staff} surveys={onlineSurveys} cases={onlineCases}/>}
    {active==='absences' && hr && <HRAbsencesPage store={staff}/>}
    {active==='surveys' && hr && <><ResponsesTabs tab="surveys" onSelect={navigate}/><SurveyResults cases={onlineCases} legacy={onlineSurveys} onOpenCase={detail}/></>}
    {active==='feedback' && hr && <><ResponsesTabs tab="feedback" onSelect={navigate}/><FeedbackInboxPage staff={staff}/></>}
    {active==='measures' && hr && <Catalog measures={measures} onPlan={openMeasureCase}/>}
    {active==='audit' && hasPermission('audit.read') && <AuditLogPage/>}
    {active==='users' && hasPermission('users.manage') && <UserManagementPage/>}
  </AppShell>;
}

function Root() {
  const { session, loading, totpRequired, sessionError, signOut } = useAuth();
  if (window.location.pathname === '/feedback') return <FeedbackPage />;
  if (loading) return <p className="p-5">Laden …</p>;
  if (session && sessionError) return <div className="p-5"><p role="alert">{sessionError}</p><button className="mt-2 underline" onClick={signOut}>Abmelden</button></div>;
  if (!session || totpRequired) return <LoginPage />;
  return <AuthenticatedApp key={session.user.id} />;
}

export default function App() {
  const content=!backendConfigured ? <Demo/>
    : window.location.pathname === '/umfrage' ? <PollResponse/>
    : <AuthProvider><Root/></AuthProvider>;
  return <ThemeProvider>{content}<ThemeToggle/></ThemeProvider>;
}
