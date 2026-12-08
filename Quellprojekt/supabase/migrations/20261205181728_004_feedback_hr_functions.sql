/*
# Feedback-Funktionen für HR-Einblick (mit Mindestgruppengrösse)

1. Neue Funktionen
   - feedback_total_count(): Anzahl Feedback-Beiträge (integer), für die
     Schwellwert-Prüfung im UI. Nur für HR/Admin ausführbar (interne Prüfung).
   - feedback_detailed_min_group(): Liefert die Beitragstexte NUR dann, wenn
     Total >= Mindestgruppengrösse (aus settings). Sonst leer. Nur HR/Admin.

2. Sicherheit
   - Beide Funktionen prüfen intern is_hr_or_admin() und geben im Verweigerungsfall
     NULL/leer zurück.
   - EXECUTE nur authenticated, anon entzogen.
   - Damit bleibt der anonyme Kanal geschützt: Einzelposts sind nie über die
     Data API lesbar, erst ab Schwellwert über diese Funktionen.
*/

CREATE OR REPLACE FUNCTION feedback_total_count()
RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT CASE WHEN is_hr_or_admin() THEN (SELECT count(*)::integer FROM feedback_entries) ELSE 0 END;
$$;

CREATE OR REPLACE FUNCTION feedback_detailed_min_group()
RETURNS TABLE (id uuid, category text, message text, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT f.id, f.category, f.message, f.created_at
  FROM feedback_entries f
  WHERE
    is_hr_or_admin()
    AND (
      SELECT min_group_size FROM settings WHERE id = 1
    ) <= (SELECT count(*) FROM feedback_entries)
  ORDER BY f.created_at DESC;
$$;

REVOKE EXECUTE ON FUNCTION feedback_total_count() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION feedback_detailed_min_group() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION feedback_total_count() TO authenticated;
GRANT EXECUTE ON FUNCTION feedback_detailed_min_group() TO authenticated;
