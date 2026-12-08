import { readDemoLocalValue, storeDemoLocalValue } from '@/lib/demoStorage';
import { applyRestaurantTemplate, restaurantGuides } from './restaurantGuides';
import legacy from './legacyDemo.json';
import { additions, needsOnlyMeasure, type Measure } from './catalog';
import { emptyData, type PlanningData } from './model';

export const originalMeasures: Measure[] = [...additions, ...legacy, needsOnlyMeasure];
const existing=new Set(originalMeasures.map(m=>m.id));
const newMeasures=Object.entries(restaurantGuides).filter(([id])=>!existing.has(id)).map(([id])=>({
  ...needsOnlyMeasure,id,level:'team',effort_time:'Betrieblich einschätzen',effort_cost:'Aufwand vor Ort klären',
  effort_responsibility:'Betriebsleitung und verantwortliche Schichtleitung',
}));
export const demoMeasures=[...originalMeasures,...newMeasures].map(applyRestaurantTemplate);
const key = 'bgm-toolbox-planning-demo-v1';
export const readLegacyPlans = () => readDemoLocalValue<PlanningData>(key,emptyData);
export const writeLegacyPlans = (data: PlanningData) => storeDemoLocalValue(key,data);
