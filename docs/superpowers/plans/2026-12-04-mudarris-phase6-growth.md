# Mudarris Phase 6: Growth, Pricing and Billing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn Mudarris into a paid product: three plans, a Paymob-backed subscription lifecycle (trial, active, past_due, suspended, cancelled), server-side plan limits, two referral loops, onboarding milestones, lifecycle nudges, admin metrics (API only), and the teacher/family app touch points.

**Architecture:** All billing logic lives in a new `apps/api/src/billing` module. Vendor shapes are confined to one adapter behind a `PaymentGateway` interface (a `FakeGateway` serves tests and local dev). A pure state machine (`subscription-machine.ts`) decides transitions from `(subscription, now)`; `SubscriptionService` is the single writer of `subscriptions` and `tenants.status`. Daily work runs on the existing in-process `IntervalRunner` pattern (`apps/api/src/jobs`). Limits and milestones hook into the existing command pipeline (`CommandRegistry.register` / after-apply hooks). The subscription summary rides the change feed as a singleton entity, exactly like `teacher_profiles`.

**Tech Stack:** NestJS 11, Kysely + Postgres (SQL migrations in `apps/api/migrations`), zod, jest/ts-jest, Node `crypto` (HMAC-SHA512, AES-256-GCM); Flutter 3.38 (bloc, go_router, get_it, url_launcher), pure-Dart `packages/mudarris_api`.

**Spec:** `docs/superpowers/specs/2026-12-04-mudarris-growth-design.md` (binding; section numbers below refer to it).

## Global Constraints

