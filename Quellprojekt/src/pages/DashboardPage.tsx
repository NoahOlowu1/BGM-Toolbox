import { useEffect, useState } from 'react';
import { supabase, getErrorMessage, CATEGORY_LABELS, type Category } from '@/lib/supabase';
import { AbsenceBars } from '@/components/AbsenceBars';
import { SignalCheckCard } from '@/components/SignalCheckCard';
import { signalSlotFor, type SignalItem } from '@/components/signals';
import { CaseTimeline } from '@/cases/CaseTimeline';
import { caseDue, caseStatus, type CaseRecord, type CaseStore } from '@/cases/model';
import { today } from '@/planning/model';
import { MIN_GROUP_SIZE } from '@/staff/surveyRules';
import type { SurveyStore } from '@/staff/surveys';
import { Users, CalendarDays, Clock, Lock, Flag, ChevronRight, ClipboardCheck, PlayCircle } from 'lucide-react';

interface AbsenceStats {
  team: string;
  employee_count: number;
  absence_days: number;
  total_absence_count: number;
  short_term_count: number;
  long_term_count: number;
  open_count?: number;
}

export type PatternSuggestion = SignalItem;

interface SurveyAgg {
  category: Category;
  response_count: number;
  avg_stress: number;
}

interface FeedbackAgg {
  category: Category;
  entry_count: number;
}

const formatRate = new Intl.NumberFormat('de-CH', { style: 'percent', minimumFractionDigits: 1, maximumFractionDigits: 1 });

export type DashboardExample = {
  absences: AbsenceStats[];
  recommendations: PatternSuggestion[];
  surveys: SurveyAgg[];
  feedback: FeedbackAgg[];
};

