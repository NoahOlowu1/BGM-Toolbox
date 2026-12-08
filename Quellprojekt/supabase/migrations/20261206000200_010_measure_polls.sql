ALTER TABLE measure_reviews DROP CONSTRAINT measure_reviews_decision_check;
ALTER TABLE measure_reviews ADD CONSTRAINT measure_reviews_decision_check
  CHECK (decision IN ('','Weiterführen','Anpassen','Pausieren','Ausweiten','Abschliessen','Neu planen','Stoppen'));

-- Campaign invitations are private. Responses are recorded as counts only.
CREATE TABLE measure_polls (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id uuid NOT NULL REFERENCES measure_assignments(id) ON DELETE RESTRICT,
  review_id uuid UNIQUE REFERENCES measure_reviews(id) ON DELETE SET NULL,
  question text NOT NULL CHECK (char_length(btrim(question)) BETWEEN 8 AND 300),
  scope text NOT NULL CHECK (scope IN ('all','team')),
  send_on date NOT NULL,
  closes_on date NOT NULL CHECK (closes_on > send_on),
  target integer NOT NULL CHECK (target BETWEEN 0 AND 100),
  opened_at timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  counts integer[] NOT NULL DEFAULT '{0,0,0,0,0}'
);
CREATE INDEX measure_polls_plan ON measure_polls(assignment_id);
CREATE TABLE measure_poll_invites (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  poll_id uuid NOT NULL REFERENCES measure_polls(id) ON DELETE CASCADE,
  email text,
  sent_at timestamptz,
  used_at timestamptz,
  lease_until timestamptz NOT NULL DEFAULT '-infinity',
  attempts integer NOT NULL DEFAULT 0
);
CREATE INDEX measure_poll_queue ON measure_poll_invites(poll_id, lease_until) WHERE sent_at IS NULL;
ALTER TABLE measure_polls ENABLE ROW LEVEL SECURITY;
ALTER TABLE measure_poll_invites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON measure_polls, measure_poll_invites FROM PUBLIC, anon, authenticated;

CREATE FUNCTION create_measure_poll(p_plan uuid, p_review uuid, p_question text, p_scope text, p_send date, p_close date, p_target integer)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  owner_plan public.measure_assignments;
  due date;
  new_id uuid;
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR/BGM kann Befragungen planen.' USING ERRCODE = '42501'; END IF;
  SELECT * INTO owner_plan FROM measure_assignments WHERE id = p_plan FOR UPDATE;
  IF NOT FOUND OR owner_plan.status NOT IN ('laufend','zugewiesen') THEN RAISE EXCEPTION 'Eine laufende oder geplante Massnahme auswählen.'; END IF;
  SELECT due_on INTO due FROM measure_reviews WHERE id = p_review AND assignment_id = p_plan AND evaluated_at IS NULL FOR UPDATE;
  IF NOT FOUND OR p_close > due OR p_send >= p_close
    OR p_send < timezone('Europe/Zurich',now())::date THEN RAISE EXCEPTION 'Bitte einen künftigen Versandtermin und eine Frist bis zur Evaluation wählen.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM app_users u WHERE u.role = 'mitarbeitend'
      AND u.email IS NOT NULL AND btrim(u.email) LIKE '%_@_%._%' AND (p_scope = 'all' OR u.team = owner_plan.assigned_team)) THEN
    RAISE EXCEPTION 'Für diese Empfängergruppe sind keine E-Mail-Adressen hinterlegt.';
  END IF;
  INSERT INTO measure_polls (assignment_id,review_id,question,scope,send_on,closes_on,target)
  VALUES (p_plan,p_review,btrim(p_question),p_scope,p_send,p_close,p_target) RETURNING id INTO new_id;
  RETURN new_id;
END $$;

