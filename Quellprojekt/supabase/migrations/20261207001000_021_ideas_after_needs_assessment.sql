-- Open the solution survey after a confirmed needs assessment, during planning.
CREATE OR REPLACE FUNCTION public.measure_ideas(p_action text,p jsonb DEFAULT '{}'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public,pg_temp AS $$
DECLARE
  role_name text:=public.current_role_name();
  day date:=timezone('Europe/Zurich',now())::date;
  row public.measure_idea_surveys;
  result jsonb;
  texts text[];
  participants uuid[];
  threshold integer:=greatest(5,(SELECT min_group_size FROM public.settings WHERE id=1));
BEGIN
  IF p_action IN ('summary','publish','close') THEN
    IF role_name IS DISTINCT FROM 'hr' THEN RAISE EXCEPTION 'Nur HR kann diese Fragebögen verwalten.' USING ERRCODE='42501'; END IF;
  ELSIF p_action IN ('inbox','answer') THEN
    IF role_name IS DISTINCT FROM 'mitarbeitend' THEN RAISE EXCEPTION 'Teilnahme nur für eingeladene Mitarbeitende.' USING ERRCODE='42501'; END IF;
  ELSE
    RAISE EXCEPTION 'Unbekannte Aktion.';
  END IF;

  CASE p_action
  WHEN 'publish' THEN
    PERFORM 1 FROM public.measure_assignments a
      WHERE a.id=(p->>'plan')::uuid
      AND (a.status='laufend' OR (a.status='zugewiesen' AND public.measure_need_confirmed(a.id,a.needs_on)))
      AND a.measure_id<>'76370000-0000-4000-8000-000000000014' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Bestätige zuerst den betrieblichen Bedarf.'; END IF;
    SELECT array_agg(btrim(value) ORDER BY ordinal) INTO texts
      FROM jsonb_array_elements_text(p->'questions') WITH ORDINALITY AS q(value,ordinal);
    SELECT array_agg(DISTINCT value::uuid) INTO participants FROM jsonb_array_elements_text(p->'people');
    IF coalesce(cardinality(participants),0)<threshold OR EXISTS(
      SELECT 1 FROM unnest(participants) id WHERE NOT EXISTS(
        SELECT 1 FROM public.app_users u WHERE u.id=id AND u.role='mitarbeitend')
    ) THEN RAISE EXCEPTION 'Bitte genügend gültige Mitarbeitende für die Mindestgrösse auswählen (%).',threshold; END IF;
    IF coalesce(cardinality(texts),0)<>2 OR EXISTS(SELECT 1 FROM unnest(texts) q WHERE q IS NULL OR char_length(q) NOT BETWEEN 5 AND 250)
      OR nullif(btrim(p->>'title'),'') IS NULL OR length(p->>'title')>240
      OR (p->>'deadline')::date IS NULL OR (p->>'deadline')::date<day
    THEN RAISE EXCEPTION 'Bitte Titel, zwei gültige Fragen und eine zukünftige Antwortfrist angeben.'; END IF;
    INSERT INTO public.measure_idea_surveys(plan,title,deadline,questions)
      VALUES((p->>'plan')::uuid,btrim(p->>'title'),(p->>'deadline')::date,texts) RETURNING * INTO row;
    INSERT INTO public.measure_idea_invites(survey,person) SELECT row.id,id FROM unnest(participants) id;
    RETURN to_jsonb(row.id);
  WHEN 'summary' THEN
    SELECT * INTO row FROM public.measure_idea_surveys WHERE plan=(p->>'plan')::uuid;
    IF NOT FOUND THEN RETURN NULL; END IF;
    row.closed:=row.closed OR row.deadline<day;
    IF row.closed THEN
      SELECT jsonb_agg(r.answers ORDER BY r.answers) INTO result FROM public.measure_idea_responses r
        WHERE r.survey=row.id HAVING count(*)>=threshold;
    END IF;
    RETURN to_jsonb(row)||jsonb_build_object('invited',(SELECT count(*) FROM public.measure_idea_invites WHERE survey=row.id),'answers',result);
  WHEN 'close' THEN
    UPDATE public.measure_idea_surveys SET closed=true WHERE id=(p->>'id')::uuid;
    RETURN NULL;
  WHEN 'inbox' THEN
    RETURN coalesce((SELECT jsonb_agg(to_jsonb(s)-'closed' ORDER BY s.deadline)
      FROM public.measure_idea_surveys s JOIN public.measure_idea_invites i ON i.survey=s.id
      WHERE i.person=auth.uid() AND NOT i.answered AND NOT s.closed AND s.deadline>=day),'[]'::jsonb);
  WHEN 'answer' THEN
    SELECT * INTO row FROM public.measure_idea_surveys WHERE id=(p->>'id')::uuid FOR UPDATE;
    IF NOT FOUND OR row.closed OR row.deadline<day THEN RAISE EXCEPTION 'Die Befragung ist beendet.'; END IF;
    SELECT array_agg(btrim(value) ORDER BY ordinal) INTO texts
      FROM jsonb_array_elements_text(p->'values') WITH ORDINALITY AS a(value,ordinal);
    IF coalesce(cardinality(texts),0)<>cardinality(row.questions)
      OR EXISTS(SELECT 1 FROM unnest(texts) a WHERE a IS NULL OR char_length(a)>800)
      OR NOT EXISTS(SELECT 1 FROM unnest(texts) a WHERE a<>'')
    THEN RAISE EXCEPTION 'Bitte mindestens eine Frage beantworten. Pro Antwort sind 800 Zeichen möglich.'; END IF;
    UPDATE public.measure_idea_invites SET answered=true WHERE survey=row.id AND person=auth.uid() AND NOT answered;
    IF NOT FOUND THEN RAISE EXCEPTION 'Diese Einladung ist nicht mehr offen.'; END IF;
    INSERT INTO public.measure_idea_responses(survey,answers) VALUES(row.id,texts);
    RETURN NULL;
  END CASE;
END $$;
