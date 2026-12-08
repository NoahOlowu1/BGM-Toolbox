# BGM-Toolbox

HR und Geschäftsleitung öffnen den Massnahmen-Zeitplan im Dashboard. Der Zeitplan führt direkt zur Themenansicht. Dort laufen Abklärung, Entscheid, Umsetzung und Wirkungsmessung zusammen. Der aktuelle Ablauf für die Offline-Demo steht in der mitgelieferten START.txt.

Die Gastronomie-Bibliothek enthält 49 Vorlagen mit ausklappbaren Meilensteinen, abhakbaren Zwischenzielen und Quellen. Die mitgelieferte QUELLEN.md beschreibt die fachliche Grundlage.

## Lokal öffnen

Die Datei `BGM-Toolbox-starten.html` im ZIP öffnet eine eigenständige, offline nutzbare Demo ohne Installation. Sie arbeitet mit synthetischen Daten. Die Rolle ist umschaltbar, damit sich die unterschiedlichen Ansichten ausprobieren lassen. Die Demo speichert Änderungen im Browser und ist für Testdaten gedacht.

Für Arbeiten am Quellprojekt in einem Terminal mit Node.js 22.12+:

```sh
npm ci
npm run dev
```

Ohne konfigurierte Supabase-Variablen startet die Entwicklungsvorschau im Demo-Modus.

## Windows-Desktop-App

Die Desktop-App verwendet Tauri 2 und die vorhandene Vite-Oberfläche. Für die Entwicklung werden Node.js 22.12+, Rust mit Cargo und die Microsoft-C++-Buildtools benötigt. WebView2 wird unter Windows 10/11 verwendet.

```sh
npm ci
npm run desktop:dev
npm run desktop:build
```

Der Desktop-Build nutzt dieselben Supabase-Konfigurationen wie die Web-App. Die vorhandene Offline-Demo bleibt ein separater Testmodus; die Offline-Synchronisierung produktiver Supabase-Daten ist davon unabhängig und noch nicht eingerichtet.

## Signierte App-Updates

Tauri prüft Updates über GitHub Releases. Die erste updater-fähige Installation muss einmal manuell erfolgen; danach kann die App signierte Updates über «Updates» suchen und installieren. Der nächste Release ist `v0.3.0` und enthält die Benutzer- und Rollenverwaltung. Er ist als Update für die veröffentlichte Version `v0.2.0` vorgesehen.

Vor dem ersten Release:

1. In PowerShell lokal ein Schlüsselpaar erzeugen und ein starkes Passwort wählen:

   ```powershell
   New-Item -ItemType Directory -Force "$env:USERPROFILE\.tauri"
   npm exec -- tauri signer generate -w "$env:USERPROFILE\.tauri\bgm-toolbox.key"
   ```

   Nur den öffentlichen Schlüssel weitergeben; den privaten Schlüssel niemals committen oder teilen.
2. Den privaten Schlüssel und sein Passwort als GitHub-Actions-Secrets `TAURI_SIGNING_PRIVATE_KEY` und `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` hinterlegen. Nur den öffentlichen Schlüssel in `src-tauri/tauri.conf.json` unter `plugins.updater.pubkey` eintragen.
3. Die GitHub-Repository-Variablen `VITE_SUPABASE_URL` und `VITE_SUPABASE_ANON_KEY` einrichten. Der Release-Build bricht ab, wenn sie fehlen, damit nicht versehentlich die Demo statt des Online-Systems veröffentlicht wird.
4. Die Versionsnummern in `package.json`, `src-tauri/Cargo.toml` und `src-tauri/tauri.conf.json` gemeinsam erhöhen und einen passenden Tag `v<Version>` pushen. GitHub Actions erstellt einen Entwurf mit Installationsdatei und Update-Metadaten. Erst nach Prüfung den Entwurf veröffentlichen.

Updates sind mit dem vorhandenen `0.1.0`-Installer noch nicht möglich. Die Offline-Synchronisierung produktiver Daten ist ebenfalls noch nicht enthalten.

## Mit Supabase verbinden

