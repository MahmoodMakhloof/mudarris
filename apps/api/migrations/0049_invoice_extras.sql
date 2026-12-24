-- An extra on a month's invoice with a name the family reads: a booklet, a book, a revision class. It is a manual adjustment with a title.
-- One taken off again stays here, dismissed, and its amount is out of the invoice's adjustments_total. The note of an adjustment is the
-- staff's own and no family ever sees it, which is why the name has a column of its own.
ALTER TABLE invoice_adjustments ADD COLUMN title text CHECK (title <> '' AND char_length(title) <= 60);
ALTER TABLE invoice_adjustments ADD CONSTRAINT invoice_adjustments_title_extra CHECK (title IS NULL OR (kind = 'manual' AND delta > 0));
ALTER TABLE invoice_adjustments DROP CONSTRAINT invoice_adjustments_manual_confirmed;
ALTER TABLE invoice_adjustments ADD CONSTRAINT invoice_adjustments_manual_confirmed
  CHECK (kind = 'rules' OR status = 'confirmed' OR (title IS NOT NULL AND status = 'dismissed'));
