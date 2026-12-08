import { CATEGORY_LABELS, type Category } from '@/lib/supabase';

export interface SignalItem {
  source: string;
  team: string | null;
  priority: number;
  pattern: string;
  detail: string;
  suggested_measure_ids: string[] | null;
}

export function signalSlotFor(signal: SignalItem): string {
  const teamPart = signal.team ? encodeURIComponent(signal.team) : 'all';
  return `signal:${teamPart}:${encodeURIComponent(signal.source)}:${encodeURIComponent(signal.pattern)}`;
}

export function signalCategoryFor(signal: SignalItem): string {
  if (signal.source === 'feedback') {
    const raw = signal.pattern.replace(/^feedback_/, '');
    if (raw in CATEGORY_LABELS) return raw;
  }
  if (signal.pattern in CATEGORY_LABELS) return signal.pattern;
  if (signal.pattern === 'kurz_absenzen') return 'arbeitslast';
  return 'allgemein';
}

export function signalTitleFor(signal: SignalItem): string {
  const cat = signalCategoryFor(signal);
  const catLabel = cat in CATEGORY_LABELS ? CATEGORY_LABELS[cat as Category] : 'Arbeitsbedingungen';
  return signal.team ? `${signal.team} (${catLabel})` : catLabel;
}

