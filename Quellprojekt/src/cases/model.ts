import { guideSteps, milestoneDate, type MeasureGuide } from '@/planning/restaurantGuides';
import { checkDates } from '@/planning/durations';
import type { SignalItem } from '@/components/signals';
import { signalCategoryFor, signalSlotFor } from '@/components/signals';
import { CATEGORY_LABELS, type Category } from '@/lib/supabase';
import { addDays, today, type Review, type Status } from '@/planning/model';
import type { Survey } from '@/staff/surveys';
import type { Person } from '@/staff/model';
import { inviteWarning } from '@/staff/surveyRules';

export const allTeams = 'Gesamtbetrieb';
export const ideaQuestion = 'Was würdest du ändern? Wie könnten wir es ausprobieren?';
export const phases = ['Klären', 'Ideen sammeln', 'Entscheiden', 'Umsetzen', 'Wirkung prüfen'];
export type Kind = 'clarify' | 'vote' | 'impact';
export const MIN_CLARIFY_RESPONSES = 1;
export type CaseSeed = { key: string; category: string; title: string; problem: string; team: string; measureId?: string };
export type CaseDecision = { need: string; resources: string; note: string; owner: string; outcome: string };
export type CasePlan = { measure: string; title: string; steps: string[]; budget: number; start: string; end: string; message: string; guide?: MeasureGuide };
export type CaseRecord = CaseSeed & {
  id: string; version: number; frozen?: boolean; stopped?: boolean; stop_reason?: string; decision?: CaseDecision; plan?: CasePlan; checked: number[];
  legacyReviews?: Review[]; legacy?: boolean; legacyStatus?: string; groups?: Record<string,string>; ideaSteps?: string[]; checkpoints?: string[]; finished?: boolean;
  surveys: Partial<Record<Kind, CaseResult>>;
};
export type CaseResult = Survey & {
  kind: Kind; closed: boolean; count: number | null; invited: number; hits: number[] | null;
  ideas?: string[]; options?: string[]; comparable?: boolean;
};
export type CasePublic = { id: string; title: string; team: string; start: string; end: string; message: string; finished: boolean };
export type CaseInvitation = Survey & { kind: Kind; problem: string; options?: string[] };
export type CaseLaunch = CaseSeed & { people: string[]; questions: string[]; closes_on: string };
export type CaseStore = {
  list: () => Promise<CaseRecord[]>;
  minimum: () => Promise<number>;
  launch: (draft: CaseLaunch) => Promise<string>;
  update: (id: string, version: number, action: string, value?: unknown) => Promise<void>;
  inbox: () => Promise<CaseInvitation[]>;
  answer: (id: string, scores: number[], idea?: string) => Promise<void>;
  simulateSurvey?: (id:string,kind:Kind,mode:'problem'|'ok')=>Promise<void>;
  publicMeasures: () => Promise<CasePublic[]>;
};

export const caseQuestions: Record<string, string[]> = {
  arbeitszeit: ['Meine Arbeitszeiten sind für mich gut planbar.', 'Ich kenne meine Arbeitszeiten früh genug.', 'Kurzfristige Änderungen lassen sich für mich gut bewältigen.'],
  arbeitslast: ['Ich kann meine Arbeitsmenge gut bewältigen.', 'Meine Prioritäten sind während der Arbeit klar.', 'Ich kann meine vorgesehenen Pausen regelmässig nutzen.'],
  konflikte: ['Die Zusammenarbeit in meinem Team funktioniert gut.', 'Wir sprechen Unklarheiten frühzeitig an.', 'In meinem Team gehen wir respektvoll miteinander um.'],
  fuehrung: ['Ich fühle mich bei Arbeitsproblemen durch meine Führungskraft unterstützt.', 'Ich weiss, an wen ich mich bei Problemen wenden kann.', 'Meine Rückmeldungen werden ernst genommen.'],
  ergonomie: ['Ich kann körperlich belastende Aufgaben gut bewältigen.', 'Die benötigten Hilfsmittel stehen mir zur Verfügung.', 'Ich kann meinen Arbeitsplatz an meine Bedürfnisse anpassen.'],
  allgemein: ['Ich empfinde meine Arbeitsbedingungen als gut.', 'Ich kann Schwierigkeiten bei der Arbeit ansprechen.', 'Für Probleme im Arbeitsalltag finde ich Unterstützung.'],
};