1. Für einen ersten Online-Test ein getrenntes Supabase-Testprojekt verwenden. Die vorhandenen SQL-Migrationen in `supabase/migrations` in ihrer Zeitstempelreihenfolge anwenden. Auf bestehenden Instanzen mit Stand `025_restaurant_measures` zuerst ein Datenbank-Backup erstellen und danach die additive Migration `026_user_roles_permissions.sql` anwenden. Bestehende Daten bleiben in ihrem bisherigen Supabase-Projekt.
2. `.env.example` als `.env.local` kopieren und `VITE_SUPABASE_URL` sowie `VITE_SUPABASE_ANON_KEY` setzen. Für das Frontend ausschliesslich den öffentlichen Anon-/Publishable-Key verwenden.
3. Einmalig das bestehende Profil des gewünschten ersten Administrationskontos im SQL Editor hochstufen. Ersetzen Sie die Beispieladresse und kontrollieren Sie anschliessend, dass genau ein Profil aktualisiert wurde:

   ```sql
   UPDATE public.app_users
   SET role = 'admin', app_role_key = 'admin'
   WHERE lower(email) = lower('IHRE-ANMELDE-E-MAIL');
   ```

   Dieses Konto erhält Benutzer- und Rollenverwaltung, aber keinen HR-Datenzugriff. Soll es zusätzlich HR-Daten sehen, muss es ausdrücklich eine HR-Datenrolle erhalten. Der Rollenbereich der App unterstützt dafür getrennte Rollen. `position_title` und `department` beschreiben Stelle und Abteilung und ändern keine Berechtigungen.
4. Die Edge Function `user-admin` mit der Supabase CLI im Repository bereitstellen. Verknüpfen Sie die CLI vorher mit demselben Supabase-Projekt:

   ```sh
   supabase login
   supabase link --project-ref IHRE-PROJEKT-REFERENZ
   supabase functions deploy user-admin
   ```

   Die Funktion prüft das angemeldete Konto und legt Auth-Benutzer ausschliesslich serverseitig an. Der Service-Role-Key bleibt in der Supabase-Function-Umgebung und gehört niemals in `.env.local`, die App oder GitHub-Variablen. Einladungen werden in der Benutzerverwaltung der App angelegt; das einmalig angezeigte temporäre Passwort muss sicher übermittelt und bei der ersten Anmeldung geändert werden.
5. Mit `npm run dev` im Browser starten oder mit `npm run build` ein Deployment erstellen. Den Ordner `dist/` auf einem HTTPS-Webhost als Single-Page-App bereitstellen, mit einem Fallback auf `index.html` für `/feedback`. Login, Hostingregion, Rechte und Dateispeicher im Zielprojekt vor einem Pilot prüfen.

## Prüfungen für diese Version

Der lokale Browser-Ablauf und die SQL-Migrationen lassen sich mit Testdaten prüfen. Die vorhandene Bolt-/Supabase-Instanz wird durch dieses Archiv weder kontaktiert noch geändert. Vor einem produktiven Betrieb sind ein Test mit dem tatsächlichen Supabase-Setup und die geplante Datenschutzprüfung erforderlich.

Mit `npm run typecheck` lässt sich der TypeScript-Code prüfen. Für einen neuen Offline-Build die beiden VITE_SUPABASE-Variablen leer lassen, `npm run build` und danach `node scripts/standalone.mjs` ausführen. Das ergibt eine eigenständige HTML-Datei.

## Entwicklung bis Phase 2

Die folgenden Abschnitte dokumentieren frühere Versionen. Der aktuelle Einstieg führt über das Dashboard und die Themenansicht.

### Monatsagenda und Fragebögen im Portal

Migration `012_month_agenda` einspielen. Die App verwendet einen
Meilenstein pro Kalendermonat. Darin hat jede Massnahme höchstens ein
Traktandum: Abschluss, Teilziel des Monats oder Ausblick mit erstem
Teilziel für den nächsten Monat. Offene Abschlüsse aus dem Vormonat
werden einmalig vorgemerkt. Gespeicherte Evaluationsdaten bleiben im
Verlauf erhalten.

HR wählt in einem Traktandum eine Fragebogenvorlage, passt bei Bedarf
die Fragen an und markiert die gewünschten Mitarbeitenden. Sie öffnen
den zugewiesenen Fragebogen nach der Anmeldung im Portal. Die Auswertung
wird erst nach Fristende und ab der Mindestgruppengrösse freigegeben.
Die erste Frage dient als Wirkungsindikator. HR kann den Kennwert in
die Evaluation übernehmen.

Der frühere Mail-Dispatcher wird durch Migration 012 gesperrt. Falls
in einer bestehenden Installation ein Aufruf für diesen Dispatcher
eingerichtet wurde, kann der entsprechende Cron-Job entfernt werden.
Bereits versandte alte Links bleiben bis zu ihrer jeweiligen Frist nutzbar.

## Mitarbeitendenportal und HR-Fehlzeiten

