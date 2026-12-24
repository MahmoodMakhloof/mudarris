-- What is said to every family at one hour (the evening's summary, the fees' reminder) stood in one queue with «he arrived» of a class
-- still running: with 200 teachers, that is tens of thousands of messages in front of it. A delivery now says whether it can wait, and
-- the worker takes the ones that cannot first.
ALTER TABLE notification_deliveries ADD COLUMN can_wait boolean NOT NULL DEFAULT false;

DROP INDEX notification_deliveries_due_idx;
CREATE INDEX notification_deliveries_due_idx ON notification_deliveries (can_wait, next_attempt_at, id) WHERE status = 'pending';

-- As in 0028, but for what is picked: the ones that cannot wait, then, if the batch has room, the ones that can. The picked ids are an
-- array: joined as rows, the planner takes them for a tenth of the table and reads all of it for each batch of 50.
CREATE OR REPLACE FUNCTION claim_notification_deliveries(p_now timestamptz, p_limit int, p_lease_seconds int, p_claim uuid)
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
  WITH urgent AS MATERIALIZED (
    SELECT nd.id
    FROM public.notification_deliveries nd
    WHERE nd.status = 'pending'
      AND NOT nd.can_wait
      AND nd.next_attempt_at <= p_now
      AND (nd.claimed_until IS NULL OR nd.claimed_until <= p_now)
    ORDER BY nd.next_attempt_at, nd.id
    LIMIT least(greatest(p_limit, 0), 200)
    FOR UPDATE SKIP LOCKED
  ),
  waiting AS MATERIALIZED (
    SELECT nd.id
    FROM public.notification_deliveries nd
    WHERE nd.status = 'pending'
      AND nd.can_wait
      AND nd.next_attempt_at <= p_now
      AND (nd.claimed_until IS NULL OR nd.claimed_until <= p_now)
    ORDER BY nd.next_attempt_at, nd.id
    LIMIT least(greatest(p_limit, 0), 200) - (SELECT count(*) FROM urgent)
    FOR UPDATE SKIP LOCKED
  ),
  claimed AS (
    UPDATE public.notification_deliveries nd
    SET claim_id = p_claim,
        claimed_until = p_now + make_interval(secs => p_lease_seconds),
        attempts = nd.attempts + 1
    WHERE nd.id = ANY (ARRAY(SELECT id FROM urgent UNION ALL SELECT id FROM waiting))
    RETURNING nd.id, nd.tenant_id, nd.notification_id, nd.target, nd.device_id, nd.attempts, nd.next_attempt_at, nd.can_wait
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
  ORDER BY c.can_wait, c.next_attempt_at, c.id;
$$;
