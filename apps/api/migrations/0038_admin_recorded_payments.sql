-- Payments the platform admin records by hand (cash, or a bank transfer the owner has checked).
--
-- Until Paymob is open this is the only way a teacher can pay, and it stays useful afterwards. The row goes through
-- the same path as a gateway payment (WebhookService.applyTransaction); only `method` needs two more values.
-- An applied migration is never edited (preflight C7), so 0031's checks are replaced here.
ALTER TABLE billing_payments DROP CONSTRAINT billing_payments_method_check;
ALTER TABLE billing_payments ADD CONSTRAINT billing_payments_method_check
  CHECK (method IN ('card','wallet','instapay','cash','bank_transfer'));

ALTER TABLE subscriptions DROP CONSTRAINT subscriptions_payment_method_check;
ALTER TABLE subscriptions ADD CONSTRAINT subscriptions_payment_method_check
  CHECK (payment_method IN ('card','wallet','instapay','cash','bank_transfer'));
