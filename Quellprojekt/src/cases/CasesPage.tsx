import { withGuideSteps } from '@/planning/restaurantGuides';
import { useEffect, useState, type FormEvent } from 'react';
import { getErrorMessage } from '@/lib/supabase';
import { addDays, chf, dateLabel, statuses, today } from '@/planning/model';
import { checkDates, durationFor, recommendedEnd } from '@/planning/durations';
import { needsOnlyId, type Measure } from '@/planning/catalog';
import { MIN_GROUP_SIZE, SMALL_GROUP_LIMIT, SMALL_GROUP_NOTE, measurement, turnout } from '@/staff/surveyRules';
import type { Person, StaffStore } from '@/staff/model';
import { allTeams, caseDue, casePhase, caseStatus, decisionValid, guideComplete, ideaQuestion, launchDefaults, launchWarning, MIN_CLARIFY_RESPONSES, phases, surveyNames,
  type Kind, type CaseDecision, type CaseLaunch, type CasePlan, type CaseRecord, type CaseResult, type CaseSeed, type CaseStore } from './model';
import { CaseControls } from './CaseControls';
import { ImpactComparison } from './ImpactComparison';
import { MeasureSteps } from './MeasureSteps';

const panel = 'space-y-3 rounded-xl border bg-white p-4';
const button = 'rounded-lg border bg-white px-3 py-2 text-sm font-medium hover:bg-slate-50 disabled:opacity-50';
const primary = 'rounded-lg bg-teal-800 px-3 py-2 text-sm font-semibold text-white hover:bg-teal-900 disabled:opacity-50';
const input = 'mt-1 block w-full rounded-lg border px-3 py-2 text-sm';
const emptyDecision: CaseDecision = {need:'',resources:'',note:'',owner:'',outcome:''};

