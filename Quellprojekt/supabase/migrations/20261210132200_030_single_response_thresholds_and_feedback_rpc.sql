ALTER TABLE public.settings
  ALTER COLUMN min_group_size SET DEFAULT 1,
  DROP CONSTRAINT IF EXISTS settings_min_group_size_check;

UPDATE public.settings SET min_group_size = 1 WHERE id = 1;

ALTER TABLE public.settings
  ADD CONSTRAINT settings_min_group_size_check CHECK (min_group_size >= 1);

DO $migration$
DECLARE
  routine record;
  function_definition text;
  updated_definition text;
BEGIN
  FOR routine IN
    SELECT p.oid
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.prokind = 'f'
  LOOP
    function_definition := pg_get_functiondef(routine.oid);
    updated_definition := regexp_replace(
      function_definition,
      'greatest[[:space:]]*\([[:space:]]*5[[:space:]]*,',
      'greatest(1,',
      'gi'
    );
    IF updated_definition <> function_definition THEN
      EXECUTE updated_definition;
    END IF;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
      AND p.prosrc ~* 'greatest[[:space:]]*\([[:space:]]*5[[:space:]]*,'
  ) THEN
    RAISE EXCEPTION 'A public function still enforces a five-response floor';
  END IF;
END;
$migration$;

CREATE OR REPLACE FUNCTION public.feedback_detailed()
RETURNS TABLE (id uuid, category text, message text, created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
  SELECT f.id, f.category, f.message, f.created_at
  FROM public.feedback_entries f
  WHERE public.current_role_name() = 'hr'
  ORDER BY f.created_at DESC, f.id;
$function$;

REVOKE ALL ON FUNCTION public.feedback_detailed() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.feedback_detailed() TO authenticated;

NOTIFY pgrst, 'reload schema';
