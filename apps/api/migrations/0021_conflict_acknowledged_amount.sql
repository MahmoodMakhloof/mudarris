-- Phase 2b ruling R9: overpayment, voided_payment and credit_overdrawn conflicts are derived
-- state (R7). Resolving one (money_conflict.resolve: acknowledged / payment_restored) records
-- the amount acknowledged; InvoiceLedger.recompute re-opens the kind only when the derived
-- amount grows beyond it. The watermark follows the derived amount down (a smaller amount
-- lowers it), so money that disappears and later reappears is flagged again; it is consumed
-- (set to 0) when a new conflict opens. A 'cleared' conflict never carries one.

ALTER TABLE money_conflicts ADD COLUMN acknowledged_amount numeric(12,2) CHECK (acknowledged_amount >= 0);
ALTER TABLE money_conflicts ADD CONSTRAINT money_conflicts_acknowledged_iff_resolved_by_staff
  CHECK ((acknowledged_amount IS NOT NULL) = (resolution IS NOT NULL AND resolution IN ('acknowledged', 'payment_restored')));

-- At most one live watermark per derived conflict key: the invoice for invoice-bound kinds,
-- the student for credit_overdrawn (invoice_id is null there).
CREATE UNIQUE INDEX money_conflicts_live_acknowledgement ON money_conflicts (tenant_id, kind, coalesce(invoice_id, student_id))
  WHERE acknowledged_amount > 0;