export function CasesPage({store, staff, seed, measures, role, initialCaseId, onBackToDashboard}: {
  store: CaseStore; staff: StaffStore; seed: CaseSeed | null; measures: Measure[]; role: string;
  initialCaseId?: string | null; onBackToDashboard?: () => void;
}) {
  const [records,setRecords] = useState<CaseRecord[]>();
  const [people,setPeople] = useState<Person[]>([]);
  const [owners,setOwners] = useState<Person[]>([]);
  const [minimum,setMinimum] = useState(MIN_GROUP_SIZE);
  const [id,setId] = useState<string | null>(initialCaseId??null);
  const [draft,setDraft] = useState<CaseLaunch>();
  const [error,setError] = useState('');
  const [dueOnly,setDueOnly]=useState(false);
  const [busy,setBusy] = useState(false);
  const writable = role === 'hr';
  useEffect(() => {
    let live = true;
    Promise.all([store.list(),writable ? staff.staff() : [],writable ? staff.reviewOwners() : [],store.minimum()])
      .then(([rows,team,responsible,min]) => {
        if (!live) return;
        setRecords(rows); setPeople(team); setOwners(responsible); setMinimum(min);
        if (seed) {
          const existing = rows.find(r => r.key === seed.key && !r.finished);
          if (existing) setId(existing.id);
          else setDraft(launchDefaults(seed,team,min));
        }
      }).catch(e => { if (live) setError(getErrorMessage(e)); });
    return () => {live = false;};
  },[store,staff,seed,writable]);
  const record = records?.find(r => r.id === id);
  async function run(action: () => Promise<void>) {
    if (busy) return;
    setBusy(true); setError('');
    try {
      await action();
      const rows = await store.list();
      setRecords(rows);

      return true;
    }
    catch(e) { setError(getErrorMessage(e)); return false; }
    finally { setBusy(false); }
  }
  function launch(withSurvey: boolean) {
    if (!draft) return;
    void run(async () => {
      setId(await store.launch(withSurvey ? draft : {...draft,people:[]}));
      setDraft(undefined);
    });
  }
  function newCase() {
    setDraft(launchDefaults({key:crypto.randomUUID(),category:'allgemein',title:'',problem:'',team:allTeams},people,MIN_CLARIFY_RESPONSES));
  }
  return <div className="space-y-4">
    {!record && <header className="flex flex-wrap items-center justify-between gap-2">
      <h1 className="text-2xl font-semibold">{role==='fuehrung'?'Massnahmen meines Teams':'Themen und Massnahmen'}</h1>
      <div className="flex flex-wrap gap-2">
        {onBackToDashboard && <button className={button} onClick={onBackToDashboard}>← Zurück zum Dashboard</button>}
        {writable && !draft && records && <button className={primary} onClick={newCase}>Thema erfassen</button>}
      </div>
    </header>}
    {error && <p className="rounded-lg bg-red-50 p-3 text-sm text-red-900" role="alert">{error}</p>}
    {draft && <form className={panel} onSubmit={e => {e.preventDefault(); launch(true);}}>
      {!seed?.title || !seed?.problem || seed.measureId ? <>
        <label className="block text-sm">Thema<input className={input} required maxLength={180} value={draft.title} onChange={e => setDraft({...draft,title:e.target.value})}/></label>
        <label className="block text-sm">Was soll sich im Arbeitsalltag verbessern?<textarea className={input} required maxLength={600} value={draft.problem} onChange={e => setDraft({...draft,problem:e.target.value})}/></label>
      </> : <><h2 className="text-lg font-semibold">{draft.title}</h2><p>{draft.problem}</p></>}
      <p className="text-sm text-slate-700">{draft.team} · {draft.people.length} Eingeladene · Antwortfrist {dateLabel(draft.closes_on)}</p>
      {launchWarning(draft,people,MIN_CLARIFY_RESPONSES) && <p className="rounded-lg bg-amber-50 p-2 text-sm text-amber-950">{launchWarning(draft,people,MIN_CLARIFY_RESPONSES)}</p>}
      <div className="flex flex-wrap gap-2">
        <button className={primary} disabled={busy || !draft.people.length}>Team fragen</button>
        {!seed && <button type="button" className={button} onClick={()=>setDraft(undefined)}>Abbrechen</button>}
        {(!seed?.problem || seed.measureId) && <button type="button" className={button} disabled={busy || !draft.title.trim() || !draft.problem.trim()} onClick={() => launch(false)}>Ohne Befragung beginnen</button>}
      </div>
      <details className="rounded-lg border p-3"><summary className="cursor-pointer text-sm font-medium">Anpassen</summary>
        <div className="mt-3 space-y-3">
          <label className="block text-sm">Bereich<select className={input} value={draft.team} onChange={e => {
            const next = launchDefaults({...draft,team:e.target.value},people,MIN_CLARIFY_RESPONSES);
            setDraft({...draft,team:next.team,people:next.people});
          }}>{[...new Set([allTeams,draft.team,...people.map(p => p.team)])].map(team => <option key={team}>{team}</option>)}</select></label>
          <label className="block text-sm">Antwortfrist<input type="date" className={input} min={today()} required value={draft.closes_on} onChange={e => setDraft({...draft,closes_on:e.target.value})}/></label>
          {draft.questions.map((q,i) => <label className="block text-sm" key={i}>Aussage {i+1}<input className={input} required minLength={5} maxLength={250} value={q} onChange={e => setDraft({...draft,questions:draft.questions.map((v,j) => i === j ? e.target.value : v)})}/></label>)}
          <p className="text-sm">{ideaQuestion}</p>
          <fieldset><legend className="text-sm font-medium">Personen auswählen</legend><div className="mt-2 grid max-h-52 gap-2 overflow-auto sm:grid-cols-2">
            {people.map(p => <label key={p.id} className="flex gap-2 text-sm"><input type="checkbox" checked={draft.people.includes(p.id)} onChange={e => setDraft({...draft,people:e.target.checked ? [...draft.people,p.id] : draft.people.filter(v => v !== p.id)})}/>{p.full_name} · {p.team}</label>)}
          </div></fieldset>
        </div>
      </details>
    </form>}
    {record && <CaseDetail key={record.id} record={record} minimum={minimum} writable={writable} canCheck={writable || role==='fuehrung'}
      owners={owners} measures={measures} preset={record.measureId??seed?.measureId} canSurvey={people.some(p=>p.team===record.team || record.team===allTeams)}
      busy={busy} onReturn={()=>setId(null)} onBackToDashboard={onBackToDashboard}
      simulate={writable && store.simulateSurvey ? (kind,mode)=>run(()=>store.simulateSurvey!(record.id,kind,mode)) : undefined}
      save={(action,value)=>run(async ()=>{
        await store.update(record.id,record.version,action,value);
        if (action==='delete') setId(null);
      })}/>}
    {id && records && !record && <p className="text-sm" role="status">Dieses Thema ist nicht verfügbar.</p>}
    {!record && !draft && <section className={panel}>
      {!records ? <p>{error?'Themen nicht verfügbar.':'Themen werden geladen …'}</p> : records.length ? <>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={dueOnly} onChange={e=>setDueOnly(e.target.checked)}/> Nur fällige Themen</label>
        {dueOnly && !records.some(r=>caseDue(r)) && <p className="text-sm">Zurzeit sind keine Schritte fällig.</p>}
        <ul className="divide-y">{records.filter(r=>!dueOnly||caseDue(r)).map(r=>{
          const status=caseStatus(r);
          return <li key={r.id}><button className="flex w-full flex-wrap justify-between gap-2 py-3 text-left text-sm" onClick={()=>{setId(r.id);window.scrollTo(0,0);}}>
            <span><strong>{r.plan?.title??r.title}</strong> · {r.team}</span><span>{status==='abklaerung'?phases[casePhase(r)]:statuses[status]}</span>
          </button></li>;
        })}</ul>
      </> : <p className="text-sm text-slate-600">Hier sind noch keine Themen erfasst.</p>}
    </section>}
  </div>;
}

