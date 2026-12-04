# Paymob owner verification checklist

Phase 6 billing was built against Paymob's documented fields and a fake gateway. Nothing below has been run against the real Paymob sandbox.
Do this before `BILLING_GATEWAY=paymob` goes anywhere near production. Spec: `docs/superpowers/specs/2026-12-04-mudarris-growth-design.md` section 15.

**The one file to adjust** if any assumption fails: `apps/api/src/billing/paymob/paymob.adapter.ts` (every unverified spot is tagged `OWNER-VERIFY` in its comments). Its spec is `paymob.adapter.spec.ts` next to it; update the expected fixtures there to the real sandbox payloads.

## 0. Prerequisites (owner)
1. Paymob merchant account with business verification done; sandbox and live keys.
2. Values for `PAYMOB_API_KEY`, `PAYMOB_SECRET_KEY`, `PAYMOB_PUBLIC_KEY`, `PAYMOB_HMAC_SECRET`, `PAYMOB_INTEGRATION_ID_CARD`, `PAYMOB_INTEGRATION_ID_WALLET`, `PAYMOB_INTEGRATION_ID_INSTAPAY`, plus `BILLING_ENC_KEY` and `PUBLIC_BASE_URL` (see `apps/api/.env.example`). Use sandbox values on a staging API first.
3. In the Paymob dashboard, set both callbacks (transaction processed, and card token) to `https://<api-host>/billing/paymob/webhook`. One URL handles both; the adapter tells them apart.
4. Run a staging API with `BILLING_GATEWAY=paymob`. Keep a `psql` session on the staging DB to read `billing_events` and `billing_payments`.

## 1. HMAC field order (transaction callback)
Assumption: `x-hmac` / `hmac` is SHA-512 (key `PAYMOB_HMAC_SECRET`) over the values of these `obj` fields concatenated with no separator, in this exact order (`HMAC_FIELDS`):

`amount_cents, created_at, currency, error_occured, has_parent_transaction, id, integration_id, is_3d_secure, is_auth, is_capture, is_refunded, is_standalone_payment, is_voided, order.id, owner, pending, source_data.pan, source_data.sub_type, source_data.type, success`

Booleans are the strings `true`/`false`; a missing field is the empty string. The hmac is read from the query string, or `body.hmac` as a fallback.
Verify: complete one sandbox card payment, copy the raw callback, and confirm the API accepts it (a `webhook_received` event, no 401). Then repeat for a wallet payment and an InstaPay payment: `source_data.pan` and `sub_type` differ per method.

## 2. Card-token callback and its HMAC (type `TOKEN`)
Assumption: after a card payment with "save card", Paymob sends a second callback with `type: "TOKEN"`, signed over (`CARD_TOKEN_HMAC_FIELDS`):

`card_subtype, created_at, email, id, masked_pan, merchant_id, order_id, token`

