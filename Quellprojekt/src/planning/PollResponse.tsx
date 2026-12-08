import { useEffect, useState, type FormEvent } from 'react';
import { supabase } from '@/lib/supabase';

const labels = ['Stimme überhaupt nicht zu','Stimme eher nicht zu','Teils, teils','Stimme eher zu','Stimme voll zu'];
export function PollResponse() {
  const [token] = useState(() => window.location.hash.slice(1));
  const [question,setQuestion] = useState('');
  const [notice,setNotice] = useState('Befragung wird geladen …');
  const [answer,setAnswer] = useState<number|null>(null);
  const [busy,setBusy] = useState(false);
  useEffect(() => {
    if (!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(token)) {
      setNotice('Dieser Befragungslink ist ungültig.'); return;
    }
    let active = true;
    void supabase.rpc('read_measure_poll',{p_token:token}).then(({data,error}) => {
      if (!active) return;
      if (error) setNotice('Die Befragung konnte nicht geladen werden.');
      else if (!data) setNotice('Dieser Link ist abgelaufen oder wurde bereits verwendet.');
      else { setQuestion(String(data)); setNotice(''); }
    });
    return () => { active = false; };
  }, [token]);
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (answer === null || busy) return;
    setBusy(true);
    const {error} = await supabase.rpc('answer_measure_poll',{p_token:token,p_answer:answer});
    setBusy(false);
    if (error) { setNotice(error.message); return; }
    setQuestion(''); setNotice('Vielen Dank. Ihre Antwort ist eingegangen.');
  }
  return <main className="min-h-screen bg-slate-50 p-5">
    <article className="mx-auto mt-10 max-w-lg rounded-xl border bg-white p-5">
      <h1 className="text-2xl font-semibold">Kurze Mitarbeitendenbefragung</h1>
      {notice && <p role="status" className="mt-3 text-sm">{notice}</p>}
      {question && <form onSubmit={submit} className="mt-4 space-y-3">
        <p className="text-sm text-slate-600">Die Teilnahme ist freiwillig. Die Antwort fliesst in eine zusammengefasste Statistik ein.</p>
        <fieldset><legend className="mb-2 font-semibold">{question}</legend>
          {labels.map((label,i) => <label className="flex gap-2 rounded-lg p-2 hover:bg-slate-50" key={label}>
            <input type="radio" required name="answer" value={i+1} checked={answer === i+1} onChange={() => setAnswer(i+1)}/>{i+1} · {label}
          </label>)}
        </fieldset>
        <button disabled={busy || answer === null} className="rounded-lg bg-teal-700 px-4 py-2 text-white disabled:opacity-50">Antwort absenden</button>
      </form>}
    </article>
  </main>;
}
