-- Phase 2b ruling R12: a money_conflict.resolve restore_payment appends a `payment` event with
-- method 'restore'. It is not new cash: it re-adds payment cash a reopen voided unseen, and
-- InvoiceLedger (ledger.unseenVoided) subtracts every restore event from the invoice's derived
-- voided_payment amount, so cash is never restored twice. Only a payment can be a restore.
ALTER TABLE payment_events DROP CONSTRAINT payment_events_method_check;
ALTER TABLE payment_events ADD CONSTRAINT payment_events_method_check
  CHECK (method IN ('cash', 'instapay', 'wallet', 'other', 'restore'));
ALTER TABLE payment_events ADD CONSTRAINT payment_events_restore_is_payment
  CHECK (method IS DISTINCT FROM 'restore' OR kind = 'payment');
