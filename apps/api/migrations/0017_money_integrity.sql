-- Phase 2b money integrity (ruling R6 (2b)). A money row can never point at another
-- student's invoice (or another month's): the composite FKs carry student_id (and month)
-- so a buggy or hostile write fails in Postgres, not just in the handler. MATCH SIMPLE:
-- a refund (no invoice, no month) and a student-level conflict (no invoice) skip the check.

-- Targets for the student-consistency FKs.
ALTER TABLE invoices ADD CONSTRAINT invoices_tenant_id_student_key UNIQUE (tenant_id, id, student_id);
ALTER TABLE invoices ADD CONSTRAINT invoices_tenant_id_student_month_key UNIQUE (tenant_id, id, student_id, month);
ALTER TABLE payment_events ADD CONSTRAINT payment_events_tenant_id_student_key UNIQUE (tenant_id, id, student_id);

-- An invoice is cancelled iff it carries cancelled_at (and, by 0016, a cancel_reason).
ALTER TABLE invoices ADD CONSTRAINT invoices_cancelled_iff_cancelled_at
  CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL));

-- payment_events: the event's student and month are its invoice's.
ALTER TABLE payment_events ADD CONSTRAINT payment_events_month_iff_invoice
  CHECK ((invoice_id IS NULL) = (month IS NULL));
ALTER TABLE payment_events DROP CONSTRAINT payment_events_tenant_id_invoice_id_fkey;
ALTER TABLE payment_events ADD CONSTRAINT payment_events_invoice_student_month_fkey
  FOREIGN KEY (tenant_id, invoice_id, student_id, month) REFERENCES invoices (tenant_id, id, student_id, month);

-- money_conflicts: an invoice-bound conflict names the invoice's student; a payment-bound one the event's.
ALTER TABLE money_conflicts DROP CONSTRAINT money_conflicts_tenant_id_invoice_id_fkey;
ALTER TABLE money_conflicts ADD CONSTRAINT money_conflicts_invoice_student_fkey
  FOREIGN KEY (tenant_id, invoice_id, student_id) REFERENCES invoices (tenant_id, id, student_id);
ALTER TABLE money_conflicts DROP CONSTRAINT money_conflicts_tenant_id_payment_event_id_fkey;
ALTER TABLE money_conflicts ADD CONSTRAINT money_conflicts_payment_event_student_fkey
  FOREIGN KEY (tenant_id, payment_event_id, student_id) REFERENCES payment_events (tenant_id, id, student_id);
CREATE INDEX money_conflicts_invoice_idx ON money_conflicts (tenant_id, invoice_id);