export function fromSignal(signal: SignalItem, team?: string): CaseSeed {
  const category = signalCategoryFor(signal);
  return { key: signalSlotFor(signal), category, title: CATEGORY_LABELS[category as Category] ?? 'Arbeitsbedingungen',
    problem: signal.detail.slice(0,600), team: team || signal.team || allTeams };
}
export function launchDefaults(seed: CaseSeed, people: Person[], minimum: number): CaseLaunch {
  const team = people.filter(person => seed.team === allTeams || person.team === seed.team);
  return { ...seed, people: (team.length < 2 * minimum ? people : team).map(person => person.id),
    questions: caseQuestions[seed.category] ?? caseQuestions.allgemein, closes_on: addDays(today(), 7) };
}
export function launchWarning(draft: CaseLaunch, people: Person[], minimum: number) {
  const teamSize = people.filter(person => person.team === draft.team).length;
  const expanded = draft.team !== allTeams && teamSize < 2 * minimum && draft.people.some(id => people.some(person => person.id === id && person.team !== draft.team));
  return expanded
    ? `Das Team hat ${teamSize} Mitarbeitende. ${inviteWarning(teamSize, minimum) ?? ''} Die Vorauswahl umfasst den Gesamtbetrieb.`
    : inviteWarning(draft.people.length, minimum);
}
export function casePhase(record: CaseRecord) {
  if (record.surveys.impact || (record.finished && !record.stopped)) return 4;
  if (record.plan) return 3;
  if (record.decision) return 2;
  if (record.surveys.clarify?.closed) return record.surveys.vote?.closed ? 2 : 1;
  if (!record.surveys.clarify) return 2;
  return 0;
}
export function decisionValid(d: CaseDecision) {
  return ['belegt','offen','kein'].includes(d.need) && ['gesichert','offen','fehlt'].includes(d.resources) &&
    (d.resources === 'gesichert' || !!d.note.trim()) && !!d.owner.trim() &&
    ['umsetzen','zurueckstellen','abschliessen'].includes(d.outcome) &&
    (d.outcome !== 'umsetzen' || (d.need === 'belegt' && d.resources === 'gesichert'));
}

export function caseStatus(record: CaseRecord, day = today()): Status | 'abklaerung' {
  if (record.stopped || record.legacyStatus === 'gestoppt') return 'gestoppt';
  if (record.finished) return 'abgeschlossen';
  if (record.frozen || record.legacyStatus === 'eingefroren') return 'eingefroren';
  return record.plan ? record.plan.start <= day ? 'laufend' : 'zugewiesen' : 'abklaerung';
}
export function caseDue(record: CaseRecord, day = today()) {
  if (record.finished || record.frozen || record.stopped) return false;
  const surveys = Object.values(record.surveys);
  if (surveys.some(s=>!s.closed && s.closes_on<=day)) return true;
  if (!record.plan) return surveys.every(s=>s.closed) && (!record.decision || record.decision.outcome==='umsetzen');
  const plan=record.plan;
  const intermediateDue=plan.guide
    ? plan.guide.milestones.some(m=>milestoneDate(plan.start,plan.end,m.fraction)<=day &&
      m.goals.some(goal=>!record.checked.includes(plan.steps.indexOf(goal))))
    : checkDates(plan.start,plan.end).some(date=>date<=day && !record.checkpoints?.includes(date));
  return intermediateDue || (plan.end<=day && (!record.surveys.impact || record.surveys.impact.closed));
}
export function guideComplete(plan: CasePlan,checked:number[]) {
  return !plan.guide || guideSteps(plan.guide).every(goal=>checked.includes(plan.steps.indexOf(goal)));
}
export const surveyNames: Record<Kind,string> = {clarify:'Teambefragung',vote:'Abstimmung',impact:'Wirkungsmessung'};