Bei einem Upgrade von Dashboard Plus zuerst die Migration
`011_staff_portal` auf dem bisherigen Migrationsstand einspielen,
danach das neue Frontend bereitstellen. Der Demo-Rollenwechsel arbeitet
mit erfundenen Profilen. Im Online-Betrieb bestimmt das Profil in
`app_users` die Rolle.

- **HR** sieht die Personalliste mit Namen, Team und Personalnummer.
  Die Personalnummer (`app_users.personnel_no`) wird bei Bedarf in der
  Fehlzeitenansicht ergänzt und ist eindeutig. Die Personalliste zeigt
  alle vorhandenen Profile mit der Rolle `mitarbeitend`; die ZIP
  enthält keine reale Personalliste und erstellt keine Auth-Konten.
- **Fehlzeiten** werden von HR mit Beginn und Ende in Schweizer Ortszeit
  erfasst und korrigiert. Ausgefallene Arbeitsminuten sind optional und
  werden separat eingegeben. So werden bei mehrtägigen Ereignissen keine
  Pausen, Nächte oder freien Tage als Arbeitszeit angenommen. Ältere
  Einträge ohne Zeitangabe bleiben lesbar. Die bisherige Dashboardquote
  bleibt eine Schätzung auf Basis der Kalendertage der Absenzfälle.
- **Mitarbeitende** sehen nur ihre eigenen Fehlzeiten. Eine persönliche
  Beschwerde geht an HR, der Bearbeitungsstand bleibt für die meldende
  Person sichtbar. Der bisherige anonyme Feedback-Kanal ist davon
  getrennt.
- Im vereinfachten Zeitplan sehen Mitarbeitende laufende Massnahmen ihres
  Teams oder des Gesamtbetriebs. Für betriebsweite Massnahmen im
  HR-Zeitplan «Gesamtbetrieb» oder «Alle Bereiche» als Bereich verwenden.
  Der Endtermin ist der geplante Termin. Budgets, Evaluationen und
  interne Notizen gehören ausschliesslich in den bisherigen Zeitplan.

Die Datenbanktests sind lokal erfolgt. Vor einem Einsatz mit
betrieblichen Daten die Migration und alle Rollen in der eigenen
Testinstanz prüfen.

Im Evaluationsformular wählt HR für den nächsten Schritt eine Stelle oder
eine Person aus dem Mitarbeitendenverzeichnis aus. Die ausgewählte
Bezeichnung wird im Evaluationsverlauf gespeichert. Bestehende Einträge
mit frei erfassten Zuständigkeiten bleiben lesbar.

## Teilziele und Fragebogenübersicht

Migration `013_goals_and_survey_overview` einspielen. Alle 44
Katalogmassnahmen haben ein Hauptziel und fünf Teilziele. Bei einer
Monatsevaluation können mehrere erreichte Teilziele dokumentiert werden.
Prioritäten sind Empfehlungen. Voraussetzungen sperren nur die davon
abhängigen Schritte. «Abschliessen» ist nach Erreichen aller fünf
Teilziele möglich und aktualisiert den Massnahmenstatus. Bei früher
abgeschlossenen Massnahmen bleiben die Evaluationsprotokolle erhalten.
Ältere Freitextevaluierungen werden nicht automatisch als erreichte
Teilziele gezählt.

HR findet die im Portal bereitgestellten Befragungen unter «Fragebögen»
und kann aus einem Detail direkt in das verknüpfte Monatstraktandum
wechseln. Die Rücklaufzahl wird ab der Mindestgruppengrösse sichtbar.
Die Ergebnisse sind nach Fristende oder nach bestätigtem vorzeitigem
Beenden sichtbar, sofern die Mindestgruppengrösse erreicht ist.


## Laufzeitempfehlungen, Bedarfsanalyse und datierte Prüfungen

Bei einem Upgrade von Version 013 die Migration `014_adaptive_evaluation`
einspielen. Vorhandene Monatsplanungen und ihre Ergebnisse bleiben zugänglich.
Neue Planungen verwenden automatisch den datierten Rhythmus.

- Bei der Datumsauswahl steht für jede der 44 Massnahmen ein begründeter
  Richtwert von 2 bis 16 Wochen. «Dauer übernehmen» berechnet den geplanten
  Abschluss ab dem gewählten Start. Beide Daten lassen sich weiter anpassen.
