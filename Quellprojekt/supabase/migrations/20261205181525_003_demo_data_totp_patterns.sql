-- Legacy helper schema. Synthetic data are supplied in the offline demo.
-- ================= totp_secrets =================
CREATE TABLE IF NOT EXISTS totp_secrets (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  secret text NOT NULL,
  confirmed boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE totp_secrets ENABLE ROW LEVEL SECURITY;

-- bewusst KEINE Policies und KEINE Grants: nur die Edge Function (service_role) liest/schreibt.

-- ================= Mustererkennung =================
CREATE OR REPLACE FUNCTION absence_patterns()
RETURNS TABLE (
  team text,
  pattern text,
  detail text
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  WITH per_team AS (
    SELECT
      u.team,
      count(*) FILTER (WHERE a.days <= 3 AND a.start_date >= current_date - 60) AS short_60d,
      count(*) FILTER (WHERE a.days > 10) AS long_total,
      coalesce(sum(a.days) FILTER (WHERE a.start_date >= current_date - 90), 0) AS days_90d,
      (SELECT count(*) FROM app_users m WHERE m.team = u.team AND m.role = 'mitarbeitend') AS headcount
    FROM app_users u
    JOIN absences a ON a.user_id = u.id
    WHERE u.role = 'mitarbeitend'
    GROUP BY u.team
  )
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
        'Mehrere Langzeitabsenzen: ' || long_total || ' Fälle mit mehr als 10 Tagen im Team ' || team || '. Wiedereingliederungs-Case prüfen.'
      WHEN days_90d > headcount * 6 THEN
        'Erhöhte Absenztage: ' || days_90d || ' Tage in 90 Tagen bei ' || headcount || ' Personen im Team ' || team || '.'
    END AS detail
  FROM per_team
  WHERE short_60d >= 4 OR long_total >= 2 OR days_90d > headcount * 6;
$$;

REVOKE EXECUTE ON FUNCTION absence_patterns() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION absence_patterns() TO authenticated;

