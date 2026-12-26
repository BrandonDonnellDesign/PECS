-- Restore row-level security for family membership data.
-- The SECURITY DEFINER helpers avoid recursive policy evaluation while binding
-- every privileged operation to the authenticated caller.

CREATE OR REPLACE FUNCTION public.is_family_group_member(p_family_group_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.family_members fm
    WHERE fm.family_group_id = p_family_group_id
      AND fm.user_id = auth.uid()
  );
$$;

CREATE OR REPLACE FUNCTION public.has_family_group_role(
  p_family_group_id uuid,
  p_roles text[]
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.family_members fm
    WHERE fm.family_group_id = p_family_group_id
      AND fm.user_id = auth.uid()
      AND fm.role = ANY (p_roles)
  );
$$;

REVOKE ALL ON FUNCTION public.is_family_group_member(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.has_family_group_role(uuid, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_family_group_member(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_family_group_role(uuid, text[]) TO authenticated;

-- family_members is now protected by RLS instead of being publicly readable
-- through the anon/authenticated API.
ALTER TABLE public.family_members ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view members of their family groups" ON public.family_members;
DROP POLICY IF EXISTS "Owners and admins can add members" ON public.family_members;
DROP POLICY IF EXISTS "Owners and admins can update members" ON public.family_members;
DROP POLICY IF EXISTS "Owners and admins can remove members" ON public.family_members;
DROP POLICY IF EXISTS "Family members can read their group memberships" ON public.family_members;
DROP POLICY IF EXISTS "Family admins can update member roles" ON public.family_members;

CREATE POLICY "Family members can read their group memberships"
  ON public.family_members
  FOR SELECT
  TO authenticated
  USING (public.is_family_group_member(family_group_id));

-- The application only changes a member's role directly. Column-level grants
-- prevent callers from moving membership rows between users or groups.
REVOKE ALL ON TABLE public.family_members FROM PUBLIC, anon;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.family_members FROM authenticated;
GRANT SELECT ON TABLE public.family_members TO authenticated;
GRANT UPDATE (role) ON TABLE public.family_members TO authenticated;

CREATE POLICY "Family admins can update member roles"
  ON public.family_members
  FOR UPDATE
  TO authenticated
  USING (
    role <> 'owner'
    AND (
      public.has_family_group_role(family_group_id, ARRAY['owner'])
      OR (
        public.has_family_group_role(family_group_id, ARRAY['admin'])
        AND role = 'member'
      )
    )
  )
  WITH CHECK (
    role IN ('admin', 'member')
    AND (
      public.has_family_group_role(family_group_id, ARRAY['owner'])
      OR (
        public.has_family_group_role(family_group_id, ARRAY['admin'])
        AND role = 'member'
      )
    )
  );

-- Let a user read profiles for people in their own family groups, without
-- exposing the full profiles table to every authenticated user.
DROP POLICY IF EXISTS "Family members can view profiles in their groups" ON public.profiles;
CREATE POLICY "Family members can view profiles in their groups"
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (
    id = auth.uid()
    OR EXISTS (
      SELECT 1
      FROM public.family_members fm
      WHERE fm.user_id = profiles.id
        AND public.is_family_group_member(fm.family_group_id)
    )
  );

-- Invite codes must not be globally readable. Joining is handled by the
-- SECURITY DEFINER join function below; only group admins can list their codes.
ALTER TABLE public.family_group_invites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.family_group_invites FROM PUBLIC, anon;
REVOKE ALL ON TABLE public.family_group_invites FROM authenticated;
GRANT SELECT, INSERT, DELETE ON TABLE public.family_group_invites TO authenticated;
DROP POLICY IF EXISTS "Anyone can read invite codes" ON public.family_group_invites;
DROP POLICY IF EXISTS "Authenticated users can create invite codes" ON public.family_group_invites;
DROP POLICY IF EXISTS "Users can delete their own invite codes" ON public.family_group_invites;
DROP POLICY IF EXISTS "Family admins can view invite codes" ON public.family_group_invites;
DROP POLICY IF EXISTS "Family admins can create invite codes" ON public.family_group_invites;
DROP POLICY IF EXISTS "Family admins can delete invite codes" ON public.family_group_invites;

CREATE POLICY "Family admins can view invite codes"
  ON public.family_group_invites
  FOR SELECT
  TO authenticated
  USING (public.has_family_group_role(family_group_id, ARRAY['owner', 'admin']));

CREATE POLICY "Family admins can create invite codes"
  ON public.family_group_invites
  FOR INSERT
  TO authenticated
  WITH CHECK (
    created_by = auth.uid()
    AND role = 'member'
    AND public.has_family_group_role(family_group_id, ARRAY['owner', 'admin'])
  );

CREATE POLICY "Family admins can delete invite codes"
  ON public.family_group_invites
  FOR DELETE
  TO authenticated
  USING (
    created_by = auth.uid()
    AND public.has_family_group_role(family_group_id, ARRAY['owner', 'admin'])
  );

-- Never trust caller-supplied user IDs inside SECURITY DEFINER functions.
CREATE OR REPLACE FUNCTION public.create_family_group_with_owner(
  group_name text,
  creator_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  new_group_id uuid;
  caller_id uuid := auth.uid();
BEGIN
  IF caller_id IS NULL OR creator_id IS DISTINCT FROM caller_id THEN
    RAISE EXCEPTION 'You can only create a family group for your own account';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = caller_id) THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  INSERT INTO public.family_groups (name, created_by)
  VALUES (group_name, caller_id)
  RETURNING id INTO new_group_id;

  INSERT INTO public.family_members (family_group_id, user_id, role)
  VALUES (new_group_id, caller_id, 'owner');

  RETURN new_group_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.add_family_member(
  p_family_group_id uuid,
  p_user_id uuid,
  p_role text DEFAULT 'member',
  p_added_by uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  new_member_id uuid;
  caller_id uuid := auth.uid();
  caller_role text;
BEGIN
  IF caller_id IS NULL OR (p_added_by IS NOT NULL AND p_added_by <> caller_id) THEN
    RAISE EXCEPTION 'Invalid caller identity';
  END IF;

  IF p_role NOT IN ('admin', 'member') THEN
    RAISE EXCEPTION 'Invalid member role';
  END IF;

  SELECT role INTO caller_role
  FROM public.family_members
  WHERE family_group_id = p_family_group_id
    AND user_id = caller_id;

  IF caller_role IS NULL THEN
    RAISE EXCEPTION 'You are not a member of this family group';
  END IF;

  IF caller_role <> 'owner' AND (caller_role <> 'admin' OR p_role <> 'member') THEN
    RAISE EXCEPTION 'You do not have permission to add this role';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
    RAISE EXCEPTION 'User profile not found';
  END IF;

  INSERT INTO public.family_members (family_group_id, user_id, role)
  VALUES (p_family_group_id, p_user_id, p_role)
  ON CONFLICT (family_group_id, user_id) DO NOTHING
  RETURNING id INTO new_member_id;

  IF new_member_id IS NULL THEN
    RAISE EXCEPTION 'User is already a member of this family group';
  END IF;

  RETURN new_member_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.join_group_with_code(
  p_invite_code text,
  p_user_id uuid
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  caller_id uuid := auth.uid();
  v_invite public.family_group_invites%ROWTYPE;
  v_group_name text;
BEGIN
  IF caller_id IS NULL OR p_user_id IS DISTINCT FROM caller_id THEN
    RETURN json_build_object('success', false, 'error', 'Invalid caller identity');
  END IF;

  SELECT *
  INTO v_invite
  FROM public.family_group_invites
  WHERE invite_code = UPPER(BTRIM(p_invite_code))
    AND expires_at > NOW()
    AND (max_uses IS NULL OR use_count < max_uses)
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN json_build_object('success', false, 'error', 'Invalid or expired invite code');
  END IF;

  SELECT name INTO v_group_name
  FROM public.family_groups
  WHERE id = v_invite.family_group_id;

  IF EXISTS (
    SELECT 1 FROM public.family_members
    WHERE family_group_id = v_invite.family_group_id
      AND user_id = caller_id
  ) THEN
    RETURN json_build_object('success', false, 'error', 'You are already a member of this group');
  END IF;

  INSERT INTO public.family_members (family_group_id, user_id, role)
  VALUES (v_invite.family_group_id, caller_id, v_invite.role);

  UPDATE public.family_group_invites
  SET use_count = use_count + 1
  WHERE id = v_invite.id;

  RETURN json_build_object('success', true, 'group_name', v_group_name);
EXCEPTION
  WHEN unique_violation THEN
    RETURN json_build_object('success', false, 'error', 'You are already a member of this group');
END;
$$;

CREATE OR REPLACE FUNCTION public.remove_family_member(
  p_member_id uuid,
  p_removed_by uuid
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  caller_id uuid := auth.uid();
  target_member public.family_members%ROWTYPE;
  caller_role text;
BEGIN
  IF caller_id IS NULL OR p_removed_by IS DISTINCT FROM caller_id THEN
    RAISE EXCEPTION 'Invalid caller identity';
  END IF;

  SELECT * INTO target_member
  FROM public.family_members
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN false;
  END IF;

  SELECT role INTO caller_role
  FROM public.family_members
  WHERE family_group_id = target_member.family_group_id
    AND user_id = caller_id;

  IF caller_role IS NULL
     OR target_member.role = 'owner'
     OR (
       caller_role <> 'owner'
       AND (caller_role <> 'admin' OR target_member.role <> 'member')
     ) THEN
    RAISE EXCEPTION 'You do not have permission to remove this member';
  END IF;

  DELETE FROM public.family_members WHERE id = p_member_id;
  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.create_family_group_with_owner(text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.add_family_member(uuid, uuid, text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.join_group_with_code(text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.remove_family_member(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_family_group_with_owner(text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_family_member(uuid, uuid, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.join_group_with_code(text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remove_family_member(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.generate_invite_code() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_invite_code() TO authenticated;
