-- Every query a teacher made on his students read the whole table. The exception the admin's list was given in 0032 is a second rule
-- beside the tenant's, and the two are joined by OR: no index serves «this tenant, or the admin». With 200 teachers of 1,000 students
-- each, one such query cost 90 ms on two cores, and the hourly invoice job was made of them. sync_commands had it too.
--
-- The few reads across teachers go through functions now, like the admin's other pages (0036, 0053): owner-owned, SECURITY DEFINER,
-- counts only. memberships keeps its exception: a few rows a teacher, always read by tenant.
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'admin read functions must be created by the migrating owner role, not mudarris_app';
  END IF;
END
$$;

-- What a teacher uses of his plan: active students, those of them past the plan's limit, and staff besides the owner.
CREATE FUNCTION admin_usage(p_tenant uuid)
RETURNS TABLE (active_students int, flagged_students int, assistants int)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT count(*)::int, (count(*) FILTER (WHERE s.over_limit_at IS NOT NULL))::int,
         (SELECT count(*)::int FROM public.memberships m
           WHERE m.tenant_id = p_tenant AND m.status = 'active' AND m.role IN ('assistant', 'supervisor', 'cashier'))
    FROM public.students s
   WHERE s.tenant_id = p_tenant AND s.status = 'active' AND s.deleted_at IS NULL;
$$;

REVOKE ALL ON FUNCTION admin_usage(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_usage(uuid) TO mudarris_app;
GRANT EXECUTE ON FUNCTION admin_last_activity(uuid) TO mudarris_app;

DROP POLICY platform_read ON students;
DROP POLICY platform_read ON sync_commands;
