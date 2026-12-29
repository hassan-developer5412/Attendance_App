-- Server-Driven Sync Cursors: server-maintained updated_at + keyset indexes
-- Run this idempotent migration in the Supabase SQL Editor (or via `supabase db push`)
-- before enabling delta pulls on all 27 tables in SyncService._tablesWithUpdatedAt.
--
-- Notes from inspecting the live schema:
--   * `updated_at` is stored as ISO 8601 UTC `text` across all tables.
--   * `institutes` is missing `updated_at` (added + backfilled below).
--   * `profiles`, `role_permissions`, `scheduled_test_topics`, and
--     `user_departments` already have `updated_at`, though `user_departments`
--     and `user_roles` are currently nullable.
--   * `role_permissions` (role_id, permission_id), `user_roles` (user_id, role_id),
--     and `user_departments` (user_id, department_id) have composite primary keys
--     and NO `id` column, so their keyset index uses their PK columns.
--   * Formatting `updated_at` consistently with 6 fractional digits (`US"Z"`)
--     ensures Postgres lexicographical `text` comparisons match chronological order.
--     (Mixing 3-digit `.177Z` and 6-digit `.177026Z` breaks ASCII order because
--      'Z' > '0'.)

-- 1. Reusable server-maintained timestamp trigger function (SECURITY INVOKER
--    so authenticated writes execute it cleanly without privilege escalation).
CREATE OR REPLACE FUNCTION public.set_server_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
  NEW.updated_at := to_char(
    pg_catalog.timezone('UTC', pg_catalog.now()),
    'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'
  );
  RETURN NEW;
END;
$$;

-- 2. Add `updated_at` to `institutes` (the only pulled table missing it).
ALTER TABLE public.institutes
  ADD COLUMN IF NOT EXISTS updated_at text;

-- 3. Ensure every delta-synced table has:
--    - non-null `updated_at` normalized to canonical 6-digit UTC ISO 8601 text
--    - server-UTC default
--    - BEFORE INSERT OR UPDATE trigger calling `public.set_server_updated_at()`
--    - composite keyset index `(updated_at, <tie-breaker PK columns>)`
DO $$
DECLARE
  rec record;
  default_expr text := $expr$to_char(timezone('UTC', now()), 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')$expr$;
  has_created_at boolean;
  trigger_name text;
  index_name text;
BEGIN
  FOR rec IN
    SELECT *
    FROM (VALUES
      -- Previously excluded 5 tables:
      ('institutes',                     'id'),
      ('profiles',                       'id'),
      ('role_permissions',               'role_id, permission_id'),
      ('scheduled_test_topics',          'id'),
      ('user_departments',               'user_id, department_id'),
      -- Existing delta-synced tables:
      ('academic_sessions',              'id'),
      ('roles',                          'id'),
      ('permissions',                    'id'),
      ('departments',                    'id'),
      ('users',                          'id'),
      ('user_roles',                     'user_id, role_id'),
      ('classes',                        'id'),
      ('teachers',                       'id'),
      ('students',                       'id'),
      ('parents',                        'id'),
      ('subjects',                       'id'),
      ('attendance_sessions',            'id'),
      ('attendance_records',             'id'),
      ('leave_requests',                 'id'),
      ('lab_inventory',                  'id'),
      ('notices',                        'id'),
      ('timetable_slots',                'id'),
      ('subject_chapters',               'id'),
      ('subject_topics',                 'id'),
      ('scheduled_tests',                'id'),
      ('test_results',                   'id'),
      ('student_test_topic_assessments', 'id')
    ) AS t(table_name, pk_cols)
  LOOP
    -- Skip safely if a table is not present in this environment.
    IF to_regclass('public.' || quote_ident(rec.table_name)) IS NULL THEN
      RAISE NOTICE 'Skipping missing table public.%', rec.table_name;
      CONTINUE;
    END IF;

    -- Ensure updated_at column exists (defensive for fresh/custom deployments).
    EXECUTE format(
      'ALTER TABLE public.%I ADD COLUMN IF NOT EXISTS updated_at text',
      rec.table_name
    );

    -- Check whether created_at exists for accurate backfill of NULL updated_at.
    SELECT EXISTS (
      SELECT 1
      FROM information_schema.columns
      WHERE table_schema = 'public'
        AND table_name = rec.table_name
        AND column_name = 'created_at'
    ) INTO has_created_at;

    IF has_created_at THEN
      EXECUTE format(
        $sql$
        UPDATE public.%I
        SET updated_at = COALESCE(
          NULLIF(updated_at, ''),
          NULLIF(created_at, ''),
          %s
        )
        WHERE updated_at IS NULL OR updated_at = ''
        $sql$,
        rec.table_name,
        default_expr
      );
    ELSE
      EXECUTE format(
        $sql$
        UPDATE public.%I
        SET updated_at = %s
        WHERE updated_at IS NULL OR updated_at = ''
        $sql$,
        rec.table_name,
        default_expr
      );
    END IF;

    -- Normalize existing ISO 8601 timestamps to uniform 6-digit UTC precision
    -- so ASCII text ordering matches chronological ordering (e.g. .959Z -> .959000Z).
    EXECUTE format(
      $sql$
      UPDATE public.%I
      SET updated_at = to_char(
        timezone('UTC', updated_at::timestamptz),
        'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'
      )
      WHERE updated_at ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:\d{2})$'
        AND updated_at !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$'
      $sql$,
      rec.table_name
    );

    -- Set server-side default and NOT NULL constraint.
    EXECUTE format(
      'ALTER TABLE public.%I ALTER COLUMN updated_at SET DEFAULT %s',
      rec.table_name,
      default_expr
    );
    EXECUTE format(
      'ALTER TABLE public.%I ALTER COLUMN updated_at SET NOT NULL',
      rec.table_name
    );

    -- Attach idempotent BEFORE INSERT OR UPDATE trigger.
    trigger_name := format('trg_%s_set_updated_at', rec.table_name);
    EXECUTE format(
      'DROP TRIGGER IF EXISTS %I ON public.%I',
      trigger_name,
      rec.table_name
    );
    EXECUTE format(
      'CREATE TRIGGER %I BEFORE INSERT OR UPDATE ON public.%I '
      'FOR EACH ROW EXECUTE FUNCTION public.set_server_updated_at()',
      trigger_name,
      rec.table_name
    );

    -- Create composite keyset pagination index `(updated_at, <pk_cols>)`.
    index_name := format(
      'idx_%s_updated_at_keyset',
      rec.table_name
    );
    EXECUTE format(
      'CREATE INDEX IF NOT EXISTS %I ON public.%I (updated_at, %s)',
      index_name,
      rec.table_name,
      rec.pk_cols
    );
  END LOOP;
END;
$$;