function Results({survey,minimum}: {survey: CaseResult;minimum: number}) {
  const required=survey.kind==='clarify'?MIN_CLARIFY_RESPONSES:minimum;
  return <div className="space-y-2">
    <h3 className="font-semibold">{surveyNames[survey.kind]}</h3>
    {!survey.closed ? <p className="text-sm">Bis {dateLabel(survey.closes_on)}{survey.count !== null && ' · '+turnout(survey.count,required)}</p> :
      survey.hits && survey.count !== null ? <>
        <ul className="space-y-1 text-sm">{(survey.options ?? survey.questions).map((q,i) => <li key={i}>
          {q} · <strong>{survey.kind === 'vote' || survey.count! < SMALL_GROUP_LIMIT
            ? `${survey.hits![i]} von ${survey.count}${survey.kind === 'vote' ? ' Stimmen' : ' stimmen zu'}`
            : `${Math.round(100 * survey.hits![i] / survey.count!)} % Zustimmung`}</strong>
        </li>)}</ul>
        {survey.count < SMALL_GROUP_LIMIT && <p className="text-xs text-slate-600">{SMALL_GROUP_NOTE}</p>}
      </> : <p className="text-sm">{required===1?'Für die Auswertung genügt eine Antwort.':`Für die Auswertung sind mindestens ${required} Antworten nötig.`}</p>}
  </div>;
}

