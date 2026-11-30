-- Phase 2b invoice adjustments (plan Task 7). Two kinds:
--   rules  : a repricing proposal raised when the billing rules change under an invoice that
--            already has money on it (status proposed → confirmed / dismissed / superseded).
--            proposed_* hold what confirming copies into the invoice.
--   manual : the record of an invoice.adjust (always confirmed; the amount lives in
--            invoices.adjustments_total).
-- Synced (feed entity invoice_adjustments). Never deleted.

CREATE TABLE invoice_adjustments (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  invoice_id uuid NOT NULL,
  student_id uuid NOT NULL,
  month text NOT NULL CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  kind text NOT NULL CHECK (kind IN ('rules', 'manual')),
  delta numeric(12,2) NOT NULL CHECK (delta <> 0),
  proposed_pricing jsonb CHECK (proposed_pricing IS NULL OR jsonb_typeof(proposed_pricing) = 'object'),
  proposed_gross numeric(12,2) CHECK (proposed_gross >= 0),
  proposed_discount numeric(12,2) CHECK (proposed_discount >= 0 AND proposed_discount <= proposed_gross),
  reason text NOT NULL CHECK (reason IN ('student_changed', 'group_changed', 'rules_changed', 'calendar_changed', 'manual')),
  note text,
  status text NOT NULL CHECK (status IN ('proposed', 'confirmed', 'dismissed', 'superseded')),
  created_by uuid REFERENCES staff_users(id), -- NULL = system
  decided_by uuid REFERENCES staff_users(id),
  decided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT invoice_adjustments_rules_carry_proposal CHECK ((kind = 'rules') = (proposed_gross IS NOT NULL)),
  CONSTRAINT invoice_adjustments_rules_carry_all_proposed CHECK ((proposed_gross IS NULL) = (proposed_discount IS NULL) AND (proposed_gross IS NULL) = (proposed_pricing IS NULL)),
  CONSTRAINT invoice_adjustments_manual_confirmed CHECK (kind = 'rules' OR status = 'confirmed'),
  CONSTRAINT invoice_adjustments_manual_reason CHECK ((kind = 'manual') = (reason = 'manual')),
  UNIQUE (tenant_id, id),
  -- The adjustment's student and month are its invoice's (R13 + 0017 student consistency).
  FOREIGN KEY (tenant_id, invoice_id, student_id, month) REFERENCES invoices (tenant_id, id, student_id, month)
);
-- At most one open proposal per invoice.
CREATE UNIQUE INDEX invoice_adjustments_one_proposed ON invoice_adjustments (tenant_id, invoice_id) WHERE status = 'proposed';
CREATE INDEX invoice_adjustments_invoice_idx ON invoice_adjustments (tenant_id, invoice_id);
SELECT public.enable_tenant_rls('invoice_adjustments');
SELECT public.enable_change_feed('invoice_adjustments');
GRANT SELECT, INSERT, UPDATE ON invoice_adjustments TO mudarris_app;
