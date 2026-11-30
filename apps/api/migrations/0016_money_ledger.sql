-- Phase 2b money ledger: billing calendar, invoices, append-only payment events, student
-- credit balances and money conflicts. All synced. Amounts are numeric(12,2) (EGP, 2 dp).
-- invoices.collected/overpaid/last_reopen_ts/status are a cache derived from the full
-- payment_events ledger by InvoiceLedger.recompute (pure deriveInvoiceState).

-- Partial months (e.g. a holiday month at 0%). A full month (100%) has no row.
-- id = uuid v5 of 'billing_calendar|<YYYY-MM>' (calendarRowId), the feed id.
CREATE TABLE billing_calendar (
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  id uuid NOT NULL,
  percent smallint NOT NULL CHECK (percent BETWEEN 0 AND 100),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (tenant_id, month),
  UNIQUE (tenant_id, id)
);
SELECT public.enable_tenant_rls('billing_calendar');
SELECT public.enable_change_feed('billing_calendar');
GRANT SELECT, INSERT, UPDATE, DELETE ON billing_calendar TO mudarris_app;

-- One invoice per (student, month). id = uuid v5 of 'invoice|<studentId>|<YYYY-MM>' (invoiceId).
CREATE TABLE invoices (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  group_id uuid,
  mode text NOT NULL CHECK (mode IN ('monthly', 'per_session')),
  session_count int CHECK (session_count >= 0),
  pricing jsonb NOT NULL CHECK (jsonb_typeof(pricing) = 'object'),
  gross numeric(12,2) NOT NULL CHECK (gross >= 0),
  discount numeric(12,2) NOT NULL CHECK (discount >= 0 AND discount <= gross),
  adjustments_total numeric(12,2) NOT NULL DEFAULT 0,
  net numeric(12,2) GENERATED ALWAYS AS (gross - discount + adjustments_total) STORED,
  collected numeric(12,2) NOT NULL DEFAULT 0 CHECK (collected >= 0),
  overpaid numeric(12,2) NOT NULL DEFAULT 0 CHECK (overpaid >= 0),
  last_reopen_ts timestamptz,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'partial', 'paid', 'cancelled')),
  issued_on date NOT NULL,
  due_on date NOT NULL,
  origin text NOT NULL CHECK (origin IN ('job', 'payment', 'attendance', 'manual')),
  cancelled_at timestamptz,
  cancel_reason text CHECK (cancel_reason IN ('manual', 'holiday', 'no_sessions')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT invoices_net_non_negative CHECK (gross - discount + adjustments_total >= 0),
  CONSTRAINT invoices_cancel_reason_with_cancel CHECK ((cancelled_at IS NULL) = (cancel_reason IS NULL)),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, student_id, month),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  FOREIGN KEY (tenant_id, group_id) REFERENCES groups (tenant_id, id)
);
CREATE INDEX invoices_month_idx ON invoices (tenant_id, month);
CREATE INDEX invoices_student_idx ON invoices (tenant_id, student_id);
SELECT public.enable_tenant_rls('invoices');
SELECT public.enable_change_feed('invoices');
-- A STORED generated column is NULL in NEW inside BEFORE UPDATE triggers, so the generic
-- touch_updated_at (NEW IS DISTINCT FROM OLD) would see every UPDATE of invoices as a
-- change and bump updated_at and the feed seq. Compare without the generated columns.
-- TG_ARGV = column names to ignore.
CREATE FUNCTION public.touch_updated_at_ignoring() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF (to_jsonb(NEW) - TG_ARGV) IS DISTINCT FROM (to_jsonb(OLD) - TG_ARGV) THEN
    NEW.updated_at := now();
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.touch_updated_at_ignoring() FROM PUBLIC;
DROP TRIGGER sync_touch_updated_at ON invoices;
CREATE TRIGGER sync_touch_updated_at BEFORE UPDATE ON invoices
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at_ignoring('net');
GRANT SELECT, INSERT, UPDATE ON invoices TO mudarris_app;

-- Append-only money ledger. id = the commandId that created the event.
-- payment/credit/refund carry an amount; reopen never does. refund is student-level (no invoice).
CREATE TABLE payment_events (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL,
  invoice_id uuid,
  month text CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  kind text NOT NULL CHECK (kind IN ('payment', 'credit', 'reopen', 'refund')),
  amount numeric(12,2) CHECK (amount > 0),
  method text CHECK (method IN ('cash', 'instapay', 'wallet', 'other')),
  note text,
  client_ts timestamptz NOT NULL,
  effective_ts timestamptz NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  actor_id uuid NOT NULL REFERENCES staff_users(id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT payment_events_amount_unless_reopen CHECK ((kind = 'reopen') = (amount IS NULL)),
  CONSTRAINT payment_events_invoice_unless_refund CHECK ((kind = 'refund') = (invoice_id IS NULL)),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  FOREIGN KEY (tenant_id, invoice_id) REFERENCES invoices (tenant_id, id)
);
CREATE INDEX payment_events_invoice_idx ON payment_events (tenant_id, invoice_id);
CREATE INDEX payment_events_student_idx ON payment_events (tenant_id, student_id);
SELECT public.enable_tenant_rls('payment_events');
SELECT public.enable_change_feed('payment_events');
GRANT SELECT, INSERT ON payment_events TO mudarris_app;

-- Signed credit balance per student (negative = overdrawn). Feed id = student_id.
CREATE TABLE student_credits (
  student_id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  balance numeric(12,2) NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, student_id),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id)
);
SELECT public.enable_tenant_rls('student_credits');
SELECT public.enable_change_feed('student_credits', 'student_id');
GRANT SELECT, INSERT, UPDATE ON student_credits TO mudarris_app;

CREATE TABLE money_conflicts (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  student_id uuid NOT NULL,
  invoice_id uuid,
  kind text NOT NULL CHECK (kind IN ('overpayment', 'voided_payment', 'credit_overdrawn')),
  amount numeric(12,2) NOT NULL CHECK (amount > 0),
  payment_event_id uuid,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
  resolution text CHECK (resolution IN ('acknowledged', 'payment_restored', 'cleared')),
  resolved_by uuid REFERENCES staff_users(id),
  resolved_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT money_conflicts_resolution_when_resolved CHECK ((status = 'open') = (resolution IS NULL)),
  UNIQUE (tenant_id, id),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  FOREIGN KEY (tenant_id, invoice_id) REFERENCES invoices (tenant_id, id),
  FOREIGN KEY (tenant_id, payment_event_id) REFERENCES payment_events (tenant_id, id)
);
CREATE UNIQUE INDEX money_conflicts_open_overpayment ON money_conflicts (tenant_id, invoice_id)
  WHERE status = 'open' AND kind = 'overpayment';
CREATE UNIQUE INDEX money_conflicts_open_credit_overdrawn ON money_conflicts (tenant_id, student_id)
  WHERE status = 'open' AND kind = 'credit_overdrawn';
CREATE INDEX money_conflicts_student_idx ON money_conflicts (tenant_id, student_id);
SELECT public.enable_tenant_rls('money_conflicts');
SELECT public.enable_change_feed('money_conflicts');
GRANT SELECT, INSERT, UPDATE ON money_conflicts TO mudarris_app;
