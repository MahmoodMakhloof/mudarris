-- Ruling R11 (Phase 2b Task 8 review): per-session repricing proposals are keyed on pricing,
-- not on the amount delta. A per-session invoice at 0 sessions (e.g. a prepayment) whose price
-- changes must still get a proposal, so a `rules` proposal may carry delta 0. A `manual`
-- adjustment (invoice.adjust) still never has delta 0.
ALTER TABLE invoice_adjustments DROP CONSTRAINT invoice_adjustments_delta_check;
ALTER TABLE invoice_adjustments ADD CONSTRAINT invoice_adjustments_delta_check CHECK (delta <> 0 OR kind = 'rules');
