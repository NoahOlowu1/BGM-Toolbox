/*
# Musterhinweise mit Massnahmen-Vorschlaegen + Absenz-Statistik erweitert

1. Zweck
   - Neue Funktion pattern_suggestions(): kombiniert regelbasierte Musterhinweise
     aus den Absenzdaten UND dem anonymen Feedback-Kanal (inkl. Stichwort-Filter)
     und liefert zu jedem Muster passende Massnahmen-IDs aus der Bibliothek,
     damit das Dashboard klickbare Umsetzungsvorschlaege anzeigen kann.
   - absence_stats() liefert neu total_absence_count (Anzahl Absenz-Episoden).

2. Geaenderte Funktionen
   - absence_stats(): gedroppt und neu erstellt mit total_absence_count (bigint).
   - absence_patterns(): gedroppt (ersetzt durch pattern_suggestions()).
   - pattern_suggestions(): neu; Quelle 'absenz' (pro Team) und 'feedback'
     (pro Kategorie, nur wenn Total >= Mindestgroesse). suggested_measure_ids:
     bis zu 3 passende Massnahmen.

3. Sicherheit
   - Beide Funktionen SECURITY DEFINER, EXECUTE nur authenticated, anon entzogen.
   - Feedback-Auswertung weiterhin nur aggregiert + ab Mindestgroesse;
     nur haeufige Stichworte (nicht Beitraege) im Detail-Text.
*/

DROP FUNCTION IF EXISTS absence_patterns();
DROP FUNCTION IF EXISTS absence_stats();