Verify:
1. The callback arrives at the same webhook URL and the hmac matches.
2. **`order_id` in the token callback equals the transaction's `order.id`** from the transaction callback of the same payment. The API matches the saved card to the payment by that order id (the token callback usually carries no `merchant_order_id`).
3. Ordering is not guaranteed. If the token callback lands first, expect a `card_token_pending` event; when the transaction callback lands the card is attached (`card_token_attached`). If the transaction callback lands first, `card_token_received` follows. In both cases `billing_cards` ends with one active row (encrypted token, last4, brand) (check the tenant's `auto_renew` flag is what you expect).
4. The plaintext token must appear nowhere: not in `billing_events.payload`, not in `billing_payments.raw`, not in API logs. Grep the logs and both tables for the token string after the test.
5. Failure mode to watch: the sandbox does not send the token callback at all, or sends it without `order_id`. Then no card is saved, renewals cannot auto-charge, and the tenant is told to renew manually. Adjust `parseTokenObj` and the matching in `webhook.service.ts`.

## 3. Extras echo and merchant order id
The intention request sends `merchant_order_id` and `special_reference` (both our `billing_payments.id`) and `extras { tenant_id, payment_id, plan_code, save_card }`.
Assumptions to confirm in the callback: `obj.order.merchant_order_id` equals our payment id (this is what the API matches on); the intention response `id` is the intention id, not the order id, which is why `provider_order_id` is filled only from the first callback. The API does **not** rely on `extras` being echoed; if it is, nothing else changes. If `merchant_order_id` is missing from the callback, payments fall back to the pending reconcile path (slow) and the adapter needs fixing.

## 4. Saved-token (MIT) charge contract
Assumption (`chargeToken`), the classic flow:
1. `POST /api/auth/tokens` with `{ api_key }` returns `{ token }`.
2. `POST /api/ecommerce/orders` with `auth_token`, `amount_cents`, `currency: EGP`, `merchant_order_id` = our payment id, `delivery_needed: false`, `items: []`.
3. `POST /api/acceptance/payment_keys` with `order_id`, `integration_id` = card integration, placeholder billing data.
4. `POST /api/acceptance/payments/pay` with `source: { identifier: <token>, subtype: "TOKEN" }` and `payment_token`. Success when `success` is `true` or `"true"`; `id` is the transaction id.

Verify with a real saved sandbox card (force a renewal: set the sub's `current_period_end` into the past on staging, then run the billing job or wait for the tick):
- The charge succeeds without the customer, the subscription extends once, a transaction callback arrives for the new order and is idempotent (no second extension).
- A declined card (use the sandbox decline test card) leaves the payment `failed`, the sub `past_due`, and sends the payment-failed reminder.
- Whether the charge needs the card integration to be enabled for MIT/recurring on the live account (ask Paymob support). If the API returns an order or key error, the `error` is stored on the payment (`order 4xx` / `payment_key 4xx`).
- Whether Paymob actually answers 200 with `success:false` on decline or an HTTP error; both map to `failed`.

## 5. queryPayment (reconcile)
Assumption (`queryPayment`): `POST /api/ecommerce/orders/transaction_inquiry` with `{ auth_token, merchant_order_id }` returns the transaction object (same shape as callback `obj`); 404 means unknown.
Verify two cases:
1. **Token charges**: after a saved-card charge whose callback you intentionally drop (block the webhook on staging), the reconcile job (pending older than 30 minutes) finds the transaction and settles it. Payment ids of the form `charge:...` are the MIT charges.
2. **Open, unpaid checkouts**: open a checkout, do not pay. The inquiry must return null/404 or an unsuccessful transaction, never an error that is retried every tick. The payment stays pending, a `reconcile_checked` event is written and the row is skipped for an hour, and after 3 days it stops being polled. A checkout abandoned before a URL was issued is failed as `checkout_abandoned` after 2 minutes.
If the inquiry endpoint differs (for example needs the order id instead of merchant order id), change only `queryPayment`.

## 6. Callback ordering and replays
Using the sandbox (or by replaying saved payloads with a valid hmac) confirm:
- A failure callback arriving after the success for the same order does not downgrade or re-extend.
- The same success callback delivered twice produces one extension.
- A callback whose `amount_cents` differs from the payment amount is rejected and writes an `admin_alert` / amount-mismatch event, never an extension.
- Two checkouts opened back to back (double tap) give a 409 `checkout_in_progress`, not two payments.

## 7. InstaPay callback fields
Assumption: an InstaPay (bank transfer) payment arrives as a normal transaction callback whose `source_data.sub_type` contains `instapay`, `bank` or `nbe` and maps to method `instapay` (`methodOf`). Wallet payments contain `wallet`. Verify the real `sub_type` strings for InstaPay and wallet, the callback delay for InstaPay (it can take minutes, hence reconcile), and that no card token is ever created for them (`cardToken` is null for non-card methods; the tenant gets no auto-renew and gets the renewal reminder instead).

## 8. Non-Paymob owner items
1. **Google Play Console, external checkout.** The teacher app opens checkout in the external browser from `SubscriptionPage` and the home banner. Before the first production submission, check Play's current payments policy for subscriptions of a service consumed in the app. If the policy forbids the external link, set `kBillingInAppCta = false` (single flag in the teacher app, referenced from `home_page.dart`, `subscription_page.dart` and `subscription_cubit.dart`): the app then shows plan and status read-only with "subscribe from the website" and no payment CTA. Decide and record the answer before submitting.
2. **Pricing check with 3-5 beta teachers (including Badawy).** Ask willingness to pay at 199 / 399 / 699 EGP per month (annual = 10x), their student counts (limits: Basic 120 students and 1 assistant, Pro 400 and 5, Center unlimited and 15), and whether the 120 / 400 thresholds fit. Record the answers before setting the launch prices. Beta teachers get free months through `POST /admin/tenants/:id/grant-months`.
3. **Email domain SPF/DKIM.** Billing reminders go from `EMAIL_FROM` through Resend. Add the SPF and DKIM records Resend gives for the sending domain, wait for it to show verified, then send a test reminder to Gmail and Outlook and confirm inbox placement (not spam) before go-live.
4. **Egyptian tax and e-invoicing.** Confirm with an accountant whether SaaS subscription receipts require an Egyptian Tax Authority e-invoice/e-receipt, the VAT treatment of 199-699 EGP monthly charges, and whether the Paymob payment receipt suffices. The API issues no tax invoice today; if one is required it is a new feature, not a config change.
5. Approve the product calls made without the owner: trial without a card, annual = 10x, footer not removable, 5-day grace, upgrade without proration.

## 9. Sign-off
Record for each of sections 1-7: pass / adapter fixed (commit sha) / blocked, with the date and the sandbox transaction ids. Only then follow "Going live" in `docs/RUNBOOK.md`.

## Assumed web routes
The web app lives on the `phase5` branch and was not touched in Phase 6. The API and nudge emails assume these routes exist at `PUBLIC_BASE_URL`; check each after the web merge:
- `/plans` (plan comparison, linked from trial nudges)
- `/help/import` (student import guide, linked from the day-1 nudge)
- `/signup?ref=<code>` (signup that keeps the referral code; `GET /join?ref=` on the API redirects here and drops an unknown code)
- `/join` (marketing and family-invite share target; the invite link text points at the public invite code URL built by `ReferralService.linkFor`)
