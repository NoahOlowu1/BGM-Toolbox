/*
# Aggregierte Auswertung + Massnahmen-Bibliothek (Seed)

1. Zweck
   - SECURITY DEFINER Funktionen für aggregierte, datenschutzkonforme Auswertung
     (Mindestgruppengrösse) und HR-Auswertung der Absenzen.
   - Kuratierte Massnahmen-Bibliothek (MVP-Startumfang: 12 Beispiele, ausbaubar auf 30-50).

2. Neue Funktionen
   - feedback_aggregate(): Kategorie-Verteilung des anonymen Kanals, nur wenn
     Total >= Mindestgruppengrösse.
   - survey_aggregate(): Belastungs-Fragebogen aggregiert nach Kategorie, nur wenn
     Total >= Mindestgruppengrösse.
   - absence_stats(): Absenztage, Kurz-/Langzeit-Fälle pro Team, 90-Tage-Fenster (HR/Admin).
   - set_user_role(uuid, text): Admin-only Rollenänderung.
   - log_audit(text, text, text): Audit-Log-Eintrag, Akteur aus auth.uid().

3. Daten
   - measures: 12 kuratierte Massnahmen über alle 4 Eskalationsstufen.

4. Sicherheit
   - EXECUTE nur für authenticated, anon entzogen.
   - set_user_role prüft intern, dass Aufrufer Admin ist.
*/

-- ================= Aggregate-Funktionen =================

