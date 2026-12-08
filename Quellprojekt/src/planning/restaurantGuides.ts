import entries from './restaurantGuides.json';
import type { Measure } from './catalog';
import { addDays } from './model';

export type Milestone = { title: string; detail: string; goals: string[]; fraction: number };
export type MeasureGuide = { days: number; sources: string[]; metric: string; milestones: Milestone[] };
type RestaurantTemplate = MeasureGuide & {title:string;setting:string;description:string;category?:string};
export const restaurantGuides: Readonly<Record<string, RestaurantTemplate>> = entries;

export function guideSteps(guide?: MeasureGuide) {
  return guide?.milestones.flatMap(item=>item.goals) ?? [];
}
export function withGuideSteps<T extends {steps:string[]}>(plan: T, guide: MeasureGuide) {
  return {...plan,steps:[...plan.steps,...guideSteps(guide).filter(goal=>!plan.steps.includes(goal))],guide};
}
export function milestoneDate(start: string,end: string,fraction: number) {
  return addDays(start,Math.round((Date.parse(end)-Date.parse(start))/86400000*fraction));
}
export function applyRestaurantTemplate(measure: Measure): Measure {
  const data=restaurantGuides[measure.id];
  if(!data)return measure;
  const {title,setting,description,category,days,sources,metric,milestones}=data;
  const guide={days,sources,metric,milestones};
  return {...measure,title,description,category:category??measure.category,success_metric:metric,
    design:{...measure.design,setting,guide,steps:guideSteps(guide),delivery:'Zwischenziele und Meilensteine abhaken',
      outcome:metric,source:'Prozessdaten, Arbeitsplatzbeobachtung oder freiwillige Rückmeldungen',interval:'Meilensteine und Abschluss',target:null,unit:''}};
}

