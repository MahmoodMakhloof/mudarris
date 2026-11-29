-- The Family app presents a code or device token before any tenant is known, but
-- access_codes / family_devices are FORCE-RLS. These two narrow SECURITY DEFINER
-- lookups (by an unguessable hash only) are the sole bypass; all writes afterwards
-- happen inside withTenant(tenant_id).
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'family lookups must be created by the migrating owner role, not mudarris_app';
  END IF;
  -- FORCE RLS applies to the table owner too (unless superuser): give the owner role alone a read policy.
  EXECUTE format('CREATE POLICY family_lookup_owner_select ON public.access_codes FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY family_lookup_owner_select ON public.family_devices FOR SELECT TO %I USING (true)', current_user);
END
$$;

CREATE FUNCTION redeem_lookup(p_code_hmac bytea)
RETURNS TABLE (access_code_id uuid, tenant_id uuid, student_id uuid, scope text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT c.id, c.tenant_id, c.student_id, c.scope
  FROM public.access_codes c
  WHERE c.code_hmac = p_code_hmac AND c.active
  LIMIT 1;
$$;

CREATE FUNCTION family_device_lookup(p_token_hash bytea)
RETURNS TABLE (device_id uuid, tenant_id uuid, student_id uuid, scope text, access_code_id uuid)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT d.id, d.tenant_id, c.student_id, c.scope, c.id
  FROM public.family_devices d
  JOIN public.access_codes c ON c.id = d.access_code_id AND c.tenant_id = d.tenant_id
  WHERE d.token_hash = p_token_hash AND d.revoked_at IS NULL AND c.active
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION redeem_lookup(bytea) FROM PUBLIC;
REVOKE ALL ON FUNCTION family_device_lookup(bytea) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION redeem_lookup(bytea) TO mudarris_app;
GRANT EXECUTE ON FUNCTION family_device_lookup(bytea) TO mudarris_app;
