-- Phase 2b ruling R7: voided_payment conflicts are derived state. A reopen event stores the
-- `collected` its device showed (seen_collected); InvoiceLedger.recompute derives one open
-- voided_payment conflict per invoice from the event set (ledger.unseenVoided), so arrival
-- order never changes it.

ALTER TABLE payment_events ADD COLUMN seen_collected numeric(12,2) CHECK (seen_collected >= 0);
-- No reopen exists outside tests yet; a pre-existing one is treated as having seen nothing
-- (flags everything it voided: the safe side for money).
UPDATE payment_events SET seen_collected = 0 WHERE kind = 'reopen';
ALTER TABLE payment_events ADD CONSTRAINT payment_events_seen_collected_iff_reopen
  CHECK ((kind = 'reopen') = (seen_collected IS NOT NULL));

-- At most one open voided_payment conflict per invoice (like overpayment).
CREATE UNIQUE INDEX money_conflicts_open_voided_payment ON money_conflicts (tenant_id, invoice_id)
  WHERE status = 'open' AND kind = 'voided_payment';