function CaseDetail({record:r,minimum,writable,canCheck,owners,measures,preset,canSurvey,busy,save,onReturn,onBackToDashboard,simulate}: {
  record: CaseRecord; minimum:number; writable:boolean; canCheck:boolean; owners:Person[]; measures:Measure[]; preset?:string; canSurvey:boolean; busy:boolean;
  save:(action:string,value?:unknown)=>Promise<boolean|undefined>; onReturn:()=>void; onBackToDashboard?:()=>void; simulate?:(kind:Kind,mode:'problem'|'ok')=>Promise<boolean|undefined>;
}) {
  const stage = casePhase(r);
  const base = r.surveys.clarify;
  const vote = r.surveys.vote;
  const impact = r.surveys.impact;
  const [decision,setDecision] = useState(r.decision ?? emptyDecision);
  const [editing,setEditing] = useState(false);
  const [reviewIdeas,setReviewIdeas] = useState(false);
  const [groups,setGroups] = useState(r.groups ?? {});
  const [options,setOptions] = useState<string[]>([]);
  const extraSteps = r.ideaSteps ?? [];
  const [message,setMessage] = useState(r.plan?.message ?? '');
  const [plan,setPlan] = useState<CasePlan>(() => {
    const m = measures.find(item=>item.id===preset);
    return {measure:m?.id ?? '',title:m?.title ?? '',steps:[...(m?.design.guide ? [] : m?.design.steps ?? []),...extraSteps],guide:m?.design.guide,
      budget:m ? m.design.external+m.design.hours*60+m.design.recurring : 0,start:today(),
      end:m ? recommendedEnd(today(),durationFor(m).days) : addDays(today(),41),message:''};
  });
  const ideas = base?.ideas ?? [];
  const matched = measures.filter(m => m.id !== needsOnlyId);
  const words = new Set([...Object.values(groups),...ideas].join(' ').toLowerCase().match(/[\p{L}]{4,}/gu) ?? []);
  const relevance = (m: Measure) => Number(m.category === r.category)*10 +
    (m.title+' '+m.design.steps.join(' ')).toLowerCase().split(/\W+/).filter(word => words.has(word)).length;
  const suggestions = [...matched].sort((a,b) => relevance(b)-relevance(a)).slice(0,3);
  const actionable=writable && !r.finished && !r.frozen;
  const ready = !r.finished && !r.frozen && (!base || base.closed) && (!vote || vote.closed);
  const canDecide = writable && ready && !r.plan && (!r.decision || editing);
  const checkpoints = r.plan && !r.plan.guide ? checkDates(r.plan.start,r.plan.end) : [];
  const availableGuide=r.plan && !r.plan.guide ? measures.find(m=>m.id===r.plan?.measure)?.design.guide : undefined;
  const allGoalsChecked=!r.plan || guideComplete(r.plan,r.checked);
  const baseline = base?.hits && base.count !== null && base.count > 0 ? base : undefined;
  function selectPlan(id:string) {
    const m = matched.find(item => item.id === id);
    if(!m) return;
    setPlan({...plan,measure:id,title:m.title,steps:[...(m.design.guide?[]:m.design.steps),...extraSteps],guide:m.design.guide,
      budget:m.design.external+m.design.hours*60+m.design.recurring,end:recommendedEnd(plan.start,durationFor(m).days)});
  }
  return <article className="space-y-4">
    <header className={panel}>
      <div className="no-print flex flex-wrap gap-2"><button className={button} onClick={onReturn}>Alle Themen</button>
        {onBackToDashboard && <button className={button} onClick={onBackToDashboard}>← Zurück zum Dashboard</button>}</div>
      <h2 className="text-xl font-semibold">{r.title} · {r.team}</h2>
      {caseStatus(r)!=='abklaerung' && <p className="text-sm font-medium">{statuses[caseStatus(r) as keyof typeof statuses]}</p>}
      {r.stop_reason && <p className="text-sm">Begründung: {r.stop_reason}</p>}
      {writable && <CaseControls record={r} busy={busy} save={save}/>}
      {r.problem && <p className="text-sm">{r.problem}</p>}
      <progress className="h-2 w-full accent-teal-700" value={r.finished && !r.stopped ? phases.length : stage+1} max={phases.length} aria-label="Fortschritt des Themas"/>
      <ol className="grid gap-1 text-xs sm:grid-cols-5">{phases.map((name,i) => <li key={name} aria-current={stage===i?'step':undefined}
        className={stage===i?'font-semibold text-teal-900':'text-slate-600'}>{name}</li>)}</ol>
    </header>
    {base && <section className={panel}>
      <Results survey={base} minimum={minimum}/>
      {actionable && !base.closed && simulate && <Simulation kind={base.kind} busy={busy} run={simulate}/>}
      {actionable && !base.closed && <button className={button} disabled={busy} onClick={() => void save('close','clarify')}>Befragung beenden</button>}
      {writable && base.closed && <><h3 className="font-semibold">Ideen sammeln</h3>
        {ideas.length ? <>
          <details open={reviewIdeas} onToggle={e => setReviewIdeas(e.currentTarget.open)}><summary className="cursor-pointer text-sm">Teamideen ansehen und gruppieren</summary>
            <div className="mt-2 space-y-2">{ideas.map(idea => <div className="rounded-lg border p-2" key={idea}>
              <p className="whitespace-pre-wrap text-sm">{idea}</p>
              {!r.plan && !r.finished && <div className="flex flex-wrap items-end gap-2">
                <label className="text-sm">Gruppe<input className={input} maxLength={100} value={Object.prototype.hasOwnProperty.call(groups,idea) ? groups[idea] : ''} onChange={e => setGroups({...groups,[idea]:e.target.value})}/></label>
                <button className={button} disabled={busy || extraSteps.includes(idea)} onClick={async () => {
                  if (await save('ideaStep',idea)) setPlan(current=>({...current,steps:[...current.steps,idea]}));
                }}>{extraSteps.includes(idea) ? 'Als Schritt übernommen' : 'Als Umsetzungsschritt übernehmen'}</button>
              </div>}
            </div>)}</div>
            {!r.plan && !r.finished && <button className={button+' mt-2'} disabled={busy} onClick={() => void save('groups',groups)}>Gruppierung speichern</button>}
          </details>
        </> : <p className="text-sm">Es liegen keine freigegebenen Teamideen vor.</p>}
        {!r.plan && !r.finished && <div className="space-y-2">
          <h3 className="font-semibold">Passende Vorschläge aus der Bibliothek</h3>
          {suggestions.map(m => <label key={m.id} className="flex gap-2 text-sm">
            {!r.decision && !vote && <input type="checkbox" checked={options.includes(m.title)} onChange={e => setOptions(e.target.checked ? [...options,m.title] : options.filter(s => s!==m.title))}/>}
            {m.title}</label>)}
          {!r.decision && !vote && <button className={button} disabled={busy || options.length<2} onClick={() => void save('vote',{options,closes_on:addDays(today(),7)})}>Team über die gewählten Vorschläge abstimmen lassen</button>}
        </div>}
      </>}
    </section>}
    {vote && <section className={panel}><Results survey={vote} minimum={minimum}/>
      {actionable && !vote.closed && simulate && <Simulation kind={vote.kind} busy={busy} run={simulate}/>}
      {actionable && !vote.closed && <button className={button} disabled={busy} onClick={() => void save('close','vote')}>Abstimmung beenden</button>}
    </section>}
    {canDecide && <form className={panel} onSubmit={async e => {
      e.preventDefault(); if (!decisionValid(decision)) return;
      if (await save('decision',decision)) setEditing(false);
    }}>
      <h3 className="font-semibold">Entscheid</h3>
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="text-sm">Handlungsbedarf<select className={input} required value={decision.need} onChange={e => setDecision({...decision,need:e.target.value})}><option value="">Bitte wählen</option><option value="belegt">Belegt</option><option value="offen">Offen</option><option value="kein">Kein Bedarf</option></select></label>
        <label className="text-sm">Ressourcen<select className={input} required value={decision.resources} onChange={e => setDecision({...decision,resources:e.target.value})}><option value="">Bitte wählen</option><option value="gesichert">Gesichert</option><option value="offen">Offen</option><option value="fehlt">Fehlen</option></select></label>
        <label className="text-sm">Verantwortliche Person<select className={input} required value={decision.owner} onChange={e=>setDecision({...decision,owner:e.target.value})}><option value="">Bitte wählen</option>{[...new Set([...owners.filter(p=>p.team===r.team).map(p=>p.full_name),...owners.map(p=>p.full_name),decision.owner])].filter(Boolean).map(name=><option key={name}>{name}</option>)}</select></label>
        <label className="text-sm">Weiteres Vorgehen<select className={input} required value={decision.outcome} onChange={e => setDecision({...decision,outcome:e.target.value})}><option value="">Bitte wählen</option><option value="umsetzen" disabled={decision.need!=='belegt'||decision.resources!=='gesichert'}>Umsetzen</option><option value="zurueckstellen">Zurückstellen</option><option value="abschliessen">Thema abschliessen</option></select></label>
      </div>
      <label className="block text-sm">Notiz zu den Ressourcen<textarea className={input} maxLength={600} required={decision.resources==='offen'||decision.resources==='fehlt'} value={decision.note} onChange={e => setDecision({...decision,note:e.target.value})}/></label>
      <p className="text-sm text-slate-600">Erhebungsweg · {base ? 'Teambefragung im Mitarbeitendenportal' : 'Betriebliche Abklärung ohne Teambefragung'}</p>
      <button className={primary} disabled={busy}>Entscheid speichern</button>
    </form>}
    {writable && r.decision && !canDecide && <section className={panel}>
      <h3 className="font-semibold">Gespeicherter Entscheid</h3>
      <p className="text-sm">{({umsetzen:'Umsetzen',zurueckstellen:'Zurückstellen',abschliessen:'Thema abschliessen'})[r.decision.outcome]} · {r.decision.owner}</p>
      {r.decision.note && <p className="text-sm">{r.decision.note}</p>}
      {!r.plan && !r.finished && <button className={button} onClick={() => setEditing(true)}>Entscheid ändern</button>}
    </section>}
    {writable && r.decision?.outcome==='umsetzen' && !r.plan && !editing && <form className={panel} onSubmit={(e:FormEvent) => {
      e.preventDefault();
      const draft={...plan,steps:plan.steps.map(s=>s.trim()).filter(Boolean)};
      void save('plan',draft.guide?withGuideSteps(draft,draft.guide):draft);
    }}>
      <h3 className="font-semibold">Massnahme planen</h3>
      <label className="text-sm">Massnahme aus der Bibliothek<select className={input} value={plan.measure} onChange={e => e.target.value ? selectPlan(e.target.value) : setPlan({...plan,measure:'',title:'',steps:extraSteps,guide:undefined})}>
        <option value="">Eigene Massnahme</option>{matched.map(m => <option key={m.id} value={m.id}>{m.title}</option>)}
      </select></label>
      <label className="block text-sm">Titel<input className={input} required maxLength={180} value={plan.title} onChange={e => setPlan({...plan,title:e.target.value})}/></label>
      {plan.guide && <div className="space-y-2">
        <h4 className="font-semibold">Meilensteine und Pflichtziele</h4>
        <MeasureSteps steps={[]} guide={plan.guide} preview/>
      </div>}
      <label className="block text-sm">{plan.guide?'Zusätzliche Schritte, einer pro Zeile':'Umsetzungsschritte, einer pro Zeile'}<textarea className={input} required={!plan.guide} maxLength={4400} rows={4} value={plan.steps.join('\n')} onChange={e => setPlan({...plan,steps:e.target.value.split('\n')})}/></label>
      <div className="grid gap-3 sm:grid-cols-3">
        <label className="text-sm">Start<input className={input} type="date" required min={today()} value={plan.start} onChange={e => setPlan({...plan,start:e.target.value})}/></label>
        <label className="text-sm">Abschluss<input className={input} type="date" required min={plan.start} value={plan.end} onChange={e => setPlan({...plan,end:e.target.value})}/></label>
        <label className="text-sm">Budget (CHF)<input className={input} type="number" min="0" step=".01" value={plan.budget} onChange={e => setPlan({...plan,budget:Number(e.target.value)})}/></label>
      </div>
      {baseline && <p className="text-sm">Ausgangswert für die Wirkungsmessung übernommen · {baseline.questions[0]}</p>}
      <button className={primary} disabled={busy || (!plan.guide && !plan.steps.some(s=>s.trim()))}>Massnahme speichern</button>
    </form>}
    {r.plan && <section className={panel}>
      <h3 className="font-semibold">{r.plan.title}</h3>
      <p className="text-sm">{dateLabel(r.plan.start)} bis {dateLabel(r.plan.end)}{writable && ' · '+chf(r.plan.budget)}{ideas.some(i => r.plan?.steps.includes(i)) && ' · Mitgestaltet'}</p>
      <MeasureSteps steps={r.plan.steps} guide={r.plan.guide} start={r.plan.start} end={r.plan.end} checked={r.checked} onCheck={busy || !canCheck || r.finished || r.frozen ? undefined : i => void save('check',i)}/>
      {actionable && availableGuide && <details className="space-y-2 rounded-lg border p-3">
        <summary className="cursor-pointer font-medium">Gastronomie-Meilensteine für diese Massnahme</summary>
        <MeasureSteps steps={[]} guide={availableGuide} preview/>
        <button type="button" className={button} disabled={busy} onClick={()=>void save('adoptGuide')}>Meilensteine übernehmen</button>
      </details>}
      {checkpoints.length>0 && <div><h4 className="text-sm font-semibold">Zwischenprüfungen</h4>
        {checkpoints.map(day => <p className="mt-2 flex flex-wrap items-center gap-2 text-sm" key={day}>
          {dateLabel(day)} · {r.checkpoints?.includes(day) ? 'Geprüft' : 'Offen'}
          {actionable && day<=today() && !r.checkpoints?.includes(day) && <button className={button} disabled={busy} onClick={() => void save('checkpoint',day)}>Prüfung festhalten</button>}
        </p>)}</div>}
      {actionable && <form className="space-y-2" onSubmit={e => {e.preventDefault();void save('message',message);}}>
        <label className="block text-sm">Rückmeldung ans Team<textarea className={input} maxLength={1000} placeholder="Ihr habt gesagt … Wir machen …" value={message} onChange={e => setMessage(e.target.value)}/></label>
        <button className={button} disabled={busy}>Rückmeldung speichern</button>
      </form>}
      {actionable && (base || canSurvey) && !impact && !r.finished && <button className={primary} disabled={busy || today()<r.plan.end}
        onClick={() => void save('impact',{closes_on:addDays(today(),7)})}>Wirkungsmessung zum Abschluss starten</button>}
    </section>}
    {impact && <section className={panel}>
      <Results survey={impact} minimum={minimum}/>
      {actionable && !impact.closed && simulate && <Simulation kind={impact.kind} busy={busy} run={simulate}/>}
      {baseline && !impact.comparable && <p className="text-sm">Die Gruppen unterscheiden sich. Die Ergebnisse werden einzeln angezeigt.</p>}
      <ImpactComparison before={base} after={impact}/>
      {actionable && !impact.closed && <button className={button} disabled={busy} onClick={() => void save('close','impact')}>Wirkungsmessung beenden</button>}
    </section>}
    {actionable && r.plan && today()>=r.plan.end && ((!base && !canSurvey) || impact?.closed) && <div className="space-y-2">
      {!allGoalsChecked && <p className="text-sm text-slate-700">Für den Abschluss müssen alle Zwischenziele abgehakt sein.</p>}
      <button className={primary} disabled={busy || !allGoalsChecked} onClick={() => void save('finish')}>Massnahme abschliessen</button>
    </div>}
    {!!r.legacyReviews?.length && <section className={panel}><h3 className="font-semibold">Bisherige Prüfungen</h3>
      {r.legacyReviews.map(review=><div className="border-t pt-2 text-sm" key={review.id}>
        <strong>{dateLabel(review.due_on)} · {review.decision || 'Prüfung'}</strong>
        {review.progress && <p>{review.progress}</p>}{review.next_step && <p>Nächster Schritt: {review.next_step}</p>}
        {review.outcome!==null && <p>{measurement(review.outcome,review.source.startsWith('Kurzbefragung')?'%':undefined,review.sample)}</p>}
      </div>)}</section>}
  </article>;
}

function Simulation({kind,busy,run}:{kind:Kind;busy:boolean;run:(kind:Kind,mode:'problem'|'ok')=>Promise<boolean|undefined>}) {
  return <div className="no-print flex flex-wrap items-center gap-2 text-sm">
    <span className="text-slate-600">Demo-Schnelltest</span>
    <button className={button} disabled={busy} onClick={()=>void run(kind,'problem')}>5 Demo-Antworten · Handlungsbedarf</button>
    <button className={button} disabled={busy} onClick={()=>void run(kind,'ok')}>5 Demo-Antworten · positiv</button>
  </div>;
}
