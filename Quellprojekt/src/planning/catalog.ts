import type { MeasureGuide } from './restaurantGuides';

export type Measure = {
  id: string; title: string; description: string; level: string; category: string;
  effort_time: string; effort_cost: string; effort_responsibility: string; success_metric: string;
  design: { setting: string; steps: string[]; delivery: string; outcome: string; unit: string;
    source: string; interval: string; target: number | null; hours: number; external: number; recurring: number; guide?: MeasureGuide };
};

export const needsOnlyId='76370000-0000-4000-8000-000000000014';
export const needsOnlyMeasure:Measure={
  id:needsOnlyId,title:'Bedarf und Bedürfnisse klären',description:'Belastung und Bedürfnisse erfassen, bevor eine Massnahme ausgewählt wird.',
  level:'quick_win',category:'allgemein',effort_time:'',effort_cost:'',effort_responsibility:'HR / BGM',success_metric:'',
  design:{setting:'Alle Branchen',steps:[],delivery:'',outcome:'',unit:'',source:'',interval:'',target:null,hours:0,external:0,recurring:0},
};

type Entry = [string, string, string, string, string, string, string, string, number, number, number?];
// Title, category, level, setting, action, implementation indicator, outcome indicator, source, target (%), hours, external CHF.
const entries: Entry[] = [
 ['Schichtpläne vier Wochen im Voraus veröffentlichen','arbeitszeit','strukturell','Schichtbetrieb','Planungsfrist festlegen | Plan am Stichtag veröffentlichen | Ausnahmen dokumentieren','Fristgerecht veröffentlichte Pläne (%)','Mitarbeitende mit gut planbaren Schichten (%)','Planungsdaten und kurze Team-Befragung',70,20],
 ['Schichttausch verbindlich regeln','arbeitszeit','team','Logistik','Tauschregeln vereinbaren | Ansprechperson benennen | Testmonat auswerten','Fristgerecht bearbeitete Tauschanfragen (%)','Mitarbeitende mit zufriedenstellender Tauschmöglichkeit (%)','Tauschliste und Team-Befragung',75,10],
 ['Spätschicht und Frühschicht entflechten','arbeitszeit','strukturell','Schichtbetrieb','Kurze Wechsel im Plan zählen | Rotation anpassen | Plan nach vier Wochen prüfen','Dienstpläne nach neuer Rotation (%)','Mitarbeitende mit guter Erholung zwischen Schichten (%)','Dienstplan und Team-Befragung',75,18],
 ['Überstunden nach Belastungsspitzen abbauen','arbeitszeit','strukturell','Logistik','Spitzenzeiten bestimmen | Entlastungsfenster verankern | Zeitkonten monatlich prüfen','Zeitkonten mit vereinbartem Abbaupfad (%)','Mitarbeitende mit ausreichender Erholungszeit (%)','Zeitkonten und Team-Befragung',75,14],
 ['Erreichbarkeit nach Feierabend regeln','arbeitszeit','quick_win','Büro','Ausnahmen definieren | Regeln im Team besprechen | Nach vier Wochen nachfragen','Teams mit kommunizierter Regel (%)','Mitarbeitende mit ungestörter Freizeit (%)','Teamprotokoll und kurze Befragung',80,5],
 ['Pausenvertretung organisieren','arbeitszeit','team','Schichtbetrieb','Pausenfenster erfassen | Vertretung pro Schicht festlegen | Lücken wöchentlich besprechen','Schichten mit festgelegter Vertretung (%)','Mitarbeitende, die ihre Pausen wahrnehmen können (%)','Schichtliste und Befragung',85,8],
 ['Aufträge anhand verfügbarer Kapazität priorisieren','arbeitslast','strukturell','Büro','Kapazität schätzen | Prioritäten samt Streichliste vereinbaren | Wöchentlich aktualisieren','Wochen mit geprüfter Prioritätenliste (%)','Mitarbeitende, die ihre Arbeitsmenge als bewältigbar erleben (%)','Wochenplanung und Team-Befragung',75,12],
 ['Kurzfristige Personalausfälle mit Reserve abfedern','arbeitslast','strukturell','Logistik','Engpassschichten bestimmen | Vertretungsreserve planen | Aktivierung auswerten','Engpassschichten mit Reserveplanung (%)','Schichten mit ausreichender Besetzung (%)','Besetzungsplan',85,20],
 ['Belastende Aufgaben rotieren','arbeitslast','team','Bau','Belastungsschwerpunkte erfassen | Rotation vereinbaren | Erfahrungswerte prüfen','Arbeitstage mit geplanter Rotation (%)','Mitarbeitende mit ausgewogen erlebter Belastung (%)','Einsatzplan und Team-Befragung',75,10],
 ['Unterbrechungen mit einem Servicedienst bündeln','arbeitslast','team','Büro','Häufige Unterbrechungen sammeln | Servicedienst und Zeitfenster festlegen | Testmonat auswerten','Werktage mit besetztem Servicedienst (%)','Mitarbeitende mit ausreichend ungestörter Arbeitszeit (%)','Dienstplan und Befragung',75,7],
 ['Engpässe bei Material vor dem Einsatz klären','arbeitslast','quick_win','Bau','Fehlmaterial der letzten Einsätze sammeln | Materialcheck im Vorlauf einführen | Nachbestellungen erfassen','Einsätze mit Materialcheck (%)','Einsätze ohne materialbedingte Unterbrechung (%)','Einsatzliste',90,6],
 ['Arbeitsprozesse mit hoher Fehlerlast vereinfachen','arbeitslast','strukturell','Logistik','Häufige Nacharbeit bestimmen | Einen Ablauf vereinfachen | Nacharbeit erneut erheben','Pilotvorgänge nach vereinfachtem Ablauf (%)','Vorgänge ohne Nacharbeit (%)','Qualitätsprotokoll',90,24],
 ['Hebe- und Transporthilfen am Einsatzort verfügbar machen','ergonomie','strukturell','Bau','Hebevorgänge erfassen | Geeignete Hilfen auswählen | Einsatz und Bedienung prüfen','Arbeitsplätze mit verfügbaren Hilfsmitteln (%)','Beobachtete Lastentransporte mit geeigneter Hilfe (%)','Stichprobe vor Ort',85,16,1500],
 ['Greifhöhen am Packplatz anpassen','ergonomie','team','Logistik','Häufig gegriffene Güter bestimmen | Greifhöhen anpassen | Mit Beschäftigten testen','Angepasste Packplätze (%)','Beobachtete Griffe im gut erreichbaren Bereich (%)','Arbeitsplatzbeobachtung',85,12,300],
 ['Vibration und Handbelastung bei Werkzeugwahl berücksichtigen','ergonomie','extern','Bau','Werkzeuge und Tätigkeiten erfassen | Fachperson beiziehen | Geeignete Varianten erproben','Relevante Werkzeuge mit fachlicher Beurteilung (%)','Überprüfte Einsätze mit geeigneter Werkzeugwahl (%)','Fachbegehung und Einsatzstichprobe',80,10,1800],
 ['Störlärm an Arbeitsplätzen reduzieren','ergonomie','strukturell','Büro','Störquellen beobachten | Eine technische oder räumliche Änderung testen | Erneut befragen','Priorisierte Lärmquellen mit umgesetzter Massnahme (%)','Mitarbeitende mit geringer Lärmstörung (%)','Begehung und Befragung',75,16,600],
 ['Arbeitsplätze bei Schichtwechsel einstellen','ergonomie','quick_win','Logistik','Einstellpunkte markieren | Einstellung in Übergabe aufnehmen | Stichprobe durchführen','Schichten mit Einstellcheck (%)','Beobachtete Arbeitsplätze mit passender Einstellung (%)','Schichtcheck und Stichprobe',90,6],
 ['Führungsgespräche mit verbindlicher Rückmeldung einführen','fuehrung','team','Alle Branchen','Gesprächsrhythmus vereinbaren | Nächsten Schritt festhalten | Rückmeldungen nachhalten','Durchgeführte geplante Gespräche (%)','Mitarbeitende, die Rückmeldungen als hilfreich bewerten (%)','Terminübersicht und aggregierte Befragung',75,12],
 ['Entscheidungswege bei Überlastung klären','fuehrung','quick_win','Alle Branchen','Signale vereinbaren | Eskalationsweg kommunizieren | Zwei typische Situationen durchspielen','Teams mit kommuniziertem Ablauf (%)','Mitarbeitende, die den Eskalationsweg kennen (%)','Teamprotokoll und Befragung',90,7],
 ['Führung auf Schichtübergaben abstimmen','fuehrung','team','Schichtbetrieb','Übergabepunkte definieren | Offene Aufträge sichtbar machen | Rückmeldungen sammeln','Übergaben mit standardisiertem Ablauf (%)','Schichten ohne klärungsbedürftigen Übergabefehler (%)','Übergabeprotokoll',90,10],
 ['Geschäftsleitung überprüft strukturelle Belastungen quartalsweise','fuehrung','strukturell','Alle Branchen','Berichtsvorlage vereinbaren | Jahresrhythmus festlegen | Entscheide nachverfolgen','Durchgeführte Reviews (%)','Beschlossene strukturelle Anpassungen fristgerecht umgesetzt (%)','Geschäftsleitungsprotokoll',80,12],
 ['Neuen Mitarbeitenden eine Ansprechperson zuweisen','fuehrung','team','Bau','Begleitpersonen einteilen | Erstgespräch einplanen | Nach einem Monat auswerten','Eintritte mit zugewiesener Ansprechperson (%)','Neue Mitarbeitende mit klarer Orientierung (%)','Eintrittscheck und aggregierte Befragung',85,8],
 ['Kurze Übergaberunde zwischen Teams einführen','konflikte','quick_win','Logistik','Drei Übergabepunkte bestimmen | Kurzen fixen Termin testen | Wiederkehrende Reibung prüfen','Geplante Übergaben durchgeführt (%)','Übergaben ohne erkennbare Zuständigkeitslücke (%)','Übergabeprotokoll',85,5],
 ['Schnittstellen mit einer Zuständigkeitsmatrix klären','konflikte','strukturell','Büro','Überschneidungen sammeln | Zuständigkeiten zuordnen | Offene Fälle nach vier Wochen prüfen','Priorisierte Schnittstellen mit Zuständigkeit (%)','Befragte mit klarer Zuständigkeit bei Rückfragen (%)','Matrix und Befragung',80,16],
 ['Konfliktanlaufstelle und Meldeweg bekannt machen','konflikte','team','Alle Branchen','Rollen und Ablauf festlegen | Meldeweg kommunizieren | Bekanntheit erheben','Teams mit erfolgter Information (%)','Mitarbeitende, die eine Anlaufstelle kennen (%)','Kommunikationsliste und Befragung',85,10],
 ['Externe Teammediation mit Folgetermin','konflikte','extern','Alle Branchen','Mandat klären | Mediation durchführen | Vereinbarungen gemeinsam überprüfen','Vereinbarte Schritte fristgerecht umgesetzt (%)','Befragte mit verbesserter Zusammenarbeit (%)','Vereinbarung und aggregierte Befragung',75,8,1800],
 ['Zuständigkeiten bei Rückkehrgesprächen klären','allgemein','team','Alle Branchen','Rollen definieren | Termin und Gesprächsleitfaden vorbereiten | Prozess aggregiert prüfen','Geplante Gespräche fristgerecht durchgeführt (%)','Berechtigte Fälle mit gemeinsam vereinbartem Rückkehrplan (%)','Aggregierte HR-Prozessstatistik',85,10],
 ['Arbeitsaufgaben für stufenweise Rückkehr vorbereiten','allgemein','strukturell','Bau und Logistik','Anpassbare Aufgaben inventarisieren | Verantwortung zuweisen | Verfügbarkeit monatlich prüfen','Teams mit Liste anpassbarer Aufgaben (%)','Vereinbarte Arbeitsplatzanpassungen fristgerecht umgesetzt (%)','Aggregierte HR-Prozessstatistik',85,16],
 ['Externe Wiedereingliederungsberatung koordinieren','allgemein','extern','Alle Branchen','Beratungsweg festlegen | Zuständigkeiten und Einwilligungen klären | Prozess anonymisiert auswerten','Geplante Koordinationsschritte erledigt (%)','Vereinbarte Rückkehrschritte fristgerecht umgesetzt (%)','Aggregierte HR-Prozessstatistik',80,10,1500],
 ['Vertretungsrolle bei längeren Absenzen festlegen','allgemein','team','Alle Branchen','Kritische Aufgaben erfassen | Vertretung und Übergabe definieren | Belastung der Vertretung prüfen','Kritische Aufgaben mit Vertretung (%)','Vertretende mit als bewältigbar erlebter Zusatzlast (%)','Vertretungsliste und aggregierte Befragung',80,10],
 ['Zugang zu unabhängiger Beratung klar kommunizieren','privat','extern','Alle Branchen','Beratungsangebot prüfen | Vertraulichen Zugang dokumentieren | Bekanntheit erheben','Teams mit kommuniziertem Zugang (%)','Mitarbeitende, die das Angebot kennen (%)','Aggregierte Befragung',80,8,1200],
 ['Verlässliche Ansprechzeiten bei privaten Belastungen','privat','quick_win','Alle Branchen','Freiwilliges Angebot definieren | Zuständigkeit kommunizieren | Zugänglichkeit erheben','Teams mit kommuniziertem Angebot (%)','Mitarbeitende, die den Unterstützungsweg kennen (%)','Aggregierte Befragung',80,6],
];