export const evidence: Record<string,{label:string;url:string;type:string;context:string}> = {
  bfs:{label:'BFS – Schweizerische Gesundheitsbefragung 2022',url:'https://dam-api.bfs.admin.ch/hub/api/dam/assets/31866442/master#page=8',type:'Schweizer Branchendaten',context:'69 % nannten mindestens drei körperliche und 67 % mindestens drei psychosoziale Risikotypen im Gastgewerbe. Die Befragung erfasst die gesamte Branche.'},
  sector:{label:'Grimmond et al. (2024) – Systematische Übersicht zur Gastronomie',url:'https://doi.org/10.1002/ajim.23620',type:'Branchenbezogene Risikoforschung',context:'Die Studien betreffen Mitarbeitende in Gastronomie und Bars. Die Daten sind überwiegend beobachtend und begründen die Auswahl der Themen.'},
  schedule:{label:'Harknett et al. (2021) – Planbarkeit von Schichten',url:'https://doi.org/10.1073/pnas.2107828118',type:'Quasi-experimentelle Evidenz',context:'Nach Einführung einer Regelung in Seattle verbesserten sich Planbarkeit, Schlafqualität und subjektives Wohlbefinden bei Beschäftigten grosser Handels- und Gastronomiebetriebe. Psychische Belastung im engeren Sinn veränderte sich in der Studie nicht messbar.'},
  org:{label:'Aust et al. (2023) – Betriebliche Interventionen',url:'https://doi.org/10.5271/sjweh.4097',type:'Übersicht über mehrere Branchen',context:'Arbeitszeitgestaltung und mehr Einfluss auf Arbeitsabläufe können Arbeitsbedingungen verbessern. Die gesundheitlichen Effekte hängen von Ansatz und Umfeld ab.'},
  who:{label:'WHO – Leitlinie zur psychischen Gesundheit bei der Arbeit',url:'https://www.who.int/publications-detail-redirect/9789240053052',type:'Leitlinie',context:'Die WHO empfiehlt, psychosoziale Risiken betrieblich zu beurteilen und organisatorisch anzugehen. Die Empfehlung für allgemeine organisatorische Interventionen ist bedingt, bei sehr niedriger Sicherheit der Evidenz.'},
  gav:{label:'L-GAV Gastgewerbe – Art. 21',url:'https://l-gav.ch/vertrag-aktuell/iv-arbeitszeit-und-freizeit/art-21-arbeitsplan-/-arbeitszeiterfassung-/-arbeitszeitkontrolle',type:'Schweizer Vorgabe',context:'Die Vorschrift behandelt schriftliche Planung, Mitsprache, Änderungen und Zeiterfassung. Für Jahres- und Saisonbetriebe gelten unterschiedliche Planungsvorläufe.'},
  pause:{label:'SECO – Arbeitszeit und Pausen',url:'https://www.seco.admin.ch/de/entsendung-arbeitszeitregelung',type:'Schweizer Vollzugshinweise',context:'Die Seite erläutert Arbeitszeit, Ruhezeit und Pausen. Die passende Vertretung und die praktische Einhaltung plant der Betrieb vor Ort.'},
  kitchen:{label:'EKAS und Suva – Gefährdungen im Gastgewerbe',url:'https://www.ekas.admin.ch/fileadmin/Dokumente/Unfall_kein_Zufall/06209_d.pdf',type:'Schweizer Praxisleitfaden',context:'Der Branchenleitfaden unterstützt die Beurteilung von Küchen-, Service- und Lagerarbeitsplätzen.'},
  seco:{label:'SECO – Psychosoziale Risiken am Arbeitsplatz',url:'https://www.seco.admin.ch/de/psy-at-work',type:'Schweizer Praxishinweise',context:'Der Leitfaden beschreibt, wie Betriebe arbeitsbedingte psychosoziale Risiken erkennen und die persönliche Integrität schützen können.'},
  return:{label:'Cochrane – Anpassungen am Arbeitsplatz beim Wiedereinstieg',url:'https://www.cochrane.org/evidence/CD006955_changes-workplace-preventing-disability-workers-sick-leave',type:'Indirekte Interventionsevidenz',context:'Arbeitsplatzinterventionen verkürzten vor allem bei Muskel-Skelett-Beschwerden die Zeit bis zur Rückkehr. Die Ergebnisse unterscheiden sich nach Grund der Absenz.'},
  slip:{label:'Bell et al. (2019) – Rutschhemmende Arbeitsschuhe',url:'https://stacks.cdc.gov/view/cdc/216658',type:'Randomisierte Studie in der Verpflegung',context:'In US-Schulküchen gingen Versicherungsfälle nach Ausrutschen in der Gruppe mit kostenlos abgegebenen rutschhemmenden Schuhen von 3,54 auf 1,18 je 10’000 Arbeitsmonate zurück. Das ist kein Zielwert für einzelne Restaurants.'},
  heat:{label:'SECO – Hitze am Arbeitsplatz beurteilen',url:'https://www.seco.admin.ch/de/klima',type:'Schweizer Praxishinweise',context:'Das SECO stellt Beurteilungshilfen und Schutzempfehlungen für Hitze in Innenräumen und im Freien bereit.'},
  night:{label:'Stadt Zürich – Prävention in Gastrobetrieben',url:'https://www.stadt-zuerich.ch/content/dam/web/de/lebenslagen/unterstuetzung-und-beratung/dokumente/gleichstellung/zuerich-schaut-hin/nachtleben/zuerich-schaut-hin-werkzeugkoffer-praevention-fuer-gastrobetriebe.pdf',type:'Praxisleitfaden',context:'Der Werkzeugkoffer enthält Gastronomie-Beispiele für Prävention, Intervention und Hilfewege bei Belästigung.'},
  harassment:{label:'Eidgenössisches Büro für die Gleichstellung – Sexuelle Belästigung verhindern',url:'https://www.ebg.admin.ch/de/sexuelle-belastigung-am-arbeitsplatz-verhindern',type:'Schweizer Praxishinweise',context:'Der Leitfaden behandelt Prävention, Zuständigkeiten und Verfahren für Arbeitgebende.'},
};