- HR kann im Zeitplan eine eigenständige Bedarfsanalyse für einen Bereich
  starten oder eine konkrete Massnahme als Vorschlag einplanen. Vor der
  Umsetzung müssen Ausgangslage, Bedürfnisse und Entscheid am Bedarfstermin
  festgehalten werden. Gespräche, Beobachtung oder bestehende Kennzahlen
  können dafür eingesetzt werden. Bei Bedarf stellt HR einen Fragebogen
  im Portal gezielt bereit und übernimmt das zusammengefasste Ergebnis.
- Die Abschlussprüfung liegt am geplanten Enddatum. Zwischenprüfungen
  folgen alle 14 Tage ab Start, sofern bis zum Abschluss noch mindestens
  sieben Tage bleiben. Der Monat in der Agenda dient zur Navigation.
- Für mehrere Termine derselben Massnahme im gleichen Monat können separate
  Fragebögen bereitgestellt werden. Rückläufe sind unter «Fragebögen» einsehbar.
  Die Regel zur Mindestgruppengrösse gilt auch für Bedarfsfragebögen.


## Datenerhebung, Ausgangsmessung und laufende Fehlzeiten

Für eine bestehende Installation mit Migration 014 kommt
`015_data_collection` hinzu.

- **Handlungshinweise:** HR sieht in der Datenerhebung Empfehlungen aus
  aggregierten Absenzmustern und anonymem Feedback. «Bedarf mit Fragebogen
  klären» übernimmt Thema und gegebenenfalls Bereich in die Bedarfsanalyse.
  Daraus entsteht ein Prüftermin. HR stellt den passenden Fragebogen für
  ausgewählte Mitarbeitende im Portal bereit.
- **Ausgangsmessung:** Eine geplante Massnahme auswählen und den Ausgangswert
  aus vorhandenen Daten mit Indikator, Einheit, Datum und Quelle erfassen
  oder eine freiwillige Portalbefragung bereitstellen. Ihre Antwortfrist liegt
  vor dem Start. Nach Befragungsende stehen aggregierte Ergebnisse ab
  Mindestgruppengrösse zur Verfügung. «Als Ausgangswert übernehmen» speichert
  den Zustimmungsanteil der Hauptfrage und die Zahl der Antworten bei der
  Massnahme. Dieselbe Hauptfrage steht in späteren Evaluationen als Vorlage
  bereit. Bei gleicher Frage zeigt die Entscheidungskarte die Differenz in
  Prozentpunkten.
- **Laufende Fehlzeiten:** HR kann nur den Beginn erfassen. Offene Einträge
  erscheinen rot unter «Laufende Fehlzeiten». «Enddatum ergänzen» schliesst
  denselben Eintrag ab. In der 90-Tage-Auswertung zählen die bereits
  verstrichenen Kalendertage. Die Einordnung nach abgeschlossener Dauer
  erfolgt erst mit dem Enddatum. Historische Einträge ohne Uhrzeiten bleiben gültig.
- **Massnahmenbibliothek:** Jede der 44 Massnahmen nennt den Nutzen im
  Arbeitsalltag, die erwartete Wirkung und den zugehörigen Messindikator.


## Startfragebogen und Massnahmenablauf

Bei einem Upgrade von Migration 015 die Migration
`016_measure_start_workflow` einspielen.

- Eine geplante Massnahme im Zeitplan öffnen. Unter «Ablauf» stehen der
  aktuelle Schritt, die nächsten Termine und abgeschlossene Prüfungen.
  «Verlauf» bündelt Prüfungen, Messwerte und Änderungen. Aus einer Prüfung
  lässt sich die Massnahme direkt wieder öffnen.
- Unter «Start & Fragebögen» verwaltet HR den Bedarfsfragebogen und den
  getrennten Fragebogen zur Ausgangsmessung. HR wählt die Mitarbeitenden,
  beendet die Befragung und liest freigegebene, aggregierte Antworten
  direkt bei der Massnahme. Die Teilnahme bleibt freiwillig.
- Bei neu geplanten Massnahmen gehört der Bedarfsfragebogen verbindlich
  zur Startphase. Vor dem Bedarfsentscheid muss er abgeschlossen oder
  sein Wegfall begründet sein. Bei einer laufenden Befragung ist die
  Entscheidung erst nach Befragungsende möglich. Bestehende Planungen
  behalten ihren bisherigen Ablauf.
- Der Bedarfsentscheid erfasst getrennt das Empfinden der Mitarbeitenden,
  den betrieblichen Handlungsbedarf und die Machbarkeit. Für die Freigabe
  braucht es belegten Handlungsbedarf sowie gesicherte Ressourcen. Wenn ein
  Budgetrahmen eingetragen ist, müssen die geplanten Kosten darin liegen.
