-- Phase 2d: notifications (NOT synced).
--
-- notifications is the per-tenant outbox and in-app inbox. It is append-only for mudarris_app;
-- rows leave only through the retention definer function (0030). Money never reaches a student
-- scope: contains_money and payment_recorded are parent-only, enforced here by CHECKs.
-- notification_deliveries is one row per (notification, device) push attempt, claimed by the
-- push worker through claim_notification_deliveries (cross-tenant, SECURITY DEFINER).
-- staff_devices are staff push tokens (FCM), one row per (tenant, token).
CREATE TABLE notifications (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  recipient text NOT NULL CHECK (recipient IN ('family','staff')),
  student_id uuid,                                   -- family only
  audience text CHECK (audience IN ('parent','student','both')),   -- family only
  permission text,                                   -- staff only: needed to see it (owner always sees)
  kind text NOT NULL,
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
  body text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 2000),
  data jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(data) = 'object'),
  contains_money boolean NOT NULL DEFAULT false,
  dedupe_key text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, dedupe_key),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  CHECK ((recipient = 'family') = (student_id IS NOT NULL AND audience IS NOT NULL)),
  CHECK (recipient = 'staff' OR permission IS NULL),
  CHECK (NOT contains_money OR audience = 'parent'),
  CHECK (kind <> 'payment_recorded' OR audience = 'parent')
);
CREATE INDEX notifications_family_idx ON notifications (tenant_id, student_id, created_at DESC, id DESC) WHERE recipient = 'family';
CREATE INDEX notifications_staff_idx  ON notifications (tenant_id, created_at DESC, id DESC) WHERE recipient = 'staff';
SELECT public.enable_tenant_rls('notifications');
GRANT SELECT, INSERT ON notifications TO mudarris_app;

CREATE TABLE staff_devices (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  user_id uuid NOT NULL,
  push_token text NOT NULL CHECK (char_length(push_token) BETWEEN 1 AND 4096),
  platform text NOT NULL DEFAULT 'android' CHECK (platform IN ('android')),
  device_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, push_token),
  FOREIGN KEY (tenant_id, user_id) REFERENCES memberships (tenant_id, user_id)
);
CREATE INDEX staff_devices_push_token_idx ON staff_devices (push_token);
SELECT public.enable_tenant_rls('staff_devices');
GRANT SELECT, INSERT, UPDATE, DELETE ON staff_devices TO mudarris_app;

CREATE TABLE notification_deliveries (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  notification_id uuid NOT NULL,
  target text NOT NULL CHECK (target IN ('family_device','staff_device')),
  device_id uuid NOT NULL,                           -- family_devices.id or staff_devices.id (polymorphic, no FK)
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','sent','dead','failed','expired','skipped')),
  attempts int NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  claim_id uuid,
  claimed_until timestamptz,
  sent_at timestamptz,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, notification_id) REFERENCES notifications (tenant_id, id) ON DELETE CASCADE,
  UNIQUE (notification_id, target, device_id)
);
CREATE INDEX notification_deliveries_due_idx ON notification_deliveries (next_attempt_at, id) WHERE status = 'pending';
SELECT public.enable_tenant_rls('notification_deliveries');
GRANT SELECT, INSERT, UPDATE ON notification_deliveries TO mudarris_app;

ALTER TABLE family_devices
  ADD COLUMN push_token text CHECK (char_length(push_token) BETWEEN 1 AND 4096),
  ADD COLUMN push_token_updated_at timestamptz,
  ADD COLUMN muted_kinds text[] NOT NULL DEFAULT '{}',
  ADD COLUMN notifications_seen_at timestamptz;
CREATE INDEX family_devices_push_token_idx ON family_devices (push_token) WHERE push_token IS NOT NULL;
ALTER TABLE memberships ADD COLUMN alerts_seen_at timestamptz;
ALTER TABLE teacher_profiles
  ADD COLUMN daily_summary_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN daily_summary_hour smallint NOT NULL DEFAULT 21 CHECK (daily_summary_hour BETWEEN 0 AND 23),
  ADD COLUMN quiet_hours_start smallint CHECK (quiet_hours_start BETWEEN 0 AND 23),
  ADD COLUMN quiet_hours_end smallint CHECK (quiet_hours_end BETWEEN 0 AND 23),
  ADD CONSTRAINT quiet_hours_pair CHECK ((quiet_hours_start IS NULL) = (quiet_hours_end IS NULL) AND (quiet_hours_start IS NULL OR quiet_hours_start <> quiet_hours_end));

-- Owner-only policies: FORCE RLS binds the (non-superuser) owner too, so the definer functions
-- below need these to see and change rows across tenants. Not recreated: auth_lookup_owner_select
-- on memberships (0003), family_lookup_owner_select on family_devices and access_codes (0004).
DO $$
BEGIN
  IF current_user = 'mudarris_app' THEN
    RAISE EXCEPTION 'notification definer functions must be created by the migrating owner role, not mudarris_app';
  END IF;
  EXECUTE format('CREATE POLICY notify_owner_select ON public.notifications FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY notify_owner_select ON public.notification_deliveries FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY notify_owner_update ON public.notification_deliveries FOR UPDATE TO %I USING (true) WITH CHECK (true)', current_user);
  EXECUTE format('CREATE POLICY notify_owner_select ON public.staff_devices FOR SELECT TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY notify_owner_delete ON public.staff_devices FOR DELETE TO %I USING (true)', current_user);
  EXECUTE format('CREATE POLICY notify_owner_update ON public.family_devices FOR UPDATE TO %I USING (true) WITH CHECK (true)', current_user);
