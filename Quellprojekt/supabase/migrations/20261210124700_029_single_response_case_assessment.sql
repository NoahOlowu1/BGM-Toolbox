-- Rewrite the deployed case RPC so only the initial clarify survey uses one response.
DO $migration$
DECLARE
  function_definition text;
  updated_definition text;
BEGIN
  SELECT pg_get_functiondef('public.bgm_case(text,jsonb)'::regprocedure)
    INTO function_definition;

  updated_definition := regexp_replace(
    function_definition,
    't\.survey_id[[:space:]]*=[[:space:]]*base\.id[[:space:]]+AND[[:space:]]*t\.responses[[:space:]]*>=[[:space:]]*minimum',
    't.survey_id=base.id AND t.responses >= CASE WHEN base.kind = ''clarify'' THEN 1 ELSE minimum END',
    'g'
  );

  updated_definition := regexp_replace(
    updated_definition,
    't.responses[[:space:]]*>=[[:space:]]*minimum',
    't.responses >= CASE WHEN f.kind = ''clarify'' THEN 1 ELSE minimum END',
    'g'
  );

  IF updated_definition = function_definition
    OR updated_definition ~ 't.responses[[:space:]]*>=[[:space:]]*minimum' THEN
    RAISE EXCEPTION 'Could not update all response thresholds in public.bgm_case';
  END IF;

  EXECUTE updated_definition;
END;
$migration$;
