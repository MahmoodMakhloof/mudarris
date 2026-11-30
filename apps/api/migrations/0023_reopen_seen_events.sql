-- Phase 2b ruling R13 (reopen precision). Supersedes R7's seenCollected window formula, R9's
-- numeric watermark for voided_payment and R12's restore netting.
--
-- * A reopen names the events its device saw (payment_events.seen_event_ids, a jsonb array of
--   uuid strings). seen_collected stays for audit / cross-check only.
-- * voided_payment conflicts are derived per EVENT: a payment event (restores included) is in
--   the conflict iff it is older than the invoice's latest reopen, no reopen later than it lists
--   it, no restore event restores it and no acknowledged conflict lists it. money_conflicts
--   .event_ids is the set the conflict covers.
-- * A restore_payment appends one restore event per event, pointing at it with
--   restores_event_id (same tenant, same invoice); the partial unique index makes each event
--   restorable exactly once.
-- * Acknowledging a voided_payment conflict stores the acknowledged event ids
--   (acknowledged_event_ids) instead of acknowledged_amount, which stays for the student/invoice
--   amount kinds (overpayment, credit_overdrawn: R9 unchanged there).

-- ---- payment_events.seen_event_ids ---------------------------------------------------------
ALTER TABLE payment_events ADD COLUMN seen_event_ids jsonb;
-- No reopen exists outside tests yet; a pre-existing one is treated as having seen nothing
-- (flags everything it voided: the safe side for money).
UPDATE payment_events SET seen_event_ids = '[]'::jsonb WHERE kind = 'reopen';
ALTER TABLE payment_events ADD CONSTRAINT payment_events_seen_event_ids_iff_reopen
  CHECK ((kind = 'reopen') = (seen_event_ids IS NOT NULL));
ALTER TABLE payment_events ADD CONSTRAINT payment_events_seen_event_ids_array
  CHECK (seen_event_ids IS NULL OR (jsonb_typeof(seen_event_ids) = 'array' AND jsonb_array_length(seen_event_ids) <= 200));

-- ---- payment_events.restores_event_id ------------------------------------------------------
ALTER TABLE payment_events ADD COLUMN restores_event_id uuid;
-- Target for the same-invoice FK below.
ALTER TABLE payment_events ADD CONSTRAINT payment_events_tenant_id_invoice_key UNIQUE (tenant_id, id, invoice_id);
-- A restore points at an event of the same tenant and the same invoice (MATCH SIMPLE: NULL skips).
ALTER TABLE payment_events ADD CONSTRAINT payment_events_restores_event_fkey
  FOREIGN KEY (tenant_id, restores_event_id, invoice_id) REFERENCES payment_events (tenant_id, id, invoice_id);
-- Exactly once per restored event.
CREATE UNIQUE INDEX payment_events_restores_event_once ON payment_events (tenant_id, restores_event_id)
  WHERE restores_event_id IS NOT NULL;
-- Only a restore (method 'restore', a payment by 0022) points at an event, and from now on every
-- restore does. NOT VALID: restore rows written before 0023 (tests only) keep a NULL pointer.
ALTER TABLE payment_events ADD CONSTRAINT payment_events_restore_points_at_event
  CHECK ((method IS NOT DISTINCT FROM 'restore') = (restores_event_id IS NOT NULL)) NOT VALID;

-- ---- money_conflicts.event_ids / acknowledged_event_ids -----------------------------------
ALTER TABLE money_conflicts ADD COLUMN event_ids jsonb CHECK (event_ids IS NULL OR jsonb_typeof(event_ids) = 'array');
ALTER TABLE money_conflicts ADD COLUMN acknowledged_event_ids jsonb
  CHECK (acknowledged_event_ids IS NULL OR jsonb_typeof(acknowledged_event_ids) = 'array');

-- voided_payment no longer uses the numeric watermark. A pre-0023 acknowledgement (tests only)
-- becomes an empty event list: the safe side (anything still voided is flagged again).
UPDATE money_conflicts SET acknowledged_event_ids = '[]'::jsonb
  WHERE kind = 'voided_payment' AND resolution = 'acknowledged';
UPDATE money_conflicts SET acknowledged_amount = NULL WHERE kind = 'voided_payment';

ALTER TABLE money_conflicts DROP CONSTRAINT money_conflicts_acknowledged_iff_resolved_by_staff;
-- Amount kinds (R9): a watermark iff resolved by staff.
ALTER TABLE money_conflicts ADD CONSTRAINT money_conflicts_acknowledged_amount_kinds
  CHECK (kind = 'voided_payment'
         OR (acknowledged_amount IS NOT NULL) = (resolution IS NOT NULL AND resolution IN ('acknowledged', 'payment_restored')));
-- voided_payment (R13): never a watermark; acknowledged event ids iff acknowledged.
ALTER TABLE money_conflicts ADD CONSTRAINT money_conflicts_acknowledged_events_voided
  CHECK (CASE WHEN kind = 'voided_payment'
              THEN acknowledged_amount IS NULL AND (acknowledged_event_ids IS NOT NULL) = (resolution IS NOT DISTINCT FROM 'acknowledged')
              ELSE acknowledged_event_ids IS NULL AND event_ids IS NULL END);
