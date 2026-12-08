import { supabase, getErrorMessage } from '@/lib/supabase';
import type { Measure } from './catalog';

export async function loadMeasures(): Promise<Measure[]> {
  const result = await supabase.from('measures').select('*').order('title');
  if (result.error) throw new Error(getErrorMessage(result.error));
  return (result.data ?? []).map((row) => ({ ...row, design: {
    setting: 'Alle Branchen', steps: [], delivery:'', outcome: row.success_metric, unit: '',
    source:'', interval:'Monatlich', target:null, hours:0, external:0, recurring:0, ...row.design,
  } })) as Measure[];
}
