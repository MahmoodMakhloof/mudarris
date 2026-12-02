-- Phase 2d: retention. mudarris_app keeps NO DELETE grant on sync_commands or notifications; rows are
-- removed only by these two owner-created SECURITY DEFINER functions, which enforce the retention floors
-- themselves (whatever p_before is passed, nothing newer than 90 / 180 days is ever deleted) and delete in
-- bounded batches (at most 10000 rows per call, so a big tenant never holds a long lock).
--
-- sync_commands: 90 days is the idempotent-replay window; older rows are dead weight. The change feed
-- (sync_changes) is never touched. notifications: 180 days; notification_deliveries cascade through their
-- ON DELETE CASCADE foreign key (a referential action, which bypasses RLS).
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'retention functions must be created by the migrating owner role, not mudarris_app';
  END IF;
  -- FORCE RLS binds the owner too: owner-only policies (0004 pattern) so the definer functions see and delete rows across tenants.
  EXECUTE format('CREATE POLICY retention_owner_select ON public.sync_commands FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY retention_owner_delete ON public.sync_commands FOR DELETE TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY retention_owner_delete ON public.notifications FOR DELETE TO %I USING (true)', current_user);
END
$$;

-- Without these the batch scan would read the whole table on every run.
CREATE INDEX sync_commands_received_at_idx ON sync_commands (received_at);
CREATE INDEX notifications_created_at_idx ON notifications (created_at);

CREATE FUNCTION prune_sync_commands(p_before timestamptz, p_limit int)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  n int;
BEGIN
  DELETE FROM public.sync_commands
  WHERE ctid IN (
    SELECT ctid FROM public.sync_commands
    WHERE received_at < least(p_before, now() - interval '90 days')
    LIMIT greatest(least(coalesce(p_limit, 10000), 10000), 0)
  );
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END;
$$;

CREATE FUNCTION prune_notifications(p_before timestamptz, p_limit int)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  n int;
BEGIN
  DELETE FROM public.notifications
  WHERE ctid IN (
    SELECT ctid FROM public.notifications
    WHERE created_at < least(p_before, now() - interval '180 days')
    LIMIT greatest(least(coalesce(p_limit, 10000), 10000), 0)
  );
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END;
$$;

REVOKE ALL ON FUNCTION prune_sync_commands(timestamptz, int) FROM PUBLIC;
REVOKE ALL ON FUNCTION prune_notifications(timestamptz, int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION prune_sync_commands(timestamptz, int) TO mudarris_app;
GRANT EXECUTE ON FUNCTION prune_notifications(timestamptz, int) TO mudarris_app;