CREATE OR REPLACE FUNCTION feedback_aggregate()
RETURNS TABLE (category text, entry_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT f.category, count(*) AS entry_count
  FROM feedback_entries f
  WHERE (
    SELECT min_group_size FROM settings WHERE id = 1
  ) <= (SELECT count(*) FROM feedback_entries)
  GROUP BY f.category
  ORDER BY entry_count DESC;
$$;

CREATE OR REPLACE FUNCTION survey_aggregate()
RETURNS TABLE (category text, response_count bigint, avg_stress numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT w.category, count(*) AS response_count, round(avg(w.stress_level), 2) AS avg_stress
  FROM workload_surveys w
  WHERE (
    SELECT min_group_size FROM settings WHERE id = 1
  ) <= (SELECT count(*) FROM workload_surveys)
  GROUP BY w.category
  ORDER BY response_count DESC;
$$;

CREATE OR REPLACE FUNCTION absence_stats()
RETURNS TABLE (
  team text,
  employee_count bigint,
  absence_days integer,
  short_term_count bigint,
  long_term_count bigint
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT
    t.team,
    count(DISTINCT t.id) AS employee_count,
    coalesce(sum(a.days), 0)::integer AS absence_days,
    count(DISTINCT a.id) FILTER (WHERE a.days <= 3) AS short_term_count,
    count(DISTINCT a.id) FILTER (WHERE a.days > 10) AS long_term_count
  FROM app_users t
  LEFT JOIN absences a
    ON a.user_id = t.id
    AND a.start_date >= (current_date - interval '90 days')
  WHERE t.role = 'mitarbeitend'
  GROUP BY t.team
  ORDER BY t.team;
$$;

-- ================= Admin/HR-Aktionen =================

CREATE OR REPLACE FUNCTION set_user_role(p_user uuid, p_role text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM app_users WHERE id = auth.uid() AND role = 'admin') THEN
    RAISE EXCEPTION 'Nicht autorisiert';
  END IF;
  IF p_role NOT IN ('mitarbeitend', 'hr', 'fuehrung', 'admin') THEN
    RAISE EXCEPTION 'Ungültige Rolle';
  END IF;
  UPDATE app_users SET role = p_role WHERE id = p_user;
END;
$$;

CREATE OR REPLACE FUNCTION log_audit(p_action text, p_target text DEFAULT NULL, p_detail text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Nicht eingeloggt';
  END IF;
  INSERT INTO audit_log (actor, action, target, detail)
  VALUES (auth.uid(), p_action, p_target, p_detail);
END;
$$;

REVOKE EXECUTE ON FUNCTION feedback_aggregate() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION survey_aggregate() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION absence_stats() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION set_user_role(uuid, text) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION log_audit(text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION feedback_aggregate() TO authenticated;
GRANT EXECUTE ON FUNCTION survey_aggregate() TO authenticated;
GRANT EXECUTE ON FUNCTION absence_stats() TO authenticated;
GRANT EXECUTE ON FUNCTION set_user_role(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION log_audit(text, text, text) TO authenticated;

-- ================= Massnahmen-Bibliothek (Seed) =================

INSERT INTO measures (title, description, level, category, effort_time, effort_cost, effort_responsibility, success_metric) VALUES
('Kurz-Pausen-Check im Team', 'Verbindliche 10-Minuten-Pausen am Vormittag einführen. Team einigt sich im Weekly darauf, HR hakt einmal im Monat nach.', 'quick_win', 'arbeitslast', '2 Std./Monat', 'keine', 'Teamleitung', 'Pausen-Befragung nach 4 Wochen'),
('Bildschirmarbeitsplatz-Check', 'Selbsttest mit Ergonomie-Checkliste (Bildschirmhöhe, Stuhl, Beleuchtung) – 15 Minuten pro Person, Anleitung liegt bei.', 'quick_win', 'ergonomie', '15 Min./Person', 'keine', 'Jede Person', 'Anzahl abgeschlossener Checklisten'),
('Meetingfreie Fokuszeit', 'Täglich 2 Stunden ohne interne Meetings (z. B. 9-11 Uhr). Kalender-Regel wird auf Organisationsebene gesetzt.', 'quick_win', 'arbeitszeit', '1 Std. Einrichtung', 'keine', 'HR / Office Management', 'Anzahl Meetings in Fokuszeit'),
('Konflikt-Besprechung mit Moderation', 'Bei anhaltendem Konflikt im Team eine moderierte Session mit neutraler Moderation durchführen.', 'team', 'konflikte', 'Halber Tag', 'CHF 1''500-3''000', 'HR + Teamleitung', 'Team-Klima-Befragung nach 8 Wochen'),
('Team-Workshop Arbeitsbelastung', 'Halbtägiger Workshop: Team sammelt Belastungsfaktoren und definiert 2-3 eigene Massnahmen mit Verantwortlichkeit.', 'team', 'arbeitslast', 'Halber Tag + 2 Std. Prep', 'CHF 800-2''000', 'Teamleitung', 'Umgesetzte Eigenmassnahmen nach 12 Wochen'),
('Ergonomie-Tag', 'Halber Tag mit praktischen Übungen (Rücken, Augen, Bewegung) plus individuelle Platzkorrektur durch Fachperson.', 'team', 'ergonomie', 'Halber Tag', 'CHF 1''200-2''500', 'HR', 'Anzahl umgesetzter Platzkorrekturen'),
('Führungskräfte-Coaching', '4-6 Einzelcoachings für Führungskräfte mit Fokus auf Mitarbeitenden-Gespräche, Konfliktlösung und Ressourcen-Verteilung.', 'strukturell', 'fuehrung', '6 Std. über 3 Monate', 'CHF 4''000-8''000', 'Geschäftsleitung', 'Feedback der Mitarbeitenden vor/nach'),
('Arbeitszeit-Modelle prüfen', 'Analyse der bisherigen Arbeitszeiten und Einführung flexibler Modelle (Gleitzeit, verkürzte Freitage nach Belastungsspitzen).', 'strukturell', 'arbeitszeit', 'Projekt über 2-3 Monate', 'intern', 'HR + Geschäftsleitung', 'Absenzquote im Vergleichszeitraum'),
('Rollen- und Zuständigkeits-Clearing', 'Workshop-Serie zur Klärung von Überschneidungen und Leerstellen in Verantwortlichkeiten – häufige Ursache für Dauerbelastung.', 'strukturell', 'arbeitslast', '3 Halbtagssessions', 'intern + Moderation', 'Geschäftsleitung', 'Anzahl offener Zuständigkeiten nach Serie'),
('Case-Management Einzelhilfe', 'Individuelle Fallführung für Personen mit langer Absenz: Rückkehrplan in Etappen, regelmässiger Kontakt, Arbeitsanpassung.', 'extern', 'privat', 'Laufend, fallbezogen', 'CHF 100-180/Std.', 'Externes Case Management + HR', 'Wiedereingliederung nach Plan'),
('Betriebsärztliche Beratung', 'Einbindung einer Fachstelle für arbeitsmedizinische Beratung bei anhaltenden Belastungen oder Wiedereingliederung.', 'extern', 'allgemein', 'Nach Bedarf', 'CHF 300-600/Tag', 'HR', 'Anzahl umgesetzter Empfehlungen'),
('Psychotherapie-Sprechstunde als Benefit', 'Kurzfristige, kostenlose Erstgespräche bei einem externen Partner – niederschwellig, vertraulich, auf Wunsch anonym.', 'extern', 'privat', 'Laufend', 'CHF 50-90/Person/Jahr', 'HR', 'Inanspruchnahme (aggregiert)');