END
$$;

-- The release instant for a delivery created at p_now under a tenant's quiet hours (local hours
-- p_start..p_end in IANA zone p_tz; the window may wrap past midnight; p_end itself is outside).
-- Outside the window (or with no window) it is p_now; inside, the next local p_end:00.
CREATE FUNCTION quiet_hours_release(p_now timestamptz, p_tz text, p_start int, p_end int)
RETURNS timestamptz
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_local timestamp := p_now AT TIME ZONE p_tz;
  v_hour int := extract(hour FROM v_local)::int;
  v_release timestamp;
BEGIN
  IF p_start IS NULL OR p_end IS NULL OR p_start = p_end THEN
    RETURN p_now;
  END IF;
  IF p_start < p_end THEN
    IF NOT (v_hour >= p_start AND v_hour < p_end) THEN RETURN p_now; END IF;
  ELSE
    IF NOT (v_hour >= p_start OR v_hour < p_end) THEN RETURN p_now; END IF;
  END IF;
  v_release := date_trunc('day', v_local) + make_interval(hours => p_end);
  IF v_release <= v_local THEN
    v_release := v_release + interval '1 day';
  END IF;
  RETURN v_release AT TIME ZONE p_tz;
END;
$$;

-- The push worker's claim, across all tenants (the worker runs with no tenant context).
-- Picks due, unleased pending rows (SKIP LOCKED: concurrent workers never share a row), leases
-- them to p_claim for p_lease_seconds and counts the attempt. The push token is resolved NOW,
-- not at fan-out: a revoked device, an inactive (rotated) code, a disabled membership, a missing
-- device or a pruned token gives push_token NULL, and the worker marks the delivery 'skipped'.
CREATE FUNCTION claim_notification_deliveries(p_now timestamptz, p_limit int, p_lease_seconds int, p_claim uuid)
RETURNS TABLE (
  delivery_id uuid, tenant_id uuid, notification_id uuid, kind text, title text, body text, data jsonb,
  student_id uuid, audience text, target text, device_id uuid, push_token text, attempts int,
  notification_created_at timestamptz
)
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH picked AS (
    SELECT nd.id
    FROM public.notification_deliveries nd
    WHERE nd.status = 'pending'
      AND nd.next_attempt_at <= p_now
      AND (nd.claimed_until IS NULL OR nd.claimed_until <= p_now)
    ORDER BY nd.next_attempt_at, nd.id
    LIMIT least(greatest(p_limit, 0), 200)
    FOR UPDATE SKIP LOCKED
  ),
  claimed AS (
    UPDATE public.notification_deliveries nd
    SET claim_id = p_claim,
        claimed_until = p_now + make_interval(secs => p_lease_seconds),
        attempts = nd.attempts + 1
    FROM picked
    WHERE nd.id = picked.id
    RETURNING nd.id, nd.tenant_id, nd.notification_id, nd.target, nd.device_id, nd.attempts, nd.next_attempt_at
  )
  SELECT c.id, c.tenant_id, c.notification_id, n.kind, n.title, n.body, n.data,
         n.student_id, n.audience, c.target, c.device_id,
         CASE c.target
           WHEN 'family_device' THEN (
             SELECT fd.push_token
             FROM public.family_devices fd
             JOIN public.access_codes ac ON ac.id = fd.access_code_id AND ac.tenant_id = fd.tenant_id
             WHERE fd.id = c.device_id AND fd.tenant_id = c.tenant_id AND fd.revoked_at IS NULL AND ac.active
           )
           WHEN 'staff_device' THEN (
             SELECT sd.push_token
             FROM public.staff_devices sd
             JOIN public.memberships m ON m.tenant_id = sd.tenant_id AND m.user_id = sd.user_id
             WHERE sd.id = c.device_id AND sd.tenant_id = c.tenant_id AND m.status = 'active'
           )
         END,
         c.attempts, n.created_at
  FROM claimed c
  JOIN public.notifications n ON n.tenant_id = c.tenant_id AND n.id = c.notification_id
  ORDER BY c.next_attempt_at, c.id;
$$;

-- A provider said the token is dead (UNREGISTERED): forget it everywhere, in every tenant.
-- Clears it on family devices (the device stays signed in, in-app only) and deletes staff devices
-- holding it. Returns the number of rows touched.
CREATE FUNCTION prune_push_token(p_token text)
RETURNS int
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_family int;
  v_staff int;
BEGIN
  IF p_token IS NULL THEN
    RETURN 0;
  END IF;
  UPDATE public.family_devices SET push_token = NULL WHERE push_token = p_token;
  GET DIAGNOSTICS v_family = ROW_COUNT;
  DELETE FROM public.staff_devices WHERE push_token = p_token;
  GET DIAGNOSTICS v_staff = ROW_COUNT;
  RETURN v_family + v_staff;
END;
$$;

REVOKE ALL ON FUNCTION quiet_hours_release(timestamptz, text, int, int) FROM PUBLIC;
REVOKE ALL ON FUNCTION claim_notification_deliveries(timestamptz, int, int, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION prune_push_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION quiet_hours_release(timestamptz, text, int, int) TO mudarris_app;
GRANT EXECUTE ON FUNCTION claim_notification_deliveries(timestamptz, int, int, uuid) TO mudarris_app;
GRANT EXECUTE ON FUNCTION prune_push_token(text) TO mudarris_app;
