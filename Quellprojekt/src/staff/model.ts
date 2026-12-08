export const complaintTopics = {
  arbeitsorganisation:'Arbeitsorganisation', zusammenarbeit:'Zusammenarbeit',
  arbeitsumfeld:'Arbeitsumfeld', sicherheit:'Sicherheit', sonstiges:'Sonstiges',
} as const;
export const complaintStatuses = { neu:'Neu', in_bearbeitung:'In Bearbeitung', abgeschlossen:'Abgeschlossen' } as const;
export type Topic = keyof typeof complaintTopics;
export type ComplaintStatus = keyof typeof complaintStatuses;
export type Person = { id:string; full_name:string; personnel_no:string|null; team:string };
export type Absence = {
  id:string; user_id:string; start_date:string; days:number|null; starts_at:string|null; ends_at:string|null;
  work_minutes:number|null; updated_at:string;
};
export type ComplaintDraft = { category:Topic; subject:string; message:string };
export type Complaint = ComplaintDraft & {
  id:string; created_at:string; status:ComplaintStatus; full_name?:string; personnel_no?:string|null; team?:string;
};
export type AbsenceDraft = { start:string; end:string|null; workMinutes:number|null };
export type StaffStore = {
  staff:()=>Promise<Person[]>;
  reviewOwners:()=>Promise<Person[]>;
  setNumber:(id:string,value:string)=>Promise<void>;
  absences:(id:string)=>Promise<Absence[]>;
  openAbsences:()=>Promise<Absence[]>;
  saveAbsence:(id:string,value:AbsenceDraft,original?:Absence)=>Promise<void>;
  complaints:()=>Promise<Complaint[]>;
  submitComplaint:(draft:ComplaintDraft)=>Promise<void>;
  setComplaintStatus:(id:string,value:ComplaintStatus)=>Promise<void>;
};
const formatter = new Intl.DateTimeFormat('sv-SE',{
  timeZone:'Europe/Zurich', year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',hourCycle:'h23',
});
export function swissInput(value:string|null) {
  if (!value) return '';
  return value.length===16 ? value : formatter.format(new Date(value)).replace(' ','T');
}
export function absenceText(stamp:string) {
  const [day,time] = swissInput(stamp).split('T');
  return day.split('-').reverse().join('.')+' · '+time;
}
export const isOpenAbsence=(a:Absence)=>!!a.starts_at&&a.ends_at===null;
export function validateAbsence(d:AbsenceDraft) {
  if (!d.start || !Number.isFinite(Date.parse(d.start+'Z'))) throw new Error('Bitte einen gültigen Beginn angeben.');
  if (!d.end && d.start>swissInput(new Date().toISOString())) throw new Error('Eine laufende Fehlzeit darf nicht in der Zukunft beginnen.');
  const elapsed = d.end ? (Date.parse(d.end+'Z')-Date.parse(d.start+'Z'))/60000 : null;
  if (elapsed!==null && (!Number.isFinite(elapsed)||elapsed<=0)) throw new Error('Das Ende muss nach dem Beginn liegen.');
  if (d.workMinutes!==null && (!Number.isInteger(d.workMinutes) || d.workMinutes<=0)) {
    throw new Error('Ausgefallene Arbeitszeit in ganzen, positiven Minuten angeben.');
  }
}
