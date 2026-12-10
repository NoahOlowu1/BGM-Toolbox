export function ResponsesTabs({tab,onSelect}:{tab:'surveys'|'feedback';onSelect:(tab:'surveys'|'feedback')=>void}){
  return <nav aria-label="Rückmeldungen" className="mb-4 flex flex-wrap gap-2">
    {([['surveys','Fragebögen'],['feedback','Rückmeldungen & Beschwerden']] as const).map(([key,label])=>
      <button key={key} type="button" aria-pressed={tab===key} onClick={()=>onSelect(key)}
        className={'rounded-lg border px-3 py-2 text-sm font-medium '+(tab===key?'bg-teal-700 text-white':'bg-white text-teal-900')}>{label}</button>)}
  </nav>;
}
