-- Login/refresh must read a user's membership before any tenant is known, but
-- memberships is FORCE-RLS. This narrow SECURITY DEFINER lookup (by user id only)
-- is the sole bypass; mudarris_app gets EXECUTE and nothing broader.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'auth lookup must be created by the migrating owner role, not mudarris_app';
  END IF;
  -- FORCE RLS applies to the table owner too (unless superuser). Give the owner
  -- role alone a read policy so the definer function can see across tenants.
  EXECUTE format(
    'CREATE POLICY auth_lookup_owner_select ON memberships FOR SELECT TO %I USING (true)',
    current_user
  );
END
$$;

CREATE FUNCTION auth_membership_for_user(p_user uuid)
RETURNS TABLE (tenant_id uuid, role text, permissions text[], status text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT m.tenant_id, m.role, m.permissions, m.status
  FROM memberships m
  WHERE m.user_id = p_user
  ORDER BY m.tenant_id
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION auth_membership_for_user(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth_membership_for_user(uuid) TO mudarris_app;
