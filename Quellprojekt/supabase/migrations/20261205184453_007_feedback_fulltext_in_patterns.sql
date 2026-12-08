/*
# Volle Feedback-Texte in den Muster-Bundles (Stichwort-Sortierung nur intern)

1. Zweck
   - pattern_suggestions(): neu mit Spalte feedback_messages (text[]).
     Pro Feedback-Thema werden die VOLLTEXT-Beitraege geliefert (fuer den
     Anzeige-Slot im Dashboard), sortiert nach Relevanz: Beitraege mit
     Stichwort-Treffern zuerst, dann nach Datum abwaerts.
   - Die Stichwort-Erkennung bleibt intern (Sortierkriterium) und wird
     NICHT mehr im Detail-Text angezeigt.

2. Geaenderte Funktionen
   - pattern_suggestions(): gedroppt und neu erstellt
     * detail: ohne "Haeufige Stichworte"-Teil
     * feedback_messages: Volltexte pro Bundle (NULL bei Absenz-Mustern)

3. Sicherheit
   - Unveraendert: SECURITY DEFINER, EXECUTE nur authenticated, anon entzogen.
   - Feedback-Volltexte nur ab Mindestgruppengroesse (weiterhin kein
     Personenbezug, keine Join-Keys).
*/

DROP FUNCTION IF EXISTS pattern_suggestions();

CREATE OR REPLACE FUNCTION pattern_suggestions()
RETURNS TABLE (
  source text,
  team text,
  priority integer,
  pattern text,
  detail text,
  suggested_measure_ids uuid[],
  feedback_messages text[]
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
    (CASE c.pattern WHEN 'quote_hoch' THEN 2 ELSE 1 END) AS priority,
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
     ) m) AS suggested_measure_ids,
    NULL::text[] AS feedback_messages
  FROM classified c
  WHERE c.pattern IS NOT NULL
),
fb_tagged AS (
  SELECT
    f.id,
    f.message,
    f.created_at,
    f.category,
    CASE
      WHEN f.category IN ('arbeitslast', 'arbeitszeit') THEN 'arbeitsorganisation'
      WHEN f.category IN ('fuehrung', 'konflikte') THEN 'zusammenarbeit'
      WHEN f.category = 'ergonomie' THEN 'arbeitsplatz'
      ELSE 'persoenlich'
    END AS thema
  FROM feedback_entries f
),
fb_msg AS (
  SELECT
    t.id,
    t.message,
    t.created_at,
    t.thema,
    (SELECT count(*)
     FROM (VALUES
       ('arbeitslast', 'Pausen'), ('arbeitslast', 'Druck'), ('arbeitslast', 'Auftrag'), ('arbeitslast', 'Unterstützung'),
       ('arbeitszeit', 'Meeting'), ('arbeitszeit', 'Dienst'), ('arbeitszeit', 'Arbeitszeit'), ('arbeitszeit', 'Start'),
       ('fuehrung', 'Leitung'), ('fuehrung', 'Gespräch'), ('fuehrung', 'Rückmeldung'),
       ('ergonomie', 'Stuhl'), ('ergonomie', 'Bildschirm'), ('ergonomie', 'Arbeitsplatz'),
       ('konflikte', 'Konflikt'), ('konflikte', 'Reiberei'), ('konflikte', 'Übergabe'), ('konflikte', 'Streit'),
       ('privat', 'Familie'), ('privat', 'Privat'),
       ('keine_angabe', 'Team')
     ) AS k(category, keyword)
     WHERE EXISTS (
       SELECT 1 FROM fb_tagged t2 WHERE t2.id = t.id AND t2.category = k.category
     )
     AND t.message ILIKE '%' || k.keyword || '%'
    ) AS kw_hits
  FROM fb_tagged t
),
fb_bundled AS (
  SELECT
    thema,
    count(*) AS cnt,
    count(*) FILTER (WHERE category = 'arbeitslast') AS n_arbeitslast,
    count(*) FILTER (WHERE category = 'arbeitszeit') AS n_arbeitszeit,
    count(*) FILTER (WHERE category = 'fuehrung') AS n_fuehrung,
    count(*) FILTER (WHERE category = 'konflikte') AS n_konflikte,
    count(*) FILTER (WHERE category = 'ergonomie') AS n_ergonomie,
    count(*) FILTER (WHERE category = 'privat') AS n_privat,
    count(*) FILTER (WHERE category = 'keine_angabe') AS n_keine_angabe
  FROM fb_tagged
  GROUP BY thema
),
thema_meta(thema, thema_label, cats) AS (
  VALUES
    ('arbeitsorganisation', 'Arbeitsorganisation', ARRAY['arbeitslast', 'arbeitszeit']),
    ('zusammenarbeit', 'Führung & Zusammenarbeit', ARRAY['fuehrung', 'konflikte']),
    ('arbeitsplatz', 'Arbeitsplatz & Ergonomie', ARRAY['ergonomie']),
    ('persoenlich', 'Persönliches & Allgemein', ARRAY['privat', 'keine_angabe'])
),
feedback_rows AS (
  SELECT
    'feedback'::text AS source,
    NULL::text AS team,
    (CASE WHEN fb.cnt >= 8 THEN 2 ELSE 3 END) AS priority,
    'feedback_' || fb.thema AS pattern,
    'Anonymer Feedback-Kanal · Thema ' || tm.thema_label || ': ' || fb.cnt ||
      CASE WHEN fb.cnt = 1 THEN ' Beitrag' ELSE ' Beiträge' END ||
      ' (' || concat_ws(', ',
        CASE WHEN fb.n_arbeitslast > 0 THEN 'Arbeitslast ' || fb.n_arbeitslast END,
        CASE WHEN fb.n_arbeitszeit > 0 THEN 'Arbeitszeit ' || fb.n_arbeitszeit END,
        CASE WHEN fb.n_fuehrung > 0 THEN 'Führung ' || fb.n_fuehrung END,
        CASE WHEN fb.n_konflikte > 0 THEN 'Konflikte ' || fb.n_konflikte END,
        CASE WHEN fb.n_ergonomie > 0 THEN 'Ergonomie ' || fb.n_ergonomie END,
        CASE WHEN fb.n_privat > 0 THEN 'Privates ' || fb.n_privat END,
        CASE WHEN fb.n_keine_angabe > 0 THEN 'Allgemein ' || fb.n_keine_angabe END
      ) || ').' AS detail,
    (SELECT array_agg(m.id) FROM (
       SELECT m2.id
       FROM measures m2
       WHERE m2.category = ANY(tm.cats) OR m2.category = 'allgemein'
       ORDER BY CASE m2.level WHEN 'quick_win' THEN 1 WHEN 'team' THEN 2 WHEN 'strukturell' THEN 3 ELSE 4 END, m2.title
       LIMIT 3
     ) m) AS suggested_measure_ids,
    (SELECT array_agg(fm.message ORDER BY fm.kw_hits DESC, fm.created_at DESC)
     FROM fb_msg fm
     WHERE fm.thema = fb.thema
    ) AS feedback_messages
  FROM fb_bundled fb
  JOIN thema_meta tm ON tm.thema = fb.thema
  WHERE (SELECT min_group_size FROM settings WHERE id = 1) <= (SELECT count(*) FROM feedback_entries)
)
SELECT source, team, priority, pattern, detail, suggested_measure_ids, feedback_messages FROM absenz_rows
UNION ALL
SELECT source, team, priority, pattern, detail, suggested_measure_ids, feedback_messages FROM feedback_rows;
$$;

REVOKE EXECUTE ON FUNCTION pattern_suggestions() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION pattern_suggestions() TO authenticated;
