import { monthAgenda } from './monthAgenda';
import { monthEnd, today, type PlanningData } from './model';

export type TimelineFocus = 'running' | 'decisions';

export function dueReviews(data: PlanningData, current = today()) {
  const calendarMonth=current.slice(0,7)+'-01';
  return monthAgenda(data.plans,data.reviews,data.history,calendarMonth,current)
    .filter((item)=>!item.review?.evaluated_at&&!item.blocked)
    .map((item)=>({due_on:item.checkpoint??monthEnd(calendarMonth),assignment_id:item.plan.id}));
}