export function DashboardPage({cases, surveys, example, writable, onTreatSignal, onSelectCase, onOpenCases, onNewCase, onOpenFeedback}: {
  cases: CaseStore; surveys: SurveyStore; example?: DashboardExample; writable: boolean;
  onTreatSignal?: (signal: SignalItem) => void; onSelectCase: (id:string)=>void; onOpenCases:()=>void;
  onNewCase?: ()=>void; onOpenFeedback?: ()=>void;
}) {
  const [records,setRecords]=useState<CaseRecord[]>();
  const [stats,setStats]=useState<DashboardExample>();
  const [minimum,setMinimum]=useState(MIN_GROUP_SIZE);
  const [dismissed,setDismissed]=useState<string[]>([]);
  const [showDismissed,setShowDismissed]=useState(false);
  const [showAll,setShowAll]=useState(false);
  const [workError,setWorkError]=useState('');
  const [statsError,setStatsError]=useState('');
  useEffect(()=>{
    let live=true;
    cases.list().then(rows=>{if(live)setRecords(rows);}).catch(e=>{if(live)setWorkError(getErrorMessage(e));});
    cases.minimum().then(n=>{if(live)setMinimum(n);}).catch(()=>{});
    surveys.dismissedSignals?.().then(rows=>{if(live)setDismissed(rows);}).catch(()=>{});
    if (!example) {
      Promise.all([supabase.rpc('absence_stats'),supabase.rpc('pattern_suggestions'),supabase.rpc('survey_aggregate'),supabase.rpc('feedback_aggregate')])
        .then(([a,p,s,f])=>{
          const failure=a.error??p.error??s.error??f.error;
          if(failure)throw failure;
          if(live)setStats({absences:a.data??[],recommendations:p.data??[],surveys:s.data??[],feedback:f.data??[]});
        }).catch(e=>{if(live)setStatsError(getErrorMessage(e));});
    }
    return ()=>{live=false;};
  },[cases,surveys,example]);
  const snapshot=example??stats;
  const absenceStats=snapshot?.absences??[];
  const surveyAgg=snapshot?.surveys.length ? snapshot.surveys : null;
  const feedbackAgg=snapshot?.feedback.length ? snapshot.feedback : null;
  const minGroupSize=minimum;
  const totalEmployees = absenceStats.reduce((s, t) => s + t.employee_count, 0);
  const totalDays = absenceStats.reduce((s, t) => s + t.absence_days, 0);
  const totalShort = absenceStats.reduce((s, t) => s + t.short_term_count, 0);
  const totalLong = absenceStats.reduce((s, t) => s + t.long_term_count, 0);
  const totalOpen = absenceStats.reduce((sum, row) => sum + (row.open_count ?? 0), 0);
  const totalEpisodes = absenceStats.reduce((s, t) => s + t.total_absence_count, 0);
  const quote = totalEmployees > 0 ? formatRate.format(totalDays / (totalEmployees * 90)) : '–';
  const absenceDistribution = [
    { label: 'Kurzabsenzen', duration: '1–3 Tage', value: totalShort, bar: 'bg-teal-700' },
    { label: 'Mittlere Absenzen', duration: '4–10 Tage', value: Math.max(0, totalEpisodes - totalShort - totalLong - totalOpen), bar: 'bg-sky-600' },
    ...(totalOpen ? [{ label: 'Laufende Absenzen', duration: 'Enddatum offen', value: totalOpen, bar: 'bg-rose-600' }] : []),
    { label: 'Langzeitabsenzen', duration: 'ab 11 Tagen', value: totalLong, bar: 'bg-indigo-600' },
  ];
  const current=today();
  const openBySource=new Map((records??[]).filter(r=>r.key && !r.finished).map(r=>[r.key,r.id]));
  const patterns=[...(snapshot?.recommendations??[])].sort((a,b)=>a.priority-b.priority);
  const active=patterns.filter(p=>!dismissed.includes(signalSlotFor(p)));
  const archived=patterns.filter(p=>dismissed.includes(signalSlotFor(p)));
  const recommendations=active.filter(p=>!openBySource.has(signalSlotFor(p)));
  const due=records?.filter(r=>caseDue(r,current));
  const jump=(id:string)=>{
    const target=document.getElementById(id);
    target?.focus({preventScroll:true});
    target?.scrollIntoView({block:'start'});
  };
  const tiles=[
    {label:'Handlungsbedarf',value:snapshot && records ? recommendations.length : undefined,detail:'Offene Empfehlungen',icon:Flag,open:()=>jump('handlungsbedarf')},
    {label:'Laufende Massnahmen',value:records?.filter(r=>caseStatus(r,current)==='laufend').length,detail:'Aktive Massnahmen im Zeitplan',icon:PlayCircle,open:()=>jump('dashboard-zeitplan')},
    {label:'Offene Schritte / Prüfungen',value:due?.length,detail:'Themen mit einem fälligen Schritt',icon:ClipboardCheck,open:()=>due?.length===1 ? onSelectCase(due[0].id) : onOpenCases()},
  ];
  const signalCard=(p:SignalItem, archived=false)=>{
    const slot=signalSlotFor(p);
    return <SignalCheckCard key={slot} signal={p} caseId={openBySource.get(slot)} dismissed={archived}
      onOpenCase={onSelectCase} onTreat={writable?onTreatSignal:undefined}
      onToggleDismiss={writable ? async (key,next)=>{
        await surveys.setSignalDismissed?.(key,next);
        setDismissed(old=>next?[...new Set([...old,key])]:old.filter(item=>item!==key));
      } : undefined}/>;
  };
  return <div className="dashboard-layout space-y-6">
    <header><h1 className="text-2xl font-semibold">BGM-Dashboard</h1>
      <p className="mt-1 text-sm text-slate-600">Absenzen der letzten 90 Tage · Auswertung ab Mindestgruppengrösse {minimum}</p></header>
    <div className="grid gap-3 md:grid-cols-3" aria-label="Einstieg ins Dashboard">
      {tiles.map(({label,value,detail,icon:Icon,open})=><button key={label} type="button" onClick={open}
        className="flex items-start gap-3 rounded-xl border bg-white p-4 text-left hover:border-teal-600">
        <span className="rounded-lg bg-teal-50 p-2 text-teal-800"><Icon size={19} aria-hidden="true"/></span>
        <span className="flex-1"><strong className="block text-sm">{label}</strong><span className="block text-2xl font-semibold tabular-nums">{value??'–'}</span>
          <span className="text-xs text-slate-600">{detail}</span></span><ChevronRight size={16} aria-hidden="true"/>
      </button>)}
    </div>
    {workError && <p role="alert" className="text-sm text-red-800">{workError}</p>}
    {records ? <CaseTimeline records={records} writable={writable} onSelectCase={onSelectCase} onNewCase={onNewCase}/> :
      !workError && <p className="text-sm text-slate-600">Zeitplan wird geladen …</p>}
    <section id="handlungsbedarf" tabIndex={-1} className="scroll-mt-24 space-y-3">
      <h2 className="text-lg font-semibold">Handlungsempfehlungen</h2>
      {statsError && <p role="alert" className="text-sm text-red-800">{statsError}</p>}
      {!snapshot && !statsError && <p className="text-sm">Kennzahlen werden geladen …</p>}
      {snapshot && !active.length && <p className="rounded-xl border bg-white p-4 text-sm">Aktuell liegen keine offenen Empfehlungen vor.</p>}
      {active.slice(0,showAll?active.length:3).map(p=>signalCard(p))}
      <div className="flex flex-wrap gap-3 text-sm text-teal-800">
        {active.length>3 && <button type="button" aria-expanded={showAll} className="underline" onClick={()=>setShowAll(!showAll)}>{showAll?'Weniger anzeigen':'Alle Empfehlungen anzeigen'}</button>}
        {archived.length>0 && <button type="button" aria-expanded={showDismissed} className="underline" onClick={()=>setShowDismissed(!showDismissed)}>{showDismissed?'Geprüfte Hinweise ausblenden':'Geprüfte Hinweise anzeigen'}</button>}
      </div>
      {showDismissed && archived.map(p=>signalCard(p,true))}
    </section>
    {snapshot && <>
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <div className="bg-white rounded-xl border border-slate-200 p-5">
          <div className="flex items-center gap-2 text-slate-500 text-xs mb-2">
            <Users className="w-3.5 h-3.5" /> Mitarbeitende in der Auswertung
          </div>
          <p className="text-2xl font-semibold text-slate-900">{totalEmployees}</p>
        </div>
        <div className="bg-white rounded-xl border border-slate-200 p-5">
          <div className="flex items-center gap-2 text-slate-500 text-xs mb-2">
            <CalendarDays className="w-3.5 h-3.5" /> Anteil Absenztage
          </div>
          <p className="text-2xl font-semibold text-slate-900">{quote}</p>
          <p className="text-xs text-slate-400 mt-1">Basis 90 Kalendertage pro Person</p>
        </div>
        <div className="bg-white rounded-xl border border-slate-200 p-5">
          <div className="flex items-center gap-2 text-slate-500 text-xs mb-2">
            <Clock className="w-3.5 h-3.5" /> Kurzabsenzen
          </div>
          <p className="text-2xl font-semibold text-slate-900">{totalShort}</p>
          <p className="text-xs text-slate-400 mt-1">≤ 3 Tage</p>
        </div>
        <div className="bg-white rounded-xl border border-slate-200 p-5">
          <div className="flex items-center gap-2 text-slate-500 text-xs mb-2">
            <Clock className="w-3.5 h-3.5" /> Langzeitfälle
          </div>
          <p className="text-2xl font-semibold text-slate-900">{totalLong}</p>
          <p className="text-xs text-slate-400 mt-1">&gt; 10 Tage</p>
        </div>
      </div>

      <div className="grid gap-4 lg:grid-cols-2">
        <AbsenceBars groups={absenceDistribution} />

        <section className="bg-white rounded-xl border border-slate-200 p-6">
          <h2 className="text-lg font-semibold text-slate-900 mb-4">Absenzen pro Team</h2>
          {!absenceStats.length ? (
            <p className="text-sm text-slate-600">Keine Teamdaten zur Auswertung verfügbar.</p>
          ) : (
            <table className="w-full text-sm">
              <thead>
                <tr className="text-left text-slate-500 border-b border-slate-200">
                  <th className="pb-2 font-medium">Team</th>
                  <th className="pb-2 font-medium text-right">Tage</th>
                  <th className="pb-2 font-medium text-right">Kurz</th>
                  <th className="pb-2 font-medium text-right">Lang</th>
                  {totalOpen > 0 && <th className="pb-2 font-medium text-right">Laufend</th>}
                </tr>
              </thead>
              <tbody>
                {[...absenceStats]
                  .sort((a, b) => b.absence_days - a.absence_days)
                  .map((t) => (
                    <tr key={t.team} className="border-b border-slate-100 last:border-0">
                      <td className="py-2.5 text-slate-900">{t.team}</td>
                      <td className="py-2.5 text-right text-slate-700">{t.absence_days}</td>
                      <td className="py-2.5 text-right text-slate-700">{t.short_term_count}</td>
                      <td className="py-2.5 text-right text-slate-700">{t.long_term_count}</td>
                      {totalOpen > 0 && <td className="py-2.5 text-right text-slate-700">{t.open_count ?? 0}</td>}
                    </tr>
                  ))}
              </tbody>
            </table>
          )}
        </section>

        <section className="bg-white rounded-xl border border-slate-200 p-6">
          <h2 className="text-lg font-semibold text-slate-900 mb-2">Belastungs-Fragebogen (pseudonym)</h2>
          {surveyAgg ? (
            <div className="space-y-3 mt-4">
              {surveyAgg.map((s) => (
                <div key={s.category} className="flex items-center gap-3">
                  <span className="text-sm w-24 shrink-0 break-words text-slate-700 sm:w-28">{CATEGORY_LABELS[s.category]}</span>
                  <div className="flex-1 h-2 bg-slate-100 rounded-full overflow-hidden">
                    <div className="h-full bg-teal-600 rounded-full" style={{ width: `${(s.avg_stress / 5) * 100}%` }} />
                  </div>
                  <span className="text-sm font-medium text-slate-900 w-16 text-right">{s.avg_stress.toFixed(1)}/5</span>
                  <span className="text-xs text-slate-400 w-14 text-right">{s.response_count} Antw.</span>
                </div>
              ))}
            </div>
          ) : (
            <div className="flex items-center gap-2 text-sm text-slate-500 mt-4">
              <Lock className="w-4 h-4" />
              Noch nicht genügend Antworten (Mindestgruppengrösse {minGroupSize}).
            </div>
          )}
        </section>

        <section className="bg-white rounded-xl border border-slate-200 p-6">
          <div className="flex items-center justify-between mb-4">
            <h2 className="text-lg font-semibold text-slate-900">Anonymer Feedback-Kanal</h2>
            {onOpenFeedback && <button onClick={onOpenFeedback} className="text-sm text-teal-700 hover:underline">
              Zur Auswertung
            </button>}
          </div>
          {feedbackAgg ? (
            <div className="space-y-3">
              {feedbackAgg.map((f) => (
                <div key={f.category} className="flex items-center justify-between">
                  <span className="text-sm text-slate-700">{CATEGORY_LABELS[f.category]}</span>
                  <span className="text-sm font-medium text-slate-900">{f.entry_count}</span>
                </div>
              ))}
            </div>
          ) : (
            <div className="flex items-center gap-2 text-sm text-slate-500">
              <Lock className="w-4 h-4" />
              Noch nicht genügend Beiträge (Mindestgruppengrösse {minGroupSize}).
            </div>
          )}
        </section>
      </div>
    </>}
  </div>;
}
