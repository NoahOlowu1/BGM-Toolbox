CREATE OR REPLACE FUNCTION public.feedback_aggregate()
RETURNS TABLE (category text, entry_count bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT f.category, count(*)
  FROM public.feedback_entries f
  WHERE public.current_role_name() IN ('hr', 'geschaeftsleitung')
  GROUP BY f.category;
$$;

CREATE OR REPLACE FUNCTION public.feedback_detailed()
RETURNS TABLE (id uuid, category text, message text, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
  SELECT f.id, f.category, f.message, f.created_at
  FROM public.feedback_entries f
  WHERE public.current_role_name() = 'hr'
  ORDER BY f.created_at DESC, f.id;
$$;

CREATE OR REPLACE FUNCTION public.pattern_suggestions()
RETURNS TABLE (
  source text,
  team text,
  priority integer,
  pattern text,
  detail text,
  suggested_measure_ids uuid[]
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $$
WITH threshold AS (
  SELECT greatest(5, min_group_size) AS n FROM public.settings WHERE id = 1
), streaks AS (
  SELECT u.team,
    count(DISTINCT a.user_id) FILTER (WHERE a.days <= 3) AS people_short,
    count(DISTINCT a.user_id) FILTER (WHERE a.days > 10) AS people_long,
    count(*) FILTER (WHERE a.days <= 3) AS short_count,
    count(*) FILTER (WHERE a.days > 10) AS long_count
  FROM public.absences a
  JOIN public.app_users u ON u.id = a.user_id
  WHERE a.start_date BETWEEN timezone('Europe/Zurich', now())::date - 60
    AND timezone('Europe/Zurich', now())::date
  GROUP BY u.team
), signals AS (
  SELECT 'absenz'::text AS source, st.team, 1 AS priority, 'kurz_absenzen'::text AS pattern,
    st.short_count || ' Kurzmeldungen innerhalb von 60 Tagen im Team ' || st.team || '. Arbeitsorganisation mit dem Team klären.' AS detail,
    ARRAY['arbeitslast', 'arbeitszeit'] AS categories
  FROM streaks st, threshold t
  WHERE st.people_short >= t.n
  UNION ALL
  SELECT 'absenz', st.team, 1, 'langzeit',
    st.long_count || ' Meldungen mit mehr als zehn Tagen innerhalb von 60 Tagen im Team ' || st.team || '. Rückkehrprozesse prüfen.',
    ARRAY['allgemein']
  FROM streaks st, threshold t
  WHERE st.people_long >= t.n
  UNION ALL
  SELECT 'feedback', NULL, 2, 'feedback_' || f.category,
    count(*) || ' Rückmeldungen in derselben Kategorie. Passende organisatorische Änderungen vergleichen.',
    CASE WHEN f.category = 'keine_angabe' THEN ARRAY['allgemein'] ELSE ARRAY[f.category] END
  FROM public.feedback_entries f
  WHERE f.category IN ('arbeitslast', 'arbeitszeit', 'ergonomie', 'fuehrung', 'konflikte', 'privat', 'keine_angabe')
    AND f.created_at >= now() - interval '90 days'
  GROUP BY f.category
)
SELECT s.source, s.team, s.priority, s.pattern, s.detail, ARRAY(
  SELECT m.id
  FROM public.measures m
  WHERE m.category = ANY(s.categories)
    AND m.id <> '76370000-0000-4000-8000-000000000014'
  ORDER BY CASE
    WHEN s.pattern = 'langzeit' AND m.category = 'allgemein' THEN 0
    WHEN m.level = 'strukturell' THEN 0
    WHEN m.level = 'team' THEN 1
    ELSE 2
  END, m.title
  LIMIT 3
)
FROM signals s
WHERE public.current_role_name() IN ('hr', 'geschaeftsleitung');
$$;

REVOKE ALL ON FUNCTION public.feedback_aggregate() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.feedback_detailed() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.pattern_suggestions() FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.feedback_aggregate() TO authenticated;
GRANT EXECUTE ON FUNCTION public.feedback_detailed() TO authenticated;
GRANT EXECUTE ON FUNCTION public.pattern_suggestions() TO authenticated;