- Plans (EGP/month, annual = 10x, charged once upfront): basic 199 / 1,990, pro 399 / 3,990, center 699 / 6,990. Limits (students, assistants): basic 120/1, pro 400/5, center unlimited(null)/15. Trial: 30 days, Pro limits, no card.
- Limits are students and assistants only. LAN exams, Family app, WhatsApp templates are never paywalled. Family app has no payment or account UI of any kind.
- Never block payment, attendance, homework or exam-result commands (any tenant status, any usage). Suspended = read-only for creation (student/assistant/group), never deletion; Family reads stay on; no "teacher unpaid" wording to parents.
- Active student = `students.status = 'active'` and `deleted_at is null`. Assistants = active memberships with role `assistant|supervisor|cashier` (owner excluded).
- Grace: `past_due` for 5 days, full functionality; suspended on day 6. Dunning: expiry-3 reminder, day 0 charge, day 3 retry, day 5 final retry. Renewal reminder 3 days before expiry. Reconcile pending payments older than 30 minutes.
- Referral: one free month each side on the referred teacher's first successful payment; cap 12 months per referrer per rolling 365 days from first reward (referred side is never capped); self-referral guard on owner email, normalised phone, card fingerprint, held as `held_fraud`; one reward per referred tenant.
- Money in integer piasters server-side (`toPiasters`), amounts never taken from the client. Paymob keys and `BILLING_ENC_KEY` are server env only; card tokens AES-256-GCM encrypted at rest, never returned by any endpoint, never logged; webhook `raw` scrubbed of PAN-like fields.
- Timestamps UTC; day arithmetic for periods, dunning and nudges uses `Africa/Cairo` calendar days (`apps/api/src/common/dates.ts` / `egypt.ts` helpers).
- Web items are deferred to the phase5 branch: no web tasks. Admin is API only. Admin auth: see Task 11 (spec conflict note).
- Environment: no Postgres here. Every API task has jest unit tests runnable with `npx jest <path>` (run from `apps/api`) plus `npm run typecheck`; DB-backed tests under `apps/api/test/**` are "written, owner-run" via `npm run test:e2e`. Tools need `export PATH=/opt/homebrew/bin:$PATH`. Flutter: `flutter test` per app/package, `flutter pub get --offline` only, never `flutter build`, never commit `packages/*/pubspec.lock`. No new dependencies (share_plus and url_launcher are already in the teacher app; the family app has url_launcher and `core/url_opener.dart`, so it uses a `wa.me` link).
- Commits end with exactly `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never commit secrets, `.env` or keystores.

## Review Focus

Failure modes the spec implies that no single spec rule names; each has a pinning test in the owning task.
1. A late or replayed Paymob failure callback arriving after the success for the same order must not downgrade or re-extend (Task 4).
2. Teacher double-taps "subscribe" or opens two checkouts: two pending rows must not produce two extensions for one period (Task 4).
3. Limit boundaries: the 120th Basic student is allowed, the 121st is refused; archived/inactive/deleted students and the owner do not count; an offline-queued create past the limit is accepted and flagged, never dropped (Task 5).
4. Day arithmetic around Cairo midnight and DST: a trial created 23:30 UTC (already tomorrow in Cairo) and dunning day counts must follow Cairo calendar days (Task 3).
5. Referral edges: referrer in trial or suspended gets `credit_months` instead of an extension; the cap at 12; a reward must not fire on the referred teacher's second payment, on a failed payment, or on sign-up (Task 7).

---

## File Structure

New (all under `apps/api/src/billing/` unless noted): `plans.ts` (constants + seed values, single source for the migration seed test), `subscription-machine.ts`, `subscription.service.ts`, `plan-limits.service.ts`, `payment-gateway.ts` (interface + `PAYMENT_GATEWAY` token), `fake.gateway.ts`, `paymob/paymob.adapter.ts`, `card-crypto.ts`, `checkout.service.ts`, `webhook.controller.ts`, `webhook.service.ts`, `referral.service.ts`, `onboarding.service.ts`, `billing.controller.ts`, `billing.module.ts`, `billing-summary.feed.ts`; `jobs/billing.job.ts`, `jobs/billing.scheduler.ts`, `jobs/lifecycle.job.ts`, `lifecycle/templates.ts`; `admin/` (`admin.guard.ts`, `admin.controller.ts`, `admin-metrics.service.ts`, `admin.module.ts`); `apps/api/src/tenancy/with-platform.ts`; migration `apps/api/migrations/0031_billing.sql`.

---

### Task 1: Migration 0031, Kysely types, plan seed, trial at signup

**Files:**
- Create: `apps/api/migrations/0031_billing.sql`, `apps/api/src/billing/plans.ts`, `apps/api/src/tenancy/with-platform.ts`
- Modify: `apps/api/src/db/schema.ts` (new table interfaces + register in `DB`; `TenantsTable` gains `referral_code`, `referred_by_tenant_id`, `referral_source`, `signup_ref`, status adds `'cancelled'`; `StudentsTable.over_limit_at: NullableTimestamp`), `apps/api/src/auth/auth.service.ts:44-83` (signup inserts trial subscription + referral code), `apps/api/src/audit/audit.service.ts` (`AUDIT_ACTIONS`)
- Test: `apps/api/src/billing/plans.spec.ts`, `apps/api/test/billing/migration-0031.e2e-spec.ts` (written, owner-run)

**Interfaces:**
- Produces: `PLANS: Record<PlanCode, {nameAr; priceMonthEgp: string; priceYearEgp: string; maxStudents: number|null; maxAssistants: number}>`, `type PlanCode = 'basic'|'pro'|'center'`, `TRIAL_DAYS = 30`, `planPrice(code, interval): string`. `withPlatform<T>(db, fn: (trx) => Promise<T>)`: transaction that does `set_config('app.platform','on',true)` for cross-tenant work (webhook, jobs, admin). Tables per spec §10 with the same column names (`plans`, `subscriptions`, `billing_cards`, `billing_payments`, `billing_events`, `referral_rewards`, `family_invite_links`, `onboarding_milestones`, `lifecycle_events`, `tenant_billing_summary`).

**Design notes (code reality, see Conflicts at the end):** tenants/staff_users have no RLS, but `test/db/migrate.e2e-spec.ts:82` requires every table with a `tenant_id` column to force RLS with a policy mentioning `app.tenant_id`. Billing tables use the `enable_tenant_rls` pattern but with a policy `tenant_id = app.tenant_id OR current_setting('app.platform', true) = 'on'` (so webhook/jobs/admin run under `withPlatform`; mudarris_app has no BYPASSRLS). `plans` has no tenant_id (plain table, SELECT-only grant). `tenant_billing_summary` (PK `tenant_id`) gets `enable_change_feed('tenant_billing_summary','tenant_id')`. The migration also widens `tenants.status` CHECK to include `cancelled`, backfills a trial subscription + referral code + `family_invite_links` row for existing tenants, and adds the unique partial index `subscriptions (tenant_id) WHERE status <> 'cancelled'`.

- [ ] **Step 1: Write failing unit test** `plans.spec.ts`: `expect(planPrice('basic','month')).toBe('199.00')`, `('pro','year')` is `'3990.00'`, `('center','year')` is `'6990.00'`; `PLANS.center.maxStudents` is `null`, `PLANS.basic` limits `120/1`, `PLANS.pro` `400/5`, `PLANS.center.maxAssistants` `15`; `TRIAL_DAYS === 30`; every plan's year price equals 10 x month (parse via `parseMoney`).
- [ ] **Step 2: Run** `cd apps/api && npx jest src/billing/plans.spec.ts` -> FAIL (module missing).
- [ ] **Step 3: Implement** `plans.ts` and `with-platform.ts`; write `0031_billing.sql` (seed inserts the three plans from the same numbers; add a comment that `plans.spec.ts` and the e2e seed test pin them); extend `schema.ts`; add audit actions `billing.subscription_changed`, `billing.payment_recorded`, `billing.webhook_rejected`, `admin.tenant_suspended`, `admin.tenant_restored`, `admin.trial_extended`, `admin.months_granted`, `admin.referral_resolved`, `admin.payment_reconciled`.
- [ ] **Step 4: Signup**: in the same transaction, insert `subscriptions` (status `trial`, plan `pro`, `interval month`, `price_egp 0.00`, `trial_ends_at = now + 30 days`), `tenants.referral_code` (`T-` + 4 Crockford chars, retry on unique violation, helper `newReferralCode()` in `billing/referral-code.ts`), a `family_invite_links` row (`fam_` + 6 chars), and a `tenant_billing_summary` row. Signup body accepts optional `ref` (stored as `signup_ref`; resolution is Task 7). Update unit tests that mock signup if any (`grep -rn "auth.signup" src test`).
- [ ] **Step 5: Run** `npx jest src/billing/plans.spec.ts && npm run typecheck` -> PASS. `migration-0031.e2e-spec.ts` (owner-run): seed rows match `PLANS`; billing tables force RLS; a tenant context sees only its own `subscriptions`; with `app.platform='on'` sees all; second non-cancelled subscription for one tenant violates the partial unique index; `billing_payments.provider_txn_id` unique.
- [ ] **Step 6: Commit** `feat(billing): migration 0031, billing types, plan seed, trial at signup` + trailer.

---

### Task 2: PaymentGateway, FakeGateway, Paymob adapter, card crypto, env

**Files:**
- Create: `apps/api/src/billing/payment-gateway.ts`, `fake.gateway.ts`, `paymob/paymob.adapter.ts`, `card-crypto.ts`, `piasters.ts`
- Modify: `apps/api/src/config/env.ts` (+ `env.spec.ts`)
- Test: `apps/api/src/billing/piasters.spec.ts`, `card-crypto.spec.ts`, `paymob/paymob.adapter.spec.ts`, `fake.gateway.spec.ts`

**Interfaces:**
- Produces:
  ```ts
  export const PAYMENT_GATEWAY = Symbol('PAYMENT_GATEWAY');
  export type PayMethod = 'card' | 'wallet' | 'instapay';
  export interface PaymentGateway {
    createIntention(i: { paymentId: string; tenantId: string; amountPiasters: bigint; currency: 'EGP'; planCode: PlanCode; email: string; saveCard: boolean }): Promise<{ checkoutUrl: string; providerOrderId: string }>;
    chargeToken(i: { paymentId: string; tenantId: string; amountPiasters: bigint; cardToken: string }): Promise<{ status: 'success'|'failed'; providerTxnId: string|null; error?: string }>;
    verifyWebhook(rawBody: string, query: Record<string,string>, headers: Record<string,string>): boolean;
    parseWebhook(rawBody: string): ParsedWebhook;
    queryPayment(paymentId: string): Promise<ParsedWebhook | null>; // for reconcile
  }
  export interface ParsedWebhook { paymentId: string; providerTxnId: string; providerOrderId: string; success: boolean; amountPiasters: bigint; currency: string; method: PayMethod|null; cardToken: {token: string; last4: string; brand: string; fingerprint: string}|null; raw: object /* scrubbed */ }
  ```
  `toPiasters(egp: string): bigint` (reuses `parseMoney`), `encryptToken(plain: string, key: Buffer): string`, `decryptToken(blob: string, key: Buffer): string`. `FakeGateway` exposes `calls`, `nextChargeResult`, `webhookFor(paymentId, {success, amount?, txnId?})` producing a payload that its own `verifyWebhook` accepts (HMAC with a fixed test secret). Env keys (all optional unless `BILLING_GATEWAY=paymob`): `BILLING_GATEWAY` (`fake|paymob`, default `fake`), `PAYMOB_API_KEY`, `PAYMOB_SECRET_KEY`, `PAYMOB_PUBLIC_KEY`, `PAYMOB_HMAC_SECRET`, `PAYMOB_INTEGRATION_ID_CARD/_WALLET/_INSTAPAY`, `BILLING_ENC_KEY` (base64 of 32 bytes, validated like `CODE_ENC_KEY`), `PUBLIC_BASE_URL`, `ADMIN_API_TOKEN` (min 32), `BILLING_JOBS_ENABLED`, `BILLING_JOB_INTERVAL_MS` (default 3,600,000, min 60,000).

- [ ] **Step 1: Failing tests.** `piasters.spec.ts`: `toPiasters('199.00') === 19900n`, `toPiasters('1990.00') === 199000n`, a bare `'1990'` throws (money format). `card-crypto.spec.ts`: round-trip; ciphertext differs per call (random IV); a flipped byte throws; wrong key throws; blob never contains the plaintext. `paymob.adapter.spec.ts` (pure, no network, `fetch` injected): `verifyWebhook` accepts a payload whose HMAC-SHA512 over the ordered field concatenation matches, rejects a one-byte change, rejects a missing `hmac`, uses `timingSafeEqual` (equal-length guard so unequal lengths return false, not throw); `createIntention` sends `amount` in piasters (`19900`), `currency: 'EGP'`, all three integration ids, `merchant_order_id = paymentId`, `extras.tenant_id`, never logs the secret key; `parseWebhook` scrubs any key matching `/pan|card_number|cvv/i` from `raw`. `fake.gateway.spec.ts`: `webhookFor` output verifies and parses to the same ids/amount. `env.spec.ts` additions: `BILLING_GATEWAY=paymob` without `PAYMOB_HMAC_SECRET` fails; bad `BILLING_ENC_KEY` length fails.
- [ ] **Step 2: Run** `npx jest src/billing src/config` -> FAIL.
- [ ] **Step 3: Implement** all files. The HMAC field order is the documented Paymob transaction-processed list, kept as one `const HMAC_FIELDS: readonly string[]` in the adapter with a comment pointing at spec §5.4/§15 (owner sandbox verification). Nothing outside `paymob/` imports Paymob field names.
- [ ] **Step 4: Run** `npx jest src/billing src/config && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(billing): payment gateway interface, fake and Paymob adapter, card crypto` + trailer.

---

### Task 3: Subscription state machine and SubscriptionService

**Files:**
- Create: `apps/api/src/billing/subscription-machine.ts`, `subscription.service.ts`
- Test: `apps/api/src/billing/subscription-machine.spec.ts`, `subscription.service.spec.ts` (fake trx/repo), `apps/api/test/billing/subscription.e2e-spec.ts` (owner-run)

**Interfaces:**
- Consumes: Task 1 types, `PLANS`, `withPlatform`.
- Produces (pure):
  ```ts
  export type SubStatus = 'trial'|'active'|'past_due'|'suspended'|'cancelled';
  export interface SubState { status: SubStatus; planCode: PlanCode; interval: 'month'|'year'; trialEndsAt: Date|null; currentPeriodEnd: Date|null; pastDueSince: Date|null; autoRenew: boolean; cancelAtPeriodEnd: boolean; creditMonths: number; paymentMethod: PayMethod|null }
  export const cairoDay = (d: Date): string; // 'YYYY-MM-DD' in Africa/Cairo
  export const cairoDaysBetween = (from: Date, to: Date): number; // calendar days, DST-safe
  export const addMonthsCairo = (d: Date, months: number): Date; // month-end clamped
  export type DunningAction = 'none'|'reminder'|'charge'|'retry'|'final_retry'|'suspend'|'expire_trial'|'cancel';
  export function dueAction(s: SubState, now: Date): DunningAction;
  export function onPaymentSuccess(s: SubState, p: {planCode; interval; paidAt: Date}): SubState; // new period starts at paidAt (spec 5.1), clears past_due
  export function onRenewalFailure(s: SubState, now: Date): SubState; // -> past_due, pastDueSince = now (idempotent: keeps first value)
  ```
  `SubscriptionService`: `getForTenant(trx, tenantId)`, `applyPayment(trx, tenantId, p)`, `markRenewalFailed(trx, tenantId, now)`, `suspend(trx, tenantId, reason)`, `restore(trx, tenantId)`, `setAutoRenew(...)`, `cancelAtPeriodEnd(...)`, `resume(...)`, `changePlanAtPeriodEnd(...)` (refuses with `downgrade_over_limit` when usage exceeds target limits), `applyCredit(trx, tenantId, months)`. Every method writes `subscriptions`, `tenants.status`, `tenant_billing_summary` and a `billing_events` row in one transaction (single writer).

- [ ] **Step 1: Failing machine tests** (fake clock = plain `Date`): (a) `dueAction` for trial with `trialEndsAt` passed -> `expire_trial`; trial 5 days left -> `none`. (b) active, `currentPeriodEnd` in 3 Cairo days -> `reminder`; on expiry day with `autoRenew` card -> `charge`; `cancelAtPeriodEnd` and expired -> `cancel`. (c) past_due timeline from `pastDueSince = D`: day 0 `none` (charge already tried), day 3 `retry`, day 5 `final_retry`, day 6 `suspend`; days 1, 2, 4 `none`. (d) Review Focus 4: a trial created `2026-12-04T23:30Z` has `cairoDay` `2026-12-05`; its `trialEndsAt` is the end of Cairo day 2027-01-04 (30 Cairo days later, `TRIAL_DAYS` inclusive of the creation day is NOT assumed: pin one rule in the implementation comment and assert both sides of it, `dueAction` is `none` one minute before and `expire_trial` one minute after that instant); `cairoDaysBetween` across the Egypt DST change returns whole days. (e) `onPaymentSuccess` from `suspended`/`past_due`/`trial` -> `active`, period start = `paidAt`, end = +1 month (or +12 for year), `pastDueSince` null; annual price charged once. (f) `addMonthsCairo(Jan 31, 1)` -> Feb 28/29. (g) `creditMonths` is added to `currentPeriodEnd` on activation and zeroed.
- [ ] **Step 2: Run** `npx jest src/billing/subscription-machine.spec.ts` -> FAIL.
- [ ] **Step 3: Implement** the machine (pure, no I/O; retry schedule constants `RENEWAL_REMINDER_DAYS=3`, `GRACE_DAYS=5`, `RETRY_DAYS=[3,5]`, `SUSPEND_DAY=6` exported). Then write `subscription.service.spec.ts` with an in-memory repo double: `applyPayment` updates tenant status to `active` and summary; `markRenewalFailed` twice keeps the first `pastDueSince`; `changePlanAtPeriodEnd` to basic with 130 active students rejects `downgrade_over_limit`; downgrade is stored, not applied, until period end; upgrade is immediate (new period from payment date).
- [ ] **Step 4: Implement** `SubscriptionService`; run `npx jest src/billing && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(billing): subscription state machine and service` + trailer.

---

### Task 4: Checkout endpoint and Paymob webhook (idempotent)

**Files:**
- Create: `apps/api/src/billing/checkout.service.ts`, `webhook.service.ts`, `webhook.controller.ts`, `billing.module.ts`
- Modify: `apps/api/src/app.module.ts` (import `BillingModule`), `apps/api/src/app.setup.ts` (raw-body capture for the webhook route if not already available)
- Test: `apps/api/src/billing/checkout.service.spec.ts`, `webhook.service.spec.ts`, `apps/api/test/billing/webhook.e2e-spec.ts` (owner-run)

**Interfaces:**
- Consumes: Tasks 1-3 (`PAYMENT_GATEWAY`, `SubscriptionService`, `planPrice`, `encryptToken`, `withPlatform`).
- Produces: `CheckoutService.start(actor: AccessClaims, body: {planCode: PlanCode; interval: 'month'|'year'}): Promise<{checkoutUrl: string; paymentId: string}>` (owner role only: 403 `forbidden` otherwise); `WebhookService.handle(rawBody: string, query, headers): Promise<{status: 'processed'|'duplicate'|'rejected'}>`; routes `POST /billing/checkout` (staff JWT, owner) and `POST /billing/paymob/webhook` (`@Public()`, always 200 after a valid verified payload, 401 on bad HMAC; throttled by IP).

- [ ] **Step 1: Failing checkout tests** (FakeGateway + in-memory repo): amount comes from `PLANS` (client-sent `amount` ignored; zod `.strict()` rejects it); `basic/year` stamps a `pending` payment of `1990.00` and the gateway receives `199000n`; Review Focus 2: a second `start` for the same tenant+plan+interval within 30 minutes returns the existing pending payment id, not a second row; an upgrade while active creates `kind='upgrade'`; checkout is refused (`409 downgrade_over_limit`-style `plan_change_blocked`) when target limits are below current usage.
- [ ] **Step 2: Failing webhook tests** (`webhook.service.spec.ts`): valid success -> payment `success`, subscription active, one `billing_events` row, card token stored encrypted (`provider_token !== plain`, `decryptToken` returns plain, `last4` stored); replay of the same `providerTxnId` -> `duplicate`, subscription end unchanged (no double extension); bad HMAC -> `rejected`, nothing written, `billing.webhook_rejected` audited; amount mismatch (`19900n` expected, `29900n` received) -> payment `failed` with `error='amount_mismatch'`, subscription not activated, admin alert event written; unknown `merchant_order_id` -> `rejected` (still 200 to stop retries, logged); Review Focus 1: failure callback with a new txn id after the order is already `success` -> ignored, status stays `success`; a success arriving after a recorded failure for the same order -> accepted (Paymob can retry) and activates once; renewal-kind failure -> `past_due` via `markRenewalFailed`; first-payment failure -> state unchanged.
- [ ] **Step 3: Run** `npx jest src/billing/checkout.service.spec.ts src/billing/webhook.service.spec.ts` -> FAIL.
- [ ] **Step 4: Implement.** Webhook runs in `withPlatform`; idempotency via `INSERT ... ON CONFLICT (provider_txn_id) DO NOTHING` returning rowcount; activation, card save and `billing_events` in that one transaction; after commit call `ReferralService.onFirstPayment` (Task 7, injected via an optional hook interface `PaymentSucceededHook` so this task compiles before Task 7; Task 7 registers it).
- [ ] **Step 5: Run** `npx jest src/billing && npm run typecheck` -> PASS. `webhook.e2e-spec.ts` (owner-run): same cases through HTTP with supertest and the FakeGateway bound by `BILLING_GATEWAY=fake`; an unauthenticated POST with a valid HMAC works, without it returns 401.
- [ ] **Step 6: Commit** `feat(billing): checkout and idempotent Paymob webhook` + trailer.

---

### Task 5: PlanLimitsService, enforcement, over-limit flag, billing summary feed

**Files:**
- Create: `apps/api/src/billing/plan-limits.service.ts`, `billing-summary.feed.ts`
- Modify: `apps/api/src/students/student.commands.ts:93-101` (`student.create` apply), `apps/api/src/staff/staff.service.ts:38` (`create` = assistant invite), `apps/api/src/groups/group.commands.ts` (group create), `apps/api/src/notifications/kinds.ts` (staff kind `plan_limit`), `apps/api/src/notifications/copy.ts`
- Test: `apps/api/src/billing/plan-limits.service.spec.ts`, `apps/api/test/billing/limits.e2e-spec.ts` (owner-run)

**Interfaces:**
- Consumes: `SubscriptionService.getForTenant`, `PLANS`, `CommandRejection`, `AccessClaims`.
- Produces:
  ```ts
  export type LimitedResource = 'student' | 'assistant';
  export class PlanLimitsService {
    usage(trx, tenantId): Promise<{ students: number; assistants: number }>;
    limitsFor(trx, tenantId): Promise<{ maxStudents: number|null; maxAssistants: number; status: SubStatus }>;
    assertCanCreate(trx, tenantId, resource: LimitedResource | 'group', opts?: { offline?: boolean }): Promise<{ overLimit: boolean }>;
  }
  ```
  Errors: `ApiError 402`-style structured body `{code:'plan_limit_reached', resource, limit, used, upgrade_hint}` over REST (`apiError(403, ...)` shape reused from `common/api-error.ts`; code string is the contract) and `CommandRejection('plan_limit_reached' | 'subscription_suspended')` in commands. A command is "offline" when `ctx.clientTs` is more than 60 seconds before server time (documented constant `OFFLINE_SKEW_MS`).

- [ ] **Step 1: Failing unit tests** (fake counts): Basic with 119 active -> allowed; 120 active -> `student` create refused with `{limit:120, used:120}` (Review Focus 3: 120th student allowed means used=119 passes); Pro 399 -> allowed, 400 -> refused; Center `maxStudents null` never refused; assistants: Basic 1 used -> refused, owner excluded from the count, `disabled` memberships excluded; trial uses Pro limits; `suspended` -> `subscription_suspended` for student, assistant and group; offline create past limit -> `{overLimit:true}` and no throw (but `subscription_suspended` still rejects); counting excludes `inactive`, `suspended` students and `deleted_at` rows; after flagged creates, a new online create stays refused until usage < limit; archiving (set `inactive`) frees a seat.
- [ ] **Step 2: Run** `npx jest src/billing/plan-limits.service.spec.ts` -> FAIL.
- [ ] **Step 3: Implement** the service (one query for counts; limits from `subscriptions` joined to `plans`, trial -> `pro`). Wire: `student.create` calls `assertCanCreate`, then sets `students.over_limit_at = now` when `overLimit` and enqueues a staff alert «تجاوزت حد خطتك» (`dedupeKey plan_limit|<yyyy-mm-dd Cairo>`). `StaffService.create` calls it for roles other than owner. Group create calls it for `suspended` only. Payment, attendance, homework and exam-result handlers are untouched; add a regression unit test in `plan-limits.service.spec.ts` that `assertCanCreate` is not referenced by those command files (`fs.readFileSync` grep assertion, cheap guard for the anti-goal).
- [ ] **Step 4: Summary feed.** `billing-summary.feed.ts` registers `FeedEntity { entity: 'tenant_billing_summary', permission: null, load }` returning camelCase `{id: tenantId, planCode, status, trialEndsAt, currentPeriodEnd, cancelAtPeriodEnd, pastDueSince, maxStudents, maxAssistants}` (no usage: usage would churn the feed; the app counts local students, assistants come from `GET /billing/subscription`). Test in `plan-limits.service.spec.ts` or `billing-summary.feed.spec.ts`: view shape and that `maxStudents` is `null` for center.
- [ ] **Step 5: Run** `npx jest src/billing src/students src/staff && npm run typecheck` -> PASS. Owner-run e2e: offline-flagged create persists with `over_limit_at` set; online create returns the structured error; suspended tenant can still `payment.record`, `attendance.mark`.
- [ ] **Step 6: Commit** `feat(billing): plan limits enforcement, over-limit flag, summary feed` + trailer.

---

### Task 6: Daily jobs: trial expiry, renewals and dunning, reconcile

**Files:**
- Create: `apps/api/src/jobs/billing.job.ts`, `billing.scheduler.ts`
- Modify: `apps/api/src/jobs/jobs.module.ts`
- Test: `apps/api/src/jobs/billing.job.spec.ts`, `apps/api/test/jobs/billing-job.e2e-spec.ts` (owner-run)

**Interfaces:**
- Consumes: `dueAction`, `SubscriptionService`, `PaymentGateway`, `decryptToken`, `EMAIL_SENDER`, `NotificationService` (staff alert), `CLOCK`.
- Produces: `BillingJob.runOnce(now: Date, opts?: {dryRun?: boolean}): Promise<{trialsExpired: number; charged: number; reminded: number; retried: number; suspended: number; reconciled: number; failed: string[]}>`. `BillingScheduler` mirrors `retention.scheduler.ts` (env `BILLING_JOBS_ENABLED`, `BILLING_JOB_INTERVAL_MS`; hourly tick, the job itself gates daily actions on the Cairo day and `billing_events` dedupe so a tick never double-acts). `reconcilePending(now)` re-queries `billing_payments` still `pending` older than 30 minutes through `gateway.queryPayment` and feeds the result into `WebhookService.handle`-equivalent logic.

- [ ] **Step 1: Failing tests** with FakeGateway, in-memory repo, fake clock stepping through the timeline for one card+auto_renew subscription: expiry-3 -> reminder email + alert, no charge; expiry day -> exactly one `renewal` payment charged from the stored token (decrypted), success -> extended; failing charge -> `past_due` + email "update payment"; day 3 -> retry charge; day 5 -> final retry + "last day" notice; day 6 -> `suspended`; running `runOnce` twice the same Cairo day charges once; wallet/InstaPay subscription at expiry-3 gets a fresh intention and an email containing `checkoutUrl`, and is never charged by token; trial day 30 with no payment -> `suspended`, trial with a payment is untouched; `dryRun` returns counts and writes no payments; one subscription's gateway exception goes to `failed[]` and the batch continues; `cancelAtPeriodEnd` expired -> `cancelled` and `tenants.status` mirrors; reconcile: pending 31 minutes old with a successful gateway answer -> activates; pending 29 minutes -> untouched; reconcile of an already-successful txn is a no-op.
- [ ] **Step 2: Run** `npx jest src/jobs/billing.job.spec.ts` -> FAIL.
- [ ] **Step 3: Implement** job and scheduler; each subscription in its own `withPlatform` transaction inside try/catch; `merchant_order_id` for renewals is the new `billing_payments.id` (`kind='renewal'`).
- [ ] **Step 4: Run** `npx jest src/jobs && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(billing): trial expiry, renewal, dunning and reconcile jobs` + trailer.

---

### Task 7: Referral codes, attribution, rewards, family invite link

**Files:**
- Create: `apps/api/src/billing/referral.service.ts`, `referral.controller.ts` (`GET /join`, `GET /family/invite-link` lives in the family module, see below)
- Modify: `apps/api/src/auth/auth.service.ts` and `auth.controller.ts:23-28` (signup schema `ref: z.string().trim().max(40).optional()`), `apps/api/src/family/family.controller.ts` (add route), `apps/api/src/family/family.module.ts`, `billing.module.ts` (register the `PaymentSucceededHook`)
- Test: `apps/api/src/billing/referral.service.spec.ts`, `apps/api/test/billing/referral.e2e-spec.ts` (owner-run)

**Interfaces:**
- Consumes: `SubscriptionService.applyCredit`, `addMonthsCairo`, `FamilyContext` from `family-auth.guard.ts`, `canonicalEgyptPhone` (`common/egypt.ts`), `teacher_profiles.contact_phone`.
- Produces: `ReferralService.resolveRef(trx, ref: string|undefined): Promise<{referrerTenantId: string; source: 'teacher'|'family'|'page'} | null>` (`T-XXXX` -> teacher, `fam_xxxxxx` -> family, `src=page` handled by caller), `onFirstPayment(paymentId): Promise<void>`, `summary(tenantId): Promise<{code; link; familyInviteLink; rewards[]; monthsGrantedThisYear; capRemaining}>`. `GET /join?ref=` (`@Public()`, throttled) validates the ref and 302s to `${PUBLIC_BASE_URL}/signup?ref=<ref>` (unknown refs still redirect without the param, never reveal validity). `GET /family/invite-link` (family auth) returns `{text, url}` where `url = ${PUBLIC_BASE_URL}/join?ref=fam_<code>` and the Arabic share text; no student, device or access-code data in the payload.

- [ ] **Step 1: Failing tests** (fake repo): attribution at signup is immutable (`referred_by_tenant_id`, `referral_source`, `signup_ref` set once; a second call cannot change them); unknown ref -> signup still succeeds with null attribution. Rewards: referred teacher's first success -> both tenants +1 month (`currentPeriodEnd` extended by one Cairo month) and a `granted` row with `trigger_payment_id`; a second payment by the same referred teacher grants nothing (`referred_tenant_id` UNIQUE); a failed payment, a trial start, or sign-up grants nothing; Review Focus 5: referrer in `trial` or `suspended` gets `credit_months += 1`, not an extension, and the credit is applied at its next activation (assert via `applyPayment`); family-sourced reward goes to the inviting tenant and the referred teacher still gets his month; cap: referrer with 12 granted months inside 365 days from the first reward -> referrer side `capped` (months 0), referred side still +1; the 366th day after the first reward starts a new window; self-referral: same owner email, same `canonicalEgyptPhone` (`+201001234567` vs `01001234567`), or same `fingerprint_hash` -> `held_fraud`, no extension for either side. `GET /family/invite-link` view test: no key named like `student|device|code|name` in the response.
- [ ] **Step 2: Run** `npx jest src/billing/referral.service.spec.ts` -> FAIL.
- [ ] **Step 3: Implement** and register as the webhook's `PaymentSucceededHook` (runs after the payment's own transaction, in its own `withPlatform` transaction so a reward failure never undoes a payment; failures logged and retried by the reconcile job via an unprocessed-rewards scan keyed on `referral_rewards.status = 'pending'`).
- [ ] **Step 4: Run** `npx jest src/billing src/family src/auth && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(growth): referral codes, attribution, rewards and family invite link` + trailer.

---

### Task 8: Onboarding milestones as command side effects

**Files:**
- Create: `apps/api/src/billing/onboarding.service.ts`
- Modify: `apps/api/src/billing/billing.module.ts` (register after-apply hooks via `CommandRegistry` hook API used by `money.hooks.ts`), `apps/api/src/access-codes/access-codes.service.ts` and `apps/api/src/family/family-redeem.controller.ts` (milestone call-sites), `invoice-job` / `invoice.commands.ts` call-site for first invoice
- Test: `apps/api/src/billing/onboarding.service.spec.ts`, `apps/api/test/billing/onboarding.e2e-spec.ts` (owner-run)

**Interfaces:**
- Produces: `MILESTONE_KEYS = ['group_created','students_added','attendance_taken','invoices_issued','family_code_shared','family_code_redeemed'] as const`; `OnboardingService.reach(trx, tenantId, key, now): Promise<boolean>` (`INSERT ... ON CONFLICT DO NOTHING`, true when newly reached); `OnboardingService.checklist(trx, tenantId): Promise<{key; reachedAt: string|null}[]>` (the five checklist items in the spec's order; redeemed also marks `family_code_shared`). `students_added` is reached when active students >= 5.

- [ ] **Step 1: Failing tests**: `group.create` -> `group_created`; 4 students -> not reached, 5th -> reached; `attendance.mark` -> `attendance_taken`; first invoice generated -> `invoices_issued`; access code shown/copied/rotated -> `family_code_shared`; first `family_device` registered -> `family_code_redeemed` and implies shared; `reach` twice keeps the original `reached_at`; a rejected command (hook throws before) writes no milestone (hooks run inside the command savepoint); replay never re-runs hooks (documented in `command.types.ts`, assert via registry spec double).
- [ ] **Step 2: Run** `npx jest src/billing/onboarding.service.spec.ts` -> FAIL.
- [ ] **Step 3: Implement** the service and hooks (hooks for `group.create`, `student.create`, `attendance.mark`; direct calls where no command exists). The checklist is exposed by Task 10's `GET /billing/onboarding`.
- [ ] **Step 4: Run** `npx jest src/billing src/groups src/sessions && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(growth): server-tracked onboarding milestones` + trailer.

---

### Task 9: Lifecycle nudges and Arabic templates

**Files:**
- Create: `apps/api/src/jobs/lifecycle.job.ts`, `apps/api/src/billing/lifecycle/templates.ts`
- Modify: `apps/api/src/jobs/billing.scheduler.ts` (run the nudge pass after the billing pass), `apps/api/src/notifications/kinds.ts` (staff kind `billing_notice`)
- Test: `apps/api/src/billing/lifecycle/templates.spec.ts`, `apps/api/src/jobs/lifecycle.job.spec.ts`

**Interfaces:**
- Produces: `type NudgeKind = 'trial_d1'|'trial_d7'|'trial_d25'|'trial_d29'|'trial_expired'|'renewal_m3'|'past_due_d0'|'past_due_d3'|'past_due_d5'|'winback_d7'|'winback_d30'`; `renderNudge(kind, ctx: {honorific: string; daysLeft?: number; milestonesDone?: number; missingStep?: string; plansUrl: string; checkoutUrl?: string; referralLink?: string}): {subject: string; title: string; body: string}`; `LifecycleJob.runOnce(now: Date): Promise<{sent: number; skipped: number; failed: string[]}>`. Dedupe key `(tenant_id, kind, period_key)` where `period_key` is the trial id or the subscription period end date.

- [ ] **Step 1: Failing tests.** Templates: every kind renders non-empty Arabic (`/[؀-ۿ]/`), `trial_d7` states "X of 5" using `milestonesDone`, `trial_d25` mentions 5 days and the referral link, `trial_expired` says data is safe and money/attendance still work, parent-facing wording never appears (no parent notification is produced); no template contains an unreplaced `{` placeholder. Job (fake clock + in-memory repo): day-1 tenant gets `trial_d1` once; running twice sends once (UNIQUE dedupe); trial day 25 and 29 correct by Cairo day; `trial_d7` is skipped when all five milestones are done; converted trial (active) gets no trial nudges; suspended +7 and +30 days -> `winback_*`; a failing email for one tenant lands in `failed[]` and the rest continue; in-app alert enqueued alongside email (`NotificationService.enqueue` staff kind `billing_notice`).
- [ ] **Step 2: Run** `npx jest src/billing/lifecycle src/jobs/lifecycle.job.spec.ts` -> FAIL.
- [ ] **Step 3: Implement.** Email via `EMAIL_SENDER` to the owner's email; copy as code templates with the teacher honorific from `notifications/copy.ts` `TeacherVoice`.
- [ ] **Step 4: Run** `npx jest src/jobs src/billing && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(growth): lifecycle nudge job with Arabic templates` + trailer.

---

### Task 10: Billing read and settings endpoints

**Files:**
- Create: `apps/api/src/billing/billing.controller.ts`
- Modify: `apps/api/src/billing/billing.module.ts`
- Test: `apps/api/src/billing/billing.controller.spec.ts` (controller with fake services), `apps/api/test/billing/billing-endpoints.e2e-spec.ts` (owner-run)

**Interfaces:**
- Produces, all under `@Controller('billing')`: `GET /billing/subscription` (any staff; card `last4`/`brand` only when `actor.role === 'owner'`; includes `usage {students, assistants}`, limits, `daysLeft` in Cairo days, `autoRenew`, `paymentMethod`, `creditMonths`); `GET /billing/plans` (`@Public()`, active plans only, no internal columns); `GET /billing/payments` (owner, newest first, never `raw`); `GET /billing/onboarding`; `GET /billing/referral`; `POST /billing/auto-renew {enabled: boolean}` (409 `no_saved_card` when enabling without an active card); `POST /billing/cancel`; `POST /billing/resume`. Owner-only mutations return 403 `forbidden` for other roles.

- [ ] **Step 1: Failing tests**: assistant calling `GET /billing/subscription` gets no `card` key; owner gets `last4`, never `provider_token` (assert the serialized JSON string does not contain the token or the word `provider_token`); `daysLeft` for `currentPeriodEnd` = now + 2 Cairo days is `2`; plans payload lists exactly basic/pro/center with prices `"199.00"`, `"399.00"`, `"699.00"` and `maxStudents` `null` for center; `payments` omits `raw`; `auto-renew` true without a card -> 409; `cancel` sets `cancel_at_period_end` and the tenant stays `active`; `resume` clears it; `cancel` on a suspended tenant is a no-op 200.
- [ ] **Step 2: Run** `npx jest src/billing/billing.controller.spec.ts` -> FAIL.
- [ ] **Step 3: Implement** with zod `.strict()` bodies via `parseBody`; permission guard: reuse `AuthenticatedOnly` plus an in-handler owner check helper `requireOwner(actor)` in `billing/owner.ts`.
- [ ] **Step 4: Run** `npx jest src/billing && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(billing): subscription, plans, payments, referral and settings endpoints` + trailer.

---

### Task 11: Admin endpoints and metrics

**Files:**
- Create: `apps/api/src/admin/admin.guard.ts`, `admin.controller.ts`, `admin-metrics.service.ts`, `admin.module.ts`
- Modify: `apps/api/src/app.module.ts`
- Test: `apps/api/src/admin/admin.guard.spec.ts`, `admin-metrics.service.spec.ts`, `apps/api/test/admin/admin.e2e-spec.ts` (owner-run)

**Interfaces:**
- Consumes: `SubscriptionService`, `CheckoutService`/`PaymentGateway.queryPayment`, `AuditService.record`.
- Produces: `AdminGuard` (`@Public()` to skip staff JWT, then constant-time compare of `Authorization: Bearer <ADMIN_API_TOKEN>` to env; 401 otherwise; TOTP is deferred to the admin-web phase, see Conflicts). Pure `mrrPiasters(subs: {status; interval; priceEgp: string}[]): bigint` (active only; annual divided by 12 in piasters, rounded half-up), `funnel(rows)`. Routes per spec §11: `GET /admin/tenants?plan=&state=&q=`, `GET /admin/tenants/:id`, `POST /admin/tenants/:id/suspend|restore`, `POST /admin/tenants/:id/extend-trial {days}`, `POST /admin/tenants/:id/grant-months {months, reason}`, `GET /admin/metrics/mrr`, `GET /admin/metrics/funnel?from=&to=`, `GET /admin/referrals`, `POST /admin/referrals/:id/resolve {grant|reject}`, `GET /admin/billing/payments`, `POST /admin/billing/payments/:id/reconcile`. Every mutation writes an audit row (`admin.*` actions from Task 1) with `reason`.

- [ ] **Step 1: Failing tests**: guard rejects missing/short/wrong token and accepts the exact one (length-mismatch path does not throw); `mrrPiasters`: one active pro-monthly (399) + one active basic-annual (1990/12 = 165.83 -> 16583n) = `55483n`; trial, past_due, suspended, cancelled contribute 0 (spec: active only); metrics return `newMrr`, `churnedMrr`, `expansion`, `net` from event rows (fixture of 4 events); funnel counts sign-ups then each milestone then trial-to-paid by cohort week; `grant-months` requires a non-empty `reason` and calls `applyCredit`/extension accordingly; `extend-trial {days: 0}` and negative days are rejected; `resolve grant` on a `held_fraud` row grants once and a second resolve is 409; `reconcile` on a non-pending payment is a no-op.
- [ ] **Step 2: Run** `npx jest src/admin` -> FAIL.
- [ ] **Step 3: Implement** (all reads under `withPlatform`).
- [ ] **Step 4: Run** `npx jest src/admin && npm run typecheck` -> PASS.
- [ ] **Step 5: Commit** `feat(admin): billing admin endpoints, MRR and funnel metrics` + trailer.

---

### Task 12: `mudarris_api` Dart client additions

**Files:**
- Create: `packages/mudarris_api/lib/src/staff/billing_api.dart`, `packages/mudarris_api/lib/src/feed/billing_summary.dart`
- Modify: `packages/mudarris_api/lib/mudarris_api.dart` (exports), `packages/mudarris_api/lib/src/feed/feed_entities.dart` (register `tenant_billing_summary`), `packages/mudarris_api/lib/src/family/family_api.dart` (`inviteLink()`), `packages/mudarris_api/lib/src/testing/fake_api.dart` and `fake_sync_server.dart`
- Test: `packages/mudarris_api/test/staff/billing_api_test.dart`, `packages/mudarris_api/test/feed/billing_summary_test.dart`, `packages/mudarris_api/test/family/family_api_test.dart` (extend)

**Interfaces:**
- Produces: `class BillingApi { BillingApi(ApiClient); Future<SubscriptionInfo> subscription(); Future<List<PlanInfo>> plans(); Future<CheckoutSession> checkout(String planCode, String interval); Future<List<PaymentRow>> payments(); Future<Onboarding> onboarding(); Future<ReferralInfo> referral(); Future<void> setAutoRenew(bool); Future<void> cancel(); Future<void> resume(); }`, `class BillingSummary` (feed row: `planCode`, `status` enum with `unknown` fallback, `trialEndsAt`, `currentPeriodEnd`, `cancelAtPeriodEnd`, `pastDueSince`, `maxStudents` nullable, `maxAssistants`), `FamilyApi.inviteLink(): Future<InviteLink>` (`text`, `url`), `ApiException.isPlanLimit` / `isSuspended` getters on the `code` values `plan_limit_reached` / `subscription_suspended`.

- [ ] **Step 1: Failing tests** (`flutter test` in `packages/mudarris_api`, fake HTTP client already used by existing tests): `subscription()` parses `maxStudents: null` as unlimited and an unknown status string as `unknown` (forward-compatible); `checkout('pro','year')` POSTs `{"plan_code":"pro","interval":"year"}` to `/billing/checkout` (snake_case as the spec defines) and returns the URL; `plan_limit_reached` error body exposes `resource`, `limit`, `used`; `BillingSummary.fromJson` round-trip; feed registry decodes the new entity; `inviteLink()` GETs `/family/invite-link` with the Family auth header.
- [ ] **Step 2: Run** `export PATH=/opt/homebrew/bin:$PATH && cd packages/mudarris_api && flutter test` -> FAIL.
- [ ] **Step 3: Implement** models and API; check offline resolvability first: `flutter pub get --offline` in `packages/mudarris_api` (no new deps, so it must succeed; if it fails because the pub cache is empty, stop and report to the owner rather than going online). Do not commit `pubspec.lock`.
- [ ] **Step 4: Run** `flutter test` -> PASS.
- [ ] **Step 5: Commit** `feat(api-client): billing, summary feed and family invite link` + trailer.

---

### Task 13: Teacher app: subscription screen, home banners and checklist, limit sheet

**Files:**
- Create: `apps/teacher/lib/features/subscription/` (`subscription_cubit.dart`, `subscription_page.dart`, `plans_sheet.dart`, `usage_bar.dart`, `upgrade_sheet.dart`, `subscription_routes.dart`), `apps/teacher/lib/data/repos/billing_repository.dart`
- Modify: `apps/teacher/lib/data/db/tables.dart` + `schema.dart` (local `tenant_billing_summary` table; bump `schemaVersion` to 2 with an `onUpgrade` step), feed applier registration under `apps/teacher/lib/data/sync/`, `apps/teacher/lib/features/home/home_page.dart` and `home_cubit.dart` (banner + checklist card), `apps/teacher/lib/features/settings/settings_page.dart` (entry «الاشتراك»), `apps/teacher/lib/app/router.dart`, `apps/teacher/lib/app/di.dart`, `apps/teacher/lib/features/students/` create flow and `features/staff/staff_form_page.dart` + `staff_errors.dart` (open `UpgradeSheet` on `isPlanLimit`/`isSuspended`), `apps/teacher/lib/features/sync/sync_status_page.dart` («أُنشئ بعد تجاوز الحد» flag), l10n ARB files under `apps/teacher/lib/l10n`
- Test: `apps/teacher/test/features/subscription/subscription_cubit_test.dart`, `usage_bar_test.dart`, `subscription_page_test.dart`, `apps/teacher/test/features/home/home_banner_test.dart`, `apps/teacher/test/data/billing_summary_apply_test.dart`

**Interfaces:**
- Consumes: Task 12 (`BillingApi`, `BillingSummary`, `ApiException.isPlanLimit`), existing `url_launcher` and `share_plus`, brand tokens from `mudarris_design`.
- Produces: `SubscriptionCubit(BillingRepository, UrlOpener)` with states `loading|ready(info, summary, offline)|error`; `usageTone(used, limit): UsageTone {normal, amber, red}` (amber at >= 80%, red at 100%, `limit == null` is always normal); `HomeBillingBanner` widget variants `trial(daysLeft)|pastDue|suspended`; `UpgradeSheet.show(context, PlanLimitInfo)`. Checkout opens `checkoutUrl` through the external browser (`LaunchMode.externalApplication`) and refreshes on `AppLifecycleState.resumed`.

- [ ] **Step 1: Failing tests**: `usageTone(96, 120)` amber, `(120,120)` red, `(10,null)` normal, `(0,0)` does not divide by zero; cubit offline: `ready` built from the cached feed row with `offline: true` and the upgrade button disabled with a connectivity hint; `checkout()` calls the opener with `externalApplication` mode and refetches subscription on resume; banner shows «باقي ٥ أيام» style trial text with Western digits per the app's digit rule (use the existing digit helper, assert the exact existing convention), `past_due` shows pay-now, `suspended` text says data is safe and contains no creation-blocking jargon; checklist card hidden when all five milestones reached, shows `X/5`; creating a student when the API returns `plan_limit_reached` opens the sheet (widget test with fake API) and the local outbox row is kept if the command had already been queued (never dropped); feed apply test: `tenant_billing_summary` row upserts and survives the `schemaVersion` 1 -> 2 migration test pattern already in `test/data`.
- [ ] **Step 2: Run** `export PATH=/opt/homebrew/bin:$PATH && cd apps/teacher && flutter pub get --offline && flutter test test/features/subscription test/features/home test/data/billing_summary_apply_test.dart` -> FAIL (if `pub get --offline` fails, stop and report).
- [ ] **Step 3: Implement.** Copy is Arabic in ARB; plan comparison sheet reads `GET /billing/plans`, falls back to the cached summary limits when offline. Google Play mitigation hook (spec §14): `kBillingInAppCta` const in `subscription_routes.dart`, default true, so the CTA can be flipped to a status-only view without code churn.
- [ ] **Step 4: Run** `flutter test` (whole app) and `flutter analyze` -> PASS (note any failure that already existed on this branch before the change instead of fixing unrelated tests).
- [ ] **Step 5: Commit** `feat(teacher): subscription screen, billing banners, onboarding checklist, limit sheet` + trailer.

---

### Task 14: Family app «ادعُ مدرس تاني»

**Files:**
- Create: `apps/family/lib/features/teacher/invite_teacher_button.dart`, `apps/family/lib/data/invite_link_repository.dart`
- Modify: `apps/family/lib/features/teacher/teacher_page.dart`, `apps/family/lib/app/di.dart`, `apps/family/lib/core/url_opener.dart` (only if a `wa.me` helper is missing), l10n ARB
- Test: `apps/family/test/features/teacher/invite_teacher_button_test.dart`, `apps/family/test/data/invite_link_repository_test.dart`

**Interfaces:**
- Consumes: `FamilyApi.inviteLink()` (Task 12), `UrlOpener`.
- Produces: `InviteLinkRepository.get(entryId): Future<InviteLink>` (cached in memory per entry and in the existing secure/local store used for teacher data so it works offline after first fetch); `whatsAppShareUri(String text): Uri` -> `https://wa.me/?text=<encoded>`; no share_plus (not in the family pubspec; url_launcher is).

- [ ] **Step 1: Failing tests**: tapping the button fetches once, builds `https://wa.me/?text=` with the percent-encoded Arabic text containing the `mudarris.online/join?ref=fam_` URL and calls the opener in external mode; a second tap uses the cache (fake API call count 1); offline with a cached link works, offline without cache shows a snackbar and does not crash; the button is absent for a student-scope device if the product rule is parent-only (follow the existing scope gate used by `teacher_page.dart`; assert the chosen behavior); the page never renders any billing/plan/"unpaid" text (widget test: for a suspended teacher fixture no text matches `/اشتراك|دفع|متوقف|billing|suspended/`).
- [ ] **Step 2: Run** `export PATH=/opt/homebrew/bin:$PATH && cd apps/family && flutter pub get --offline && flutter test test/features/teacher test/data/invite_link_repository_test.dart` -> FAIL.
- [ ] **Step 3: Implement.** No new dependency, no pubspec change.
- [ ] **Step 4: Run** `flutter test` and `flutter analyze` -> PASS.
- [ ] **Step 5: Commit** `feat(family): invite another teacher via WhatsApp share link` + trailer.

---

### Task 15: Docs: runbook, env vars, Paymob owner verification list

**Files:**
- Modify: `docs/RUNBOOK.md` (new "Billing" section), `apps/api/.env.example` (placeholders only, no real values), `docs/superpowers/specs/2026-12-04-mudarris-growth-design.md` (status line only: "implemented in phase6-growth, pending owner verification")
- Create: `docs/PAYMOB_VERIFICATION.md` (owner checklist from spec §15 items 1-6, with the exact adapter assumptions and the single file to adjust, `paymob/paymob.adapter.ts`)
- Test: `apps/api/src/config/env.spec.ts` (every key documented in `.env.example` parses; `.env.example` has no value for secrets)

- [ ] **Step 1: Failing test** in `env.spec.ts`: reads `.env.example`, asserts every billing env key from Task 2 is present, and that `PAYMOB_*`, `BILLING_ENC_KEY`, `ADMIN_API_TOKEN` have empty values.
- [ ] **Step 2: Run** `cd apps/api && npx jest src/config/env.spec.ts` -> FAIL.
- [ ] **Step 3: Write docs**: runbook covers job schedule and flags (`BILLING_JOBS_ENABLED`, interval), dry-run, reconcile procedure, how to read `billing_events`, manual grant (`/admin/.../grant-months`), key rotation for `BILLING_ENC_KEY` (re-encrypt script is out of scope; document that rotation requires re-collecting cards), going live: switch `BILLING_GATEWAY=paymob` only after the sandbox checklist. Verification doc lists: extras echo, card-token callback and its HMAC order, saved-token charge contract, callback ordering, InstaPay fields, Play Console policy check, pricing check with beta teachers, email domain SPF/DKIM, tax invoicing.
- [ ] **Step 4: Run** `npx jest src/config && npm run typecheck && npx jest` (whole API unit suite) -> PASS.
- [ ] **Step 5: Commit** `docs(billing): runbook, env vars, Paymob owner verification checklist` + trailer.

---

## Self-Review

- **Spec coverage:** §4 pricing/limits (Tasks 1, 5), §5.1 states (3), §5.2 flow (4), hybrid recurring (6), §5.3 dunning (3, 6), §5.4 isolation (2), §6 limits incl. offline flag and suspended (5), §7.1 referral (7), §7.2 family invite (7, 14), §7.3 footer (web, deferred; API `ref` capture and `/join` in 7), §8.1 milestones (8), §8.2 nudges (9), §9 admin and KPIs (11), §10 data model (1), §11 API (4, 7, 10, 11), §12 apps (13, 14; summary feed in 5 and 12), §14 Play risk (13 `kBillingInAppCta`), §15 owner items (15). Not built by design: web, TOTP, proration, coupons.
- **Types:** `PlanCode`, `PayMethod`, `SubStatus`, `PaymentGateway`, `ParsedWebhook`, `SubscriptionService` methods, `PaymentSucceededHook` (declared in Task 4, implemented in Task 7), `MILESTONE_KEYS` (Task 8, read by Task 10), `tenant_billing_summary` (Task 1 table, Task 5 feed, Task 12 model, Task 13 local table) are named consistently.
- **Proportion:** signatures and assertions only; no function bodies.

## Spec Conflicts With the Code (resolved in this plan)

1. `students.status` is `active|inactive|suspended` (no `archived`): "active student" = `status='active' AND deleted_at IS NULL`.
2. No platform-admin auth or TOTP exists: Task 11 uses a constant-time `ADMIN_API_TOKEN` bearer; TOTP deferred to the admin-web phase.
3. `test/db/migrate.e2e-spec.ts` forces RLS on every `tenant_id` table, but webhook/jobs/admin are cross-tenant and `mudarris_app` has no BYPASSRLS: policy `tenant_id = app.tenant_id OR app.platform = 'on'` plus `withPlatform()`.
4. `tenants.status` CHECK lacks `cancelled`: widened in 0031 (spec §5.1 assumes it).
5. Spec says the Family guard flips in Phase 6, but `familyReadsAllowed` already returns true for all statuses: left unchanged.
6. `teacher_profiles.contact_phone` is the only phone on the tenant (signup has none): the self-referral phone check reads it, so it is skipped when null.
7. Daily 04:00 Cairo job: the in-process `IntervalRunner` has no cron; implemented as an hourly tick with Cairo-day dedupe.
8. Summary singleton carries no usage counts (would churn the feed); students are counted from the local DB, assistants come from `GET /billing/subscription`.
