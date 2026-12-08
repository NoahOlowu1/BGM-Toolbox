import type { Measure } from './catalog';
import { addDays, type Draft } from './model';

type Duration = { days:number; reason:string };
const schedules:Record<string,Duration> = Object.fromEntries([
  ['Schichtpläne vier Wochen im Voraus veröffentlichen',84,'Drei Planungszyklen einplanen, damit Vorlauf und Ausnahmen sichtbar werden.'],
  ['Schichttausch verbindlich regeln',42,'Regeln vereinbaren und den Tausch über mindestens einen Planungszyklus testen.'],
  ['Spätschicht und Frühschicht entflechten',56,'Eine Rotation vorbereiten, erproben und anhand der tatsächlichen Wechsel prüfen.'],
  ['Überstunden nach Belastungsspitzen abbauen',70,'Eine Belastungsspitze und die anschliessende Entlastung abdecken.'],
  ['Erreichbarkeit nach Feierabend regeln',28,'Regeln einführen und im Arbeitsalltag beobachten.'],
  ['Pausenvertretung organisieren',35,'Mehrere Schichtfolgen mit der neuen Vertretung prüfen.'],
  ['Aufträge anhand verfügbarer Kapazität priorisieren',42,'Kapazitäten erfassen und die Priorisierung in mehreren Wochen anwenden.'],
  ['Kurzfristige Personalausfälle mit Reserve abfedern',56,'Reserve planen und ihre Nutzung in unterschiedlichen Schichten beobachten.'],
  ['Belastende Aufgaben rotieren',42,'Aufgaben erfassen und mehrere Rotationen ausprobieren.'],
  ['Unterbrechungen mit einem Servicedienst bündeln',42,'Den Dienst einrichten und im Alltag auf Entlastung prüfen.'],
  ['Engpässe bei Material vor dem Einsatz klären',21,'Den Materialcheck bei mehreren Einsätzen erproben.'],
  ['Arbeitsprozesse mit hoher Fehlerlast vereinfachen',56,'Ablauf analysieren, einen Pilot starten und die Nacharbeit vergleichen.'],
  ['Hebe- und Transporthilfen am Einsatzort verfügbar machen',56,'Auswahl, Bereitstellung und Nutzung im Betrieb einplanen.'],
  ['Greifhöhen am Packplatz anpassen',21,'Packplätze umstellen und mit den Beschäftigten testen.'],
  ['Vibration und Handbelastung bei Werkzeugwahl berücksichtigen',56,'Zeit für fachliche Beurteilung und Erprobung lassen.'],
  ['Störlärm an Arbeitsplätzen reduzieren',42,'Störquelle bestimmen, Veränderung testen und Rückmeldung einholen.'],
  ['Arbeitsplätze bei Schichtwechsel einstellen',14,'Check einführen und über mehrere Übergaben beobachten.'],
  ['Führungsgespräche mit verbindlicher Rückmeldung einführen',56,'Gespräche durchführen und erste Folgeschritte prüfen.'],
  ['Entscheidungswege bei Überlastung klären',14,'Ablauf vereinbaren, kommunizieren und anhand von Beispielen testen.'],
  ['Führung auf Schichtübergaben abstimmen',28,'Mehrere Übergaben mit dem neuen Ablauf beobachten.'],
  ['Geschäftsleitung überprüft strukturelle Belastungen quartalsweise',112,'Einen ersten Review und die Nachverfolgung bis ins nächste Quartal abdecken.'],
  ['Neuen Mitarbeitenden eine Ansprechperson zuweisen',42,'Einführungsphase und eine Rückmeldung nach dem ersten Monat abdecken.'],
  ['Kurze Übergaberunde zwischen Teams einführen',21,'Die Kurzrunde über mehrere reguläre Übergaben erproben.'],
  ['Schnittstellen mit einer Zuständigkeitsmatrix klären',42,'Die Matrix abstimmen und ihre Nutzung im Alltag überprüfen.'],
  ['Konfliktanlaufstelle und Meldeweg bekannt machen',28,'Meldeweg klären, kommunizieren und seine Bekanntheit erheben.'],
  ['Externe Teammediation mit Folgetermin',56,'Zeit für Moderation, Vereinbarungen und einen Folgetermin vorsehen.'],
  ['Zuständigkeiten bei Rückkehrgesprächen klären',42,'Ablauf festlegen und anhand der verfügbaren Fälle überprüfen.'],
  ['Arbeitsaufgaben für stufenweise Rückkehr vorbereiten',56,'Einsatzmöglichkeiten gemeinsam klären und ihre Verfügbarkeit prüfen.'],
  ['Externe Wiedereingliederungsberatung koordinieren',84,'Termine und mehrere organisatorische Rückkehrschritte einplanen.'],
  ['Vertretungsrolle bei längeren Absenzen festlegen',35,'Übergaben erproben und prüfen, ob die Vertretung tragbar ist.'],
  ['Zugang zu unabhängiger Beratung klar kommunizieren',28,'Kontaktweg abstimmen, kommunizieren und seine Bekanntheit prüfen.'],
  ['Verlässliche Ansprechzeiten bei privaten Belastungen',21,'Ansprechzeiten festlegen, bekannt machen und Zugänglichkeit prüfen.'],
  ['Kurz-Pausen-Check im Team',14,'Pausenregel vereinbaren und während zweier Arbeitswochen beobachten.'],
  ['Bildschirmarbeitsplatz-Check',14,'Checks durchführen und zeitnah umsetzbare Anpassungen kontrollieren.'],
  ['Meetingfreie Fokuszeit',28,'Kalenderregeln im Alltag testen und Terminkonflikte erfassen.'],
  ['Konflikt-Besprechung mit Moderation',42,'Gespräch, Vereinbarungen und einen Folgetermin einplanen.'],
  ['Team-Workshop Arbeitsbelastung',56,'Workshop vorbereiten und die Umsetzung der beschlossenen Schritte verfolgen.'],
  ['Ergonomie-Tag',28,'Vorbereitung, Durchführung und Nachkontrolle der Anpassungen einrechnen.'],
  ['Führungskräfte-Coaching',84,'Mehrere Coachingtermine und Zeit für die Anwendung im Alltag einplanen.'],
  ['Arbeitszeit-Modelle prüfen',98,'Analyse, Testbetrieb und Rückmeldungen über mehrere Planungszyklen abdecken.'],
  ['Rollen- und Zuständigkeits-Clearing',56,'Rollen klären und ihre Anwendung an Schnittstellen erproben.'],
  ['Case-Management Einzelhilfe',84,'Rückkehrschritte organisatorisch koordinieren und den Zeitraum individuell anpassen.'],
  ['Betriebsärztliche Beratung',56,'Beratung und die betriebliche Umsetzung ausgewählter Empfehlungen einplanen.'],
  ['Psychotherapie-Sprechstunde als Benefit',84,'Einführung und erste Prüfung des Zugangs einplanen, unabhängig von der Dauer des Angebots.'],
].map(([title,days,reason])=>[title,{days,reason}])) as Record<string,Duration>;
export function durationFor(measure:Measure):Duration {
  if(measure.design.guide)return {days:measure.design.guide.days,reason:'Empfohlene Pilotdauer zwischen Vorbereitung und Bilanz.'};
  return schedules[measure.title]??{days:({quick_win:21,team:42,strukturell:70,extern:84} as Record<string,number>)[measure.level]??42,
    reason:'Richtwert für Einführung, Erprobung und Auswertung. Termine und Ressourcen vor Ort abgleichen.'};
}
export function recommendedEnd(start:string,days:number) {return addDays(start,days-1);}
export function checkpoints(plan:Draft) {
  if(!plan.start_date||!plan.end_date)return [];
  const dates:string[]=[];
  for(let date=addDays(plan.start_date,14);addDays(date,7)<=plan.end_date;date=addDays(date,14))dates.push(date);
  return dates;
}

export function checkDates(start: string, end: string) {
  const dates: string[] = [];
  if (end >= addDays(start, 55)) {
    for (let day = addDays(start, 28); day < end; day = addDays(day, 28)) dates.push(day);
  }
  return dates;
}