CREATE OR REPLACE FUNCTION absence_stats()
RETURNS TABLE (
  team text,
  employee_count bigint,
  absence_days integer,
  total_absence_count bigint,
  short_term_count bigint,
  long_term_count bigint
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT
    t.team,
    count(DISTINCT t.id) AS employee_count,
    coalesce(sum(a.days), 0)::integer AS absence_days,
    count(DISTINCT a.id) AS total_absence_count,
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

CREATE OR REPLACE FUNCTION pattern_suggestions()
RETURNS TABLE (
  source text,
  team text,
  pattern text,
  detail text,
  suggested_measure_ids uuid[]
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
WITH per_team AS (
  SELECT
    u.team,
    count(*) FILTER (WHERE a.days <= 3 AND a.start_date >= current_date - 60) AS short_60d,
    count(*) FILTER (WHERE a.days > 10) AS long_total,
    coalesce(sum(a.days) FILTER (WHERE a.start_date >= current_date - 90), 0)::integer AS days_90d,
    (SELECT count(*) FROM app_users m WHERE m.team = u.team AND m.role = 'mitarbeitend') AS headcount
  FROM app_users u
  JOIN absences a ON a.user_id = u.id
  WHERE u.role = 'mitarbeitend'
  GROUP BY u.team
),
classified AS (
  SELECT
    team,
    CASE
      WHEN short_60d >= 4 THEN 'kurz_absenzen'
      WHEN long_total >= 2 THEN 'langzeit'
      WHEN days_90d > headcount * 6 THEN 'quote_hoch'
    END AS pattern,
    CASE
      WHEN short_60d >= 4 THEN
        'Häufung von Kurzabsenzen: ' || short_60d || ' Kurzmeldungen (max. 3 Tage) im Team ' || team || ' in den letzten 60 Tagen.'
      WHEN long_total >= 2 THEN
        'Mehrere Langzeitabsenzen: ' || long_total || ' Fälle mit mehr als 10 Tagen im Team ' || team || '. Wiedereingliederung prüfen.'
      WHEN days_90d > headcount * 6 THEN
        'Erhöhte Absenztage: ' || days_90d || ' Tage in 90 Tagen bei ' || headcount || ' Personen im Team ' || team || '.'
    END AS detail
  FROM per_team
),
absenz_rows AS (
  SELECT
    'absenz' AS source,
    c.team,
    c.pattern,
    c.detail,
    (SELECT array_agg(m.id) FROM (
       SELECT m2.id
       FROM measures m2
       WHERE (c.pattern = 'kurz_absenzen' AND m2.level IN ('quick_win', 'team'))
          OR (c.pattern = 'langzeit' AND m2.level IN ('extern', 'strukturell', 'team'))
          OR (c.pattern = 'quote_hoch' AND m2.level IN ('strukturell', 'team'))
       ORDER BY CASE m2.level WHEN 'quick_win' THEN 1 WHEN 'team' THEN 2 WHEN 'strukturell' THEN 3 ELSE 4 END, m2.title
       LIMIT 3
     ) m) AS suggested_measure_ids
  FROM classified c
  WHERE c.pattern IS NOT NULL
),
fb AS (
  SELECT
    f.category,
    count(*) AS cnt,
    (SELECT string_agg(DISTINCT k.keyword, ', ')
     FROM feedback_entries f2
     JOIN (VALUES
       ('arbeitslast', 'Pausen'), ('arbeitslast', 'Druck'), ('arbeitslast', 'Auftrag'), ('arbeitslast', 'Unterstützung'),
       ('arbeitszeit', 'Meeting'), ('arbeitszeit', 'Dienst'), ('arbeitszeit', 'Arbeitszeit'), ('arbeitszeit', 'Start'),
       ('fuehrung', 'Leitung'), ('fuehrung', 'Gespräch'), ('fuehrung', 'Rückmeldung'),
       ('ergonomie', 'Stuhl'), ('ergonomie', 'Bildschirm'), ('ergonomie', 'Arbeitsplatz'),
       ('konflikte', 'Konflikt'), ('konflikte', 'Reiberei'), ('konflikte', 'Übergabe'), ('konflikte', 'Streit'),
       ('privat', 'Familie'), ('privat', 'Privat'),
       ('keine_angabe', 'Team')
     ) AS k(category, keyword) ON k.category = f2.category
     WHERE f2.message ILIKE '%' || k.keyword || '%'
    ) AS keywords
  FROM feedback_entries f
  GROUP BY f.category
),
feedback_rows AS (
  SELECT
    'feedback' AS source,
    NULL::text AS team,
    'feedback_' || fb.category AS pattern,
    'Anonymer Feedback-Kanal: ' || fb.cnt || CASE WHEN fb.cnt = 1 THEN ' Beitrag' ELSE ' Beiträge' END
      || ' zur Kategorie ' ||
      CASE fb.category
        WHEN 'arbeitslast' THEN 'Arbeitslast'
        WHEN 'fuehrung' THEN 'Führung'
        WHEN 'ergonomie' THEN 'Ergonomie'
        WHEN 'konflikte' THEN 'Konflikte'
        WHEN 'arbeitszeit' THEN 'Arbeitszeit'
        WHEN 'privat' THEN 'Privates'
        ELSE 'Allgemein'
      END
      || COALESCE('. Häufige Stichworte: ' || fb.keywords, '') || '.' AS detail,
    (SELECT array_agg(m.id) FROM (
       SELECT m2.id
       FROM measures m2
       WHERE m2.category = fb.category AND m2.level IN ('quick_win', 'team')
       ORDER BY CASE m2.level WHEN 'quick_win' THEN 1 ELSE 2 END, m2.title
       LIMIT 3
     ) m) AS suggested_measure_ids
  FROM fb
  WHERE (SELECT min_group_size FROM settings WHERE id = 1) <= (SELECT count(*) FROM feedback_entries)
)
SELECT source, team, pattern, detail, suggested_measure_ids FROM absenz_rows
UNION ALL
SELECT source, team, pattern, detail, suggested_measure_ids FROM feedback_rows;
$$;

REVOKE EXECUTE ON FUNCTION absence_stats() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION absence_stats() TO authenticated;
REVOKE EXECUTE ON FUNCTION pattern_suggestions() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION pattern_suggestions() TO authenticated;
