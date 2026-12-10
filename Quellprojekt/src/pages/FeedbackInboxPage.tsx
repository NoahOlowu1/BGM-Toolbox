import { useEffect, useState } from 'react';
import { CATEGORY_LABELS, getErrorMessage, supabase, type Category } from '@/lib/supabase';
import { complaintStatuses, complaintTopics, type Complaint, type ComplaintStatus, type StaffStore } from '@/staff/model';

type FeedbackRow = {category: Category; entry_count: number};
type FeedbackMessage = {id: string; category: Category; message: string; created_at: string};
type InboxEntry =
  | (FeedbackMessage & {kind:'feedback'})
  | (Complaint & {kind:'complaint'});

export function FeedbackInboxPage({example,staff}: {example?: FeedbackRow[];staff:StaffStore}) {
  const [rows, setRows] = useState<FeedbackRow[] | null>(null);
  const [messages, setMessages] = useState<FeedbackMessage[] | null>(null);
  const [complaints, setComplaints] = useState<Complaint[] | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState('');

  useEffect(() => {
    let live=true;
    async function loadComplaints() {
      try {
        const complaintRows=await staff.complaints();
        if(live)setComplaints(complaintRows);
      } catch(e) {
        if(live){setComplaints([]);setError(getErrorMessage(e));}
      }
    }
    async function loadFeedback() {
      if(example) {
        if(live){setRows(example);setMessages([]);}
        return;
      }
      try {
        const [aggregate,detailed]=await Promise.all([
          supabase.rpc('feedback_aggregate'),
          supabase.rpc('feedback_detailed'),
        ]);
        if(!live)return;
        const failure=aggregate.error??detailed.error;
        if(failure){setRows([]);setMessages([]);setError(getErrorMessage(failure));return;}
        setRows(aggregate.data??[]);
        setMessages(detailed.data??[]);
      } catch(e) {
        if(live){setRows([]);setMessages([]);setError(getErrorMessage(e));}
      }
    }
    void Promise.all([loadComplaints(),loadFeedback()]);
    return ()=>{live=false;};
  },[example,staff]);

  async function changeStatus(id:string,status:ComplaintStatus) {
    setBusy(id);setError('');
    try {
      await staff.setComplaintStatus(id,status);
      setComplaints(await staff.complaints());
    } catch(e) {setError(getErrorMessage(e));}
    finally {setBusy('');}
  }

  const shown=example??rows;
  const entries:InboxEntry[]=[
    ...(messages??[]).map(item=>({...item,kind:'feedback' as const})),
    ...(complaints??[]).map(item=>({...item,kind:'complaint' as const})),
  ].sort((a,b)=>b.created_at.localeCompare(a.created_at));

  return <section className="space-y-4">
    <h1 className="text-2xl font-semibold">Rückmeldungen &amp; Beschwerden</h1>
    {!example && <p className="text-sm text-amber-900">Anonymes Feedback enthält kein Benutzerkonto. Beschwerden sind namensgebunden. Inhalt und Zeitpunkt können bei beiden Rückschlüsse auf Personen ermöglichen.</p>}
    {error && <p role="alert" className="text-sm text-red-800">{error}</p>}
    {shown===null ? <p>Laden …</p> : shown.length===0
      ? <p className="text-sm text-slate-600">Noch keine anonymen Rückmeldungen vorhanden.</p>
      : <section className="space-y-2">
        <h2 className="text-lg font-semibold">Anonyme Rückmeldungen nach Thema</h2>
        <ul className="divide-y rounded-xl border bg-white">{shown.map(row=><li className="flex justify-between p-3" key={row.category}>
          <span>{CATEGORY_LABELS[row.category]}</span><strong>{row.entry_count}</strong>
        </li>)}</ul>
      </section>}
    <section className="space-y-3">
      <h2 className="text-lg font-semibold">Eingänge</h2>
      {messages===null||complaints===null ? <p className="text-sm text-slate-600">Eingänge werden geladen …</p>
        : entries.length===0 ? <p className="text-sm text-slate-600">Noch keine Rückmeldungen oder Beschwerden vorhanden.</p>
        : <ul className="space-y-3">{entries.map(item=><li key={item.kind+':'+item.id} className="rounded-xl border bg-white p-4">
          <div className="mb-2 flex flex-wrap items-center justify-between gap-3 text-xs text-slate-500">
            <div className="flex flex-wrap items-center gap-2">
              <span className="rounded-full border px-2 py-1 font-medium">{item.kind==='feedback'?'Anonymes Feedback':'Beschwerde'}</span>
              <span>{item.kind==='feedback'?CATEGORY_LABELS[item.category]:complaintTopics[item.category]}</span>
              {item.kind==='complaint'&&<span>{item.full_name}{item.team?' · '+item.team:''}{item.personnel_no?' · Nr. '+item.personnel_no:''}</span>}
            </div>
            <time dateTime={item.created_at}>{new Date(item.created_at).toLocaleString('de-CH')}</time>
          </div>
          {item.kind==='complaint'&&<p className="mb-1 font-semibold">{item.subject}</p>}
          <p className="whitespace-pre-wrap text-sm text-slate-800">{item.message}</p>
          {item.kind==='complaint'&&<label className="mt-3 flex items-center gap-2 text-sm">
            Bearbeitungsstand
            <select className="rounded-md border px-2 py-1" disabled={busy===item.id} value={item.status}
              onChange={event=>void changeStatus(item.id,event.target.value as ComplaintStatus)}>
              {Object.entries(complaintStatuses).map(([id,label])=><option key={id} value={id}>{label}</option>)}
            </select>
          </label>}
        </li>)}</ul>}
    </section>
  </section>;
}
