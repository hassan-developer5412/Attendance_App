-- Admin-Only Profile & Student Photos
-- Idempotent Supabase migration: private storage bucket, photo_path columns,
-- profile sync trigger update, and strict institute-scoped Storage RLS.

-- 1. Private storage bucket `profile-photos`
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'profile-photos',
  'profile-photos',
  false,
  524288,
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE
SET public = false,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- 2. Nullable photo_path columns on users, profiles (mirrored), and students
ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS photo_path text;

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS photo_path text;

ALTER TABLE public.students
  ADD COLUMN IF NOT EXISTS photo_path text;

-- 3. Keep public.profiles.photo_path mirrored from public.users
CREATE OR REPLACE FUNCTION public.sync_users_to_profiles()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  UPDATE public.profiles
  SET roll_no = NEW.roll_no,
      employee_id = NEW.employee_id,
      is_suspended = NEW.is_suspended,
      suspended_at = NEW.suspended_at,
      suspended_reason = NEW.suspended_reason,
      failed_login_attempts = NEW.failed_login_attempts,
      locked_until = NEW.locked_until,
      password_changed_at = NEW.password_changed_at,
      display_name = NEW.display_name,
      email = NEW.email,
      role = NEW.role,
      photo_path = NEW.photo_path,
      updated_at = NEW.updated_at
  WHERE id = NEW.id;
  RETURN NEW;
END;
$function$;

-- 4. Helper: check whether the authenticated user holds admin or super_admin
--    (either via public.profiles.role or an active RBAC assignment in user_roles).
CREATE SCHEMA IF NOT EXISTS private;

CREATE OR REPLACE FUNCTION private.is_admin_or_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS p
    WHERE p.id = (SELECT auth.uid())
      AND COALESCE(p.is_deleted, false) = false
      AND p.role IN ('super_admin', 'admin')
  )
  OR EXISTS (
    SELECT 1
    FROM public.user_roles AS ur
    INNER JOIN public.roles AS r ON r.id = ur.role_id
    WHERE ur.user_id = (SELECT auth.uid())
      AND COALESCE(ur.is_deleted, false) = false
      AND COALESCE(r.is_deleted, false) = false
      AND r.code IN ('super_admin', 'admin')
  );
$function$;

REVOKE ALL ON FUNCTION private.is_admin_or_super_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_admin_or_super_admin() TO authenticated;

-- 5. Storage RLS policies on storage.objects for bucket `profile-photos`
--    Path convention: <institute_id>/users/<user_id>.jpg
--                     <institute_id>/students/<student_id>.jpg
--    SELECT: any authenticated user within the same institute_id (or super_admin).
--    INSERT / UPDATE / DELETE: strictly admin / super_admin within that institute_id.

DROP POLICY IF EXISTS "profile_photos_select_same_institute" ON storage.objects;
CREATE POLICY "profile_photos_select_same_institute"
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'profile-photos'
    AND (
      (SELECT private.is_super_admin())
      OR (storage.foldername(name))[1] = (SELECT private.get_my_institute_id())
    )
  );

DROP POLICY IF EXISTS "profile_photos_insert_admin" ON storage.objects;
CREATE POLICY "profile_photos_insert_admin"
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'profile-photos'
    AND (
      (SELECT private.is_super_admin())
      OR (
        (SELECT private.is_admin_or_super_admin())
        AND (storage.foldername(name))[1] = (SELECT private.get_my_institute_id())
      )
    )
  );

DROP POLICY IF EXISTS "profile_photos_update_admin" ON storage.objects;
CREATE POLICY "profile_photos_update_admin"
  ON storage.objects
  FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'profile-photos'
    AND (
      (SELECT private.is_super_admin())
      OR (
        (SELECT private.is_admin_or_super_admin())
        AND (storage.foldername(name))[1] = (SELECT private.get_my_institute_id())
      )
    )
  )
  WITH CHECK (
    bucket_id = 'profile-photos'
    AND (
      (SELECT private.is_super_admin())
      OR (
        (SELECT private.is_admin_or_super_admin())
        AND (storage.foldername(name))[1] = (SELECT private.get_my_institute_id())
      )
    )
  );

DROP POLICY IF EXISTS "profile_photos_delete_admin" ON storage.objects;
CREATE POLICY "profile_photos_delete_admin"
  ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'profile-photos'
    AND (
      (SELECT private.is_super_admin())
      OR (
        (SELECT private.is_admin_or_super_admin())
        AND (storage.foldername(name))[1] = (SELECT private.get_my_institute_id())
      )
    )
  );
