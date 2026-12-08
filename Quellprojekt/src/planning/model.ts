import type { GoalKey } from './goals';

export const statuses = {
  vorgemerkt: 'Vorgemerkt', zugewiesen: 'Geplant', laufend: 'Laufend',
  eingefroren: 'Eingefroren', abgeschlossen: 'Abgeschlossen', gestoppt: 'Gestoppt',
} as const;
export type Status = keyof typeof statuses;
export type NeedDecision = 'bestaetigt'|'anpassen'|'kein_bedarf';
export type NeedAssessment = {
  situation:string;needs:string;method:string;decision:NeedDecision;
  necessity?:'belegt'|'offen'|'kein'; resources?:'gesichert'|'offen'|'fehlt';
  resource_notes?:string; budget_limit?:number|null; survey_exception?:string;
};
export type PrecheckData = {
  score: number;
  responses: number;
  question: string;
  date: string;
  signalDetail: string;
};
export type PlanSelection = {
  measureId: string;
  team?: string;
  precheck?: PrecheckData;
};
export type BaselineDraft = { value:number; day:string; metric:string; unit:string; source:string; sample:number|null; from_survey?:boolean } | { survey:true };
export type Draft = {
  measure_id: string; assigned_team: string; status: Status; responsible: string;
  start_date: string | null; end_date: string | null; follow_up_date: string | null;
  goal: string; custom_steps: string; delivery_indicator: string; outcome_indicator: string; baseline: number | null; baseline_date: string | null; target: number | null;
  hours: number; hourly_rate: number; external_cost: number; recurring_cost: number; months: number;
  actual_cost: number | null; change_reason: string;
  baseline_metric?:string|null; baseline_unit?:string|null; baseline_source?:string|null; baseline_sample?:number|null; baseline_from_survey?:boolean;
  cadence?: 'monatlich'|'bedarf_14tage'; needs_on?: string|null; needs_topic?:string|null; start_survey_required?:boolean;
};
export type Plan = Draft & { id: string; version: number; created_at: string;
  unified_budget?: number; unified_message?: string; unified_stop_reason?: string; unified_checkpoints?: string[];
};
export type ReviewDraft = {
  planned_result: string; progress: string; implementation: number | null; outcome: number | null; sample: number | null;
  measured_on: string | null; source: string; reasons: string; next_step: string; owner: string;
  decision: string;
  need_assessment?: NeedAssessment; goal_key?: GoalKey|null; reached_goal_keys?: GoalKey[]; next_goal_key?: GoalKey|null;
};
export type Review = ReviewDraft & {
  id: string; assignment_id: string; due_on: string; kind: 'monatlich' | 'abschluss' | 'ausblick' | 'bedarf' | 'zwischen'; agenda_month?: string | null; checkpoint_on?: string|null;
  evaluated_at: string | null;
};
export type History = {
  id: string; assignment_id: string; actor_label: string; occurred_at: string;
  event: string; details: Record<string, { vorher: unknown; nachher: unknown }>; reason: string;
};
export type PlanningData = { plans: Plan[]; reviews: Review[]; history: History[] };
export const emptyData: PlanningData = { plans: [], reviews: [], history: [] };
export const emptyReview: ReviewDraft = {
  planned_result: '', progress: '', implementation: null, outcome: null, sample: null, measured_on: null,
  source: '', reasons: '', next_step: '', owner: '', decision: 'Weiterführen',
};
export const blankDraft: Draft = {
  measure_id: '', assigned_team: '', status: 'vorgemerkt', responsible: '',
  start_date: null, end_date: null, follow_up_date: null, goal: '', custom_steps: '', delivery_indicator: '', outcome_indicator: '', baseline: null,
  baseline_date: null, target: null, hours: 0, hourly_rate: 60, external_cost: 0,
  recurring_cost: 0, months: 1, actual_cost: null, change_reason: '',
};
export const decisions = ['Weiterführen', 'Anpassen', 'Pausieren', 'Ausweiten', 'Abschliessen', 'Neu planen', 'Stoppen'];
export const dateLabel = (date: string | null) => date
  ? new Intl.DateTimeFormat('de-CH', { dateStyle: 'medium', timeZone: 'UTC' }).format(new Date(date))
  : 'Offen';
export const today = () => new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Zurich' }).format(new Date());
export const chf = (amount: number) => new Intl.NumberFormat('de-CH', { style: 'currency', currency: 'CHF' }).format(amount);
export const budget = (p: Draft) => p.hours * p.hourly_rate + p.external_cost + p.recurring_cost * p.months;

export function addDays(date:string,days:number) {
  return new Date(Date.parse(date)+days*86_400_000).toISOString().slice(0,10);
}
export function addMonths(date: string, amount: number) {
  const [year, month, day] = date.split('-').map(Number);
  const first = new Date(Date.UTC(year, month - 1 + amount, 1));
  const last = new Date(Date.UTC(first.getUTCFullYear(), first.getUTCMonth() + 1, 0)).getUTCDate();
  first.setUTCDate(Math.min(day, last));
  return first.toISOString().slice(0, 10);
}

export function monthEnd(month: string) {
  const afterMonth = addMonths(month.slice(0,7)+'-01',1);
  return new Date(Date.parse(afterMonth)-86_400_000).toISOString().slice(0,10);
}

export function expectedReviews(plan: Draft): Pick<Review, 'due_on' | 'kind'>[] {
  const result: Pick<Review, 'due_on' | 'kind'>[] = [];
  if (plan.status === 'vorgemerkt' || plan.status === 'gestoppt' || plan.status === 'eingefroren' || !plan.start_date || !plan.end_date) return result;
  const first = plan.start_date.slice(0,7)+'-01';
  const last = plan.end_date.slice(0,7)+'-01';
  for (let index = 0; index < 123; index++) {
    const month = addMonths(first,index);
    if (month>last) break;
    result.push({due_on:monthEnd(month),kind:month===last?'abschluss':'monatlich'});
  }
  return result;
}

export function planChanges(old: Plan | undefined, fresh: Draft): History['details'] {
  return Object.fromEntries(Object.entries(fresh)
    .filter(([key, value]) => key !== 'change_reason' && old?.[key as keyof Draft] !== value)
    .map(([key, value]) => [key, { vorher: old?.[key as keyof Draft] ?? null, nachher: value }]));
}

export function planDraft(plan:Plan):Draft {
  const draft:Partial<Plan>={...plan};
  delete draft.id;
  delete draft.created_at;
  delete draft.version;
  return draft as Draft;
}