export const additions: Measure[] = entries.map(([title,category,level,setting,action,delivery,outcome,source,target,hours,external = 0], index) => ({
  id: '19864915-2e5e-4cb1-9c44-' + String(index + 1).padStart(12, '0'),
  title, category, level, description: 'Praxisvorschlag für ' + setting + '. Voraussetzungen und Zuständigkeit im Team klären.',
  effort_responsibility: level === 'strukturell' ? 'HR / Bereichsleitung' : 'Teamleitung / HR',
  effort_time: hours + ' Std. intern', effort_cost: 'CHF ' + external + ' extern, Richtwert', success_metric: outcome,
  design: { setting, steps: action.split(' | '), delivery, outcome, source, target, hours, external, recurring: 0, interval: 'Monatlich', unit: '%' },
}));

export const categoryLabels: Record<string, string> = {
  arbeitslast: 'Arbeitslast', arbeitszeit: 'Arbeitszeit', ergonomie: 'Ergonomie',
  fuehrung: 'Führung', konflikte: 'Zusammenarbeit und Konflikte', allgemein: 'Wiedereingliederung und Organisation', privat: 'Unterstützung',
};
export const levelLabels: Record<string, string> = { quick_win: 'Quick Win', team: 'Team', strukturell: 'Strukturell', extern: 'Extern' };
