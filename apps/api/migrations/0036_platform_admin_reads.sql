-- Phase 5 (web), Task 7: platform admin reads across tenants (tenant list/detail, platform stats).
--
-- Separate file from 0035 (preflight C7: an applied migration is never edited).
-- The app role stays fully under RLS: cross-tenant reads happen only inside these three owner-owned
-- SECURITY DEFINER functions (search_path pinned, EXECUTE revoked from PUBLIC, granted to mudarris_app).
-- They return aggregates and tenant/staff identity only: no student names or phones, no money.
-- The API calls them only behind AdminJwtGuard (@AdminAuthenticated()).
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'admin read functions must be created by the migrating owner role, not mudarris_app';
  END IF;
  -- FORCE RLS binds the owner too (unless superuser): owner-only read policies (0003/0004 pattern) on the tenant
  -- tables the functions count. memberships and family_devices already have one (0003, 0004).
  EXECUTE format('CREATE POLICY admin_owner_select ON public.students FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY admin_owner_select ON public.groups FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY admin_owner_select ON public.pending_registrations FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY admin_owner_select ON public.audit_log FOR SELECT TO %I USING (true)', current_user);
END
$$;

-- last_activity_at (max audit time per tenant) and the per-tenant audit viewer (newest first).
-- The audit_log time column is `at` (preflight C2).
CREATE INDEX IF NOT EXISTS audit_log_tenant_created_idx ON audit_log (tenant_id, at DESC);

-- One page of tenants, newest first. p_q matches display_name, slug or the owner's email (ILIKE, with
-- \ % _ escaped so they match literally); p_status filters exactly (NULL = any). total_count is the
-- filtered count before paging. Counts are computed only for the rows of the page.
CREATE FUNCTION admin_list_tenants(p_q text, p_status text, p_limit int, p_offset int)
RETURNS TABLE (
  id uuid, slug text, display_name text, status text, created_at timestamptz, owner_email text,
  staff_count int, active_students int, last_activity_at timestamptz, total_count bigint
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH params AS (
    SELECT '%' || replace(replace(replace(coalesce(p_q, ''), '\', '\\'), '%', '\%'), '_', '\_') || '%' AS pat
  ),
  base AS (
    SELECT t.id, t.slug::text AS slug, t.display_name, t.status, t.created_at,
           (SELECT u.email::text
              FROM public.memberships m JOIN public.staff_users u ON u.id = m.user_id
             WHERE m.tenant_id = t.id AND m.role = 'owner'
             ORDER BY m.id LIMIT 1) AS owner_email
    FROM public.tenants t
    WHERE p_status IS NULL OR t.status = p_status
  ),
  filtered AS (
    SELECT b.*, count(*) OVER () AS total_count
    FROM base b, params
    WHERE coalesce(p_q, '') = ''
       OR b.display_name ILIKE params.pat
       OR b.slug ILIKE params.pat
       OR b.owner_email ILIKE params.pat
    ORDER BY b.created_at DESC, b.id
    LIMIT least(greatest(coalesce(p_limit, 25), 1), 100)
    OFFSET greatest(coalesce(p_offset, 0), 0)
  )
  SELECT f.id, f.slug, f.display_name, f.status, f.created_at, f.owner_email,
         (SELECT count(*)::int FROM public.memberships m WHERE m.tenant_id = f.id AND m.status = 'active'),
         (SELECT count(*)::int FROM public.students s WHERE s.tenant_id = f.id AND s.status = 'active' AND s.deleted_at IS NULL),
         (SELECT max(a.at) FROM public.audit_log a WHERE a.tenant_id = f.id),
         f.total_count
  FROM filtered f
  ORDER BY f.created_at DESC, f.id;
$$;

-- One tenant: the list columns plus counts and its staff (email, role, status only). No row = unknown id.
CREATE FUNCTION admin_tenant_detail(p_id uuid)
RETURNS TABLE (
  id uuid, slug text, display_name text, status text, created_at timestamptz, owner_email text,
  staff_count int, active_students int, last_activity_at timestamptz, total_count bigint,
  groups_active int, students_total int, family_devices int, pending_registrations int, staff jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT t.id, t.slug::text, t.display_name, t.status, t.created_at,
         (SELECT u.email::text
            FROM public.memberships m JOIN public.staff_users u ON u.id = m.user_id
           WHERE m.tenant_id = t.id AND m.role = 'owner'
           ORDER BY m.id LIMIT 1),
         (SELECT count(*)::int FROM public.memberships m WHERE m.tenant_id = t.id AND m.status = 'active'),
         (SELECT count(*)::int FROM public.students s WHERE s.tenant_id = t.id AND s.status = 'active' AND s.deleted_at IS NULL),
         (SELECT max(a.at) FROM public.audit_log a WHERE a.tenant_id = t.id),
         1::bigint,
         (SELECT count(*)::int FROM public.groups g WHERE g.tenant_id = t.id AND g.status = 'active'),
         (SELECT count(*)::int FROM public.students s WHERE s.tenant_id = t.id AND s.deleted_at IS NULL),
         (SELECT count(*)::int FROM public.family_devices d WHERE d.tenant_id = t.id AND d.revoked_at IS NULL),
         (SELECT count(*)::int FROM public.pending_registrations r WHERE r.tenant_id = t.id),
         coalesce((
           SELECT jsonb_agg(jsonb_build_object('email', u.email::text, 'role', m.role, 'status', m.status)
                            ORDER BY (m.role = 'owner') DESC, u.email)
           FROM public.memberships m JOIN public.staff_users u ON u.id = m.user_id
           WHERE m.tenant_id = t.id
         ), '[]'::jsonb)
  FROM public.tenants t
  WHERE t.id = p_id;
$$;

-- Platform totals: tenants per status (all four keys, zero-filled), sign-ups in the last 7 / 30 days,
-- and active (not deleted) students across every tenant.
CREATE FUNCTION admin_platform_stats()
RETURNS TABLE (tenants_by_status jsonb, signups_7d int, signups_30d int, active_students_total int)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    (SELECT jsonb_object_agg(s.status, (SELECT count(*)::int FROM public.tenants t WHERE t.status = s.status))
       FROM unnest(ARRAY['trial', 'active', 'past_due', 'suspended', 'cancelled']) AS s(status)),
    (SELECT count(*)::int FROM public.tenants t WHERE t.created_at >= now() - interval '7 days'),
    (SELECT count(*)::int FROM public.tenants t WHERE t.created_at >= now() - interval '30 days'),
    (SELECT count(*)::int FROM public.students s WHERE s.status = 'active' AND s.deleted_at IS NULL);
$$;

REVOKE ALL ON FUNCTION admin_list_tenants(text, text, int, int) FROM PUBLIC;
REVOKE ALL ON FUNCTION admin_tenant_detail(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION admin_platform_stats() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_list_tenants(text, text, int, int) TO mudarris_app;
GRANT EXECUTE ON FUNCTION admin_tenant_detail(uuid) TO mudarris_app;
GRANT EXECUTE ON FUNCTION admin_platform_stats() TO mudarris_app;