CREATE FUNCTION cancel_measure_poll(p_poll uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF current_role_name() IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR/BGM kann Befragungen ändern.' USING ERRCODE = '42501'; END IF;
  UPDATE measure_polls SET cancelled_at = now(), review_id = NULL WHERE id = p_poll AND opened_at IS NULL AND cancelled_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Der Versand hat bereits begonnen oder wurde schon abgesagt.'; END IF;
END $$;

CREATE FUNCTION measure_poll_summary(p_plan uuid)
RETURNS TABLE (id uuid, review_id uuid, question text, scope text, send_on date, closes_on date,
  target int, responses int, favorable int, score int, status text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT p.id,p.review_id,p.question,p.scope,p.send_on,p.closes_on,p.target,
    CASE WHEN n.total >= t.minimum AND timezone('Europe/Zurich',now())::date >= p.closes_on THEN n.total END,
    CASE WHEN n.total >= t.minimum AND timezone('Europe/Zurich',now())::date >= p.closes_on THEN p.counts[4]+p.counts[5] END,
    CASE WHEN n.total >= t.minimum AND timezone('Europe/Zurich',now())::date >= p.closes_on THEN round(100.0*(p.counts[4]+p.counts[5])/n.total)::int END,
    CASE WHEN p.cancelled_at IS NOT NULL THEN 'abgesagt'
         WHEN p.opened_at IS NULL AND p.review_id IS NULL THEN 'neu_planen'
         WHEN p.opened_at IS NULL AND timezone('Europe/Zurich',now())::date >= p.closes_on THEN 'nicht_versendet'
         WHEN p.opened_at IS NULL THEN 'geplant'
         WHEN timezone('Europe/Zurich',now())::date >= p.closes_on THEN 'abgeschlossen'
         WHEN EXISTS (SELECT 1 FROM measure_poll_invites i WHERE i.poll_id = p.id AND i.sent_at IS NULL AND i.attempts >= 4) THEN 'versand_pruefen'
         ELSE 'offen' END
  FROM measure_polls p CROSS JOIN LATERAL (SELECT sum(x)::int AS total FROM unnest(p.counts) x) n
  CROSS JOIN (SELECT greatest(5,min_group_size) AS minimum FROM settings WHERE id = 1) t
  WHERE p.assignment_id = p_plan AND current_role_name() IN ('hr','geschaeftsleitung')
  ORDER BY p.send_on DESC, p.created_at DESC;
$$;

CREATE FUNCTION read_measure_poll(p_token uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT p.question FROM measure_polls p JOIN measure_poll_invites i ON i.poll_id = p.id
  WHERE i.id = p_token AND i.used_at IS NULL AND p.opened_at IS NOT NULL
    AND p.cancelled_at IS NULL AND timezone('Europe/Zurich',now())::date < p.closes_on;
$$;

CREATE FUNCTION answer_measure_poll(p_token uuid, p_answer integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE chosen uuid;
BEGIN
  IF p_answer IS NULL OR p_answer NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'Antwort ungültig.'; END IF;
  UPDATE measure_poll_invites i SET used_at = now()
  FROM measure_polls p
  WHERE i.id = p_token AND i.poll_id = p.id AND i.used_at IS NULL
    AND p.opened_at IS NOT NULL AND p.cancelled_at IS NULL AND timezone('Europe/Zurich',now())::date < p.closes_on
  RETURNING p.id INTO chosen;
  IF chosen IS NULL THEN RAISE EXCEPTION 'Dieser Link ist ungültig, abgelaufen oder wurde bereits verwendet.'; END IF;
  UPDATE measure_polls SET counts[p_answer] = counts[p_answer] + 1 WHERE id = chosen;
END $$;

CREATE FUNCTION claim_measure_poll_mail()
RETURNS TABLE (invite uuid, recipient text, question text, closes_on date)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE campaign record;
BEGIN
  FOR campaign IN SELECT p.id,p.scope,a.assigned_team FROM measure_polls p
    JOIN measure_assignments a ON a.id = p.assignment_id
    JOIN measure_reviews r ON r.id = p.review_id
    WHERE p.opened_at IS NULL AND p.cancelled_at IS NULL AND r.evaluated_at IS NULL
      AND a.status IN ('zugewiesen','laufend')
      AND p.send_on <= timezone('Europe/Zurich',now())::date
      AND timezone('Europe/Zurich',now())::date < p.closes_on
    ORDER BY p.send_on LIMIT 25 FOR UPDATE OF p SKIP LOCKED
  LOOP
    INSERT INTO measure_poll_invites(poll_id,email)
    SELECT DISTINCT campaign.id,lower(btrim(u.email)) FROM app_users u
    WHERE u.role = 'mitarbeitend' AND u.email IS NOT NULL AND btrim(u.email) LIKE '%_@_%._%'
      AND (campaign.scope = 'all' OR u.team = campaign.assigned_team);
    IF FOUND THEN UPDATE measure_polls SET opened_at = now() WHERE id = campaign.id; END IF;
  END LOOP;
  UPDATE measure_poll_invites i SET email = NULL FROM measure_polls p
  WHERE p.id = i.poll_id AND i.email IS NOT NULL AND timezone('Europe/Zurich',now())::date >= p.closes_on;
  RETURN QUERY
    WITH batch AS (
      SELECT i.id FROM measure_poll_invites i JOIN measure_polls p ON p.id = i.poll_id
      JOIN measure_assignments a ON a.id = p.assignment_id JOIN measure_reviews r ON r.id = p.review_id
      WHERE a.status IN ('zugewiesen','laufend') AND r.evaluated_at IS NULL AND i.sent_at IS NULL AND i.email IS NOT NULL AND i.attempts < 4 AND i.lease_until < now()
        AND p.cancelled_at IS NULL AND timezone('Europe/Zurich',now())::date < p.closes_on
      ORDER BY p.send_on,i.id LIMIT 40 FOR UPDATE OF i SKIP LOCKED
    ), leased AS (
      UPDATE measure_poll_invites i SET attempts = i.attempts+1, lease_until = now()+interval '15 minutes'
      FROM batch b WHERE i.id = b.id RETURNING i.id,i.email,i.poll_id
    )
    SELECT i.id,i.email,p.question,p.closes_on FROM leased i JOIN measure_polls p ON p.id = i.poll_id;
END $$;

CREATE FUNCTION mark_measure_poll_mail(p_invite uuid,p_sent boolean)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  UPDATE measure_poll_invites
  SET sent_at = CASE WHEN p_sent THEN now() END,
      email = CASE WHEN p_sent THEN NULL ELSE email END
  WHERE id = p_invite AND sent_at IS NULL;
$$;

REVOKE EXECUTE ON FUNCTION create_measure_poll(uuid,uuid,text,text,date,date,int), cancel_measure_poll(uuid),
  measure_poll_summary(uuid), read_measure_poll(uuid), answer_measure_poll(uuid,int), claim_measure_poll_mail(), mark_measure_poll_mail(uuid,boolean)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION create_measure_poll(uuid,uuid,text,text,date,date,int), cancel_measure_poll(uuid), measure_poll_summary(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION read_measure_poll(uuid), answer_measure_poll(uuid,int) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION claim_measure_poll_mail(), mark_measure_poll_mail(uuid,boolean) TO service_role;


CREATE FUNCTION measure_poll_calendar()
RETURNS TABLE (id uuid, plan_id uuid, send_on date, question text, started boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT p.id,p.assignment_id,p.send_on,p.question,p.opened_at IS NOT NULL
  FROM measure_polls p JOIN measure_assignments a ON a.id = p.assignment_id
  WHERE current_role_name() IN ('hr','geschaeftsleitung') AND p.cancelled_at IS NULL
    AND (p.opened_at IS NOT NULL OR (p.review_id IS NOT NULL AND a.status IN ('laufend','zugewiesen')))
  ORDER BY p.send_on;
$$;
REVOKE EXECUTE ON FUNCTION measure_poll_calendar() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION measure_poll_calendar() TO authenticated;
