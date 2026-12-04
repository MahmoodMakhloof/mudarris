# Mudarris growth, pricing and billing design (Phase 6)

Status: implemented in phase6-growth, pending owner verification (docs/PAYMOB_VERIFICATION.md) · 2026-12-04
Resolves: platform spec §8 "Plans and prices are decided later (separate brainstorm)". This document is that brainstorm's output.
Inputs: `2026-11-29-mudarris-platform-design.md` (esp. §2, §3.1, §5 "Suspended tenant or over plan limit", §8, §9 phase 6), `2026-11-29-mudarris-roadmap.md`, the old Paymob design `DM-saas-merge/docs/superpowers/specs/2026-05-31-paymob-billing-design.md` and `docs/PAYMOB_GOLIVE.md` (read-only reference).

Convention: "(owner)" = binding owner decision. "(my call)" = decision by the supervising engineer, for the owner to confirm.

## 1. Intent & why

Mudarris must become a business, not only a product: **30,000 EGP/month recurring revenue 12 months after launch** (owner). At ~350 EGP blended ARPU that is **~90 paying teachers**.

The platform spec fixed *what* is built; it left open who pays, how much, how billing works and how teachers hear about it. This design settles:
1. **Who pays:** the solo teacher only (owner). The Family app (parents and students) is free forever and is the marketing channel: every parent holding the app is a billboard for the teacher and a path to the child's *other* teachers.
2. **What it costs:** three plans limited by students and assistants only; the hook (LAN exams, Family app, WhatsApp templates) is never paywalled.
3. **How money moves:** Paymob (cards, wallets, InstaPay) reimplemented in `apps/api`, with a trial → active → past_due → suspended lifecycle that never touches the teacher's own data or cash recording.
4. **How we grow:** two referral loops (teacher to teacher, family to teacher), the teacher public-page footer, a guided first-value onboarding, and lifecycle nudges.

## 2. Goals / non-goals / anti-goals

Goals
- ~90 paying teachers and ~30,000 EGP MRR by month 12 after launch; trial-to-paid 25-30%; monthly churn ≤ 5%.
- A trial teacher reaches first value (attendance taken, invoices issued) in under 15 minutes.
- Billing that is correct, idempotent and auditable; the admin can see MRR, trial funnel and referral ledger from API endpoints.
- Referral and family-invite loops live at launch.

Non-goals (v1)
- Parent payments, marketplace, commissions or payouts to parents (owner).
- Multiple currencies (EGP only).
- Coupons or promo codes other than the referral reward.
- Google Play Billing / in-app purchase (see §14 risk).
- Admin web UI (API only in v1; the web admin is a Phase 5 surface).
- Proration on mid-cycle plan change; PDF tax invoices.

Anti-goals (failure even if it "works")
- **Paywalling LAN exams**, the Family app or WhatsApp templates.
- **Ever blocking money or attendance recording** (suspended or over limit): payment, attendance, homework and exam-result commands are always accepted (platform spec §5).
- **Losing data on suspension**: suspended means read-only for creation, never deletion; data kept and fully exportable.
- Charging a teacher twice for one period, or extending a subscription twice for one Paymob transaction.
- Paying a referral reward for self-referrals or for an unpaid referred teacher.

## 3. Market & positioning

Context (my call, from owner research): the Egyptian tutoring-software market is crowded: حاضر/hadereg (~200 EGP per year per family, parent-side pricing), Taalam (499/month per 100 students), Smart Center, EdSentre, Centerix, التمام. Most are center-oriented or attendance-only. We do not win on price; we win on three differentiators:

1. **Offline LAN hotspot exams with an anti-cheat kiosk** inside the Family app: no internet needed in the classroom. Few competitors do this at all.
2. **One free Family app, multi-teacher keyring**: a parent holds every child's every teacher in one app (platform spec §3.1). Every parent installed is a distribution channel; the second teacher is one scan away.
3. **Money-safe offline sync**: no lost payments, monthly invoices, partial payments, sibling discounts, mirroring how Egyptian tutors actually bill (platform spec §5).

Positioning line (UI copy candidate): «مدرّس: حضورك وفلوسك وامتحاناتك في مكان واحد، وولي الأمر يشوف كل مدرسينه في تطبيق واحد». Target persona: a solo teacher with 60-400 students and 1-5 assistants, paying 199-399 EGP/month against collecting tens of thousands in monthly fees; the price is ~0.5-2% of his collections.

## 4. Pricing & plans

Currency EGP, monthly price; **annual = 10 × monthly** (two months free; the annual option is charged once, upfront; (owner-approved structure, numbers my call)).

| | تجربة مجانية (Trial) | أساسي Basic | محترف Pro (target) | سنتر Center |
|---|---|---|---|---|
| Price / month | 0 for 30 days | 199 | 399 | 699 |
| Price / year (10×) | n/a | 1,990 | 3,990 | 6,990 |
| Active students | as Pro (400) | up to 120 | up to 400 | unlimited |
| Assistants | as Pro (5) | 1 | 5 | 15 |
| LAN exams, Family app, WhatsApp templates, everything else | yes | yes | yes | yes |

Rules
- **Trial:** 30 days, full Pro features and limits, **no card required** (my call: lowest-friction; conversion comes from nudges, not card capture). At day 30 without a subscription the tenant becomes `suspended` (read-only for creation; money/attendance commands never blocked).
- **"Active student" = not archived** (status `active`; archived and deleted do not count). Archiving at season end is how a teacher frees seats; it is also a legitimate downgrade path.
- **Limits are students + assistants only.** The model supports per-plan feature flags (`plans.features` jsonb) but v1 reads only the two limits. (my call, so the hook is never paywalled and plan comparison stays one sentence.)
- **Why these numbers (my call):** Basic at 199 sits at hadereg's per-family annual price scaled to one teacher and below Taalam's 499; Pro at 399 is the anchor most solo teachers (150-400 students) land on, giving the ~350 blended ARPU after Basic mix and annual discount; Center at 699 captures teachers with a small team and is the upsell ceiling. **Blended ARPU math:** 25% Basic (199), 65% Pro (399), 10% Center (699) = ~379 list; annual discount and referral months bring effective ARPU to ~350.
- **Price changes** only for new subscriptions; existing subscribers keep their price until they change plan (`subscriptions.price_egp` snapshot).
- **Upgrade** is immediate (new checkout for the new plan's price, period restarts; no proration in v1, my call). **Downgrade** takes effect at period end and is refused while usage exceeds the target plan's limits (teacher must archive students/disable assistants first).
- Pricing is to be sanity-checked with the 3-5 beta teachers before launch (§15).

## 5. Subscription lifecycle & billing

### 5.1 States
Tenant billing state mirrors the existing `tenants.status` (`trial | active | past_due | suspended`) and adds `cancelled`:

```
sign-up ──► trial (30d) ──pay──► active ──renewal ok──► active
              │                     │ renewal fails
              │ day 30, unpaid      ▼
              ▼                  past_due (grace 5d, retries) ──pay──► active
          suspended ◄────────────────┘ day 5 unpaid
              │ pay ──► active
              ▼
          cancelled (teacher cancelled / deletion requested; data kept 90 days, then platform-spec deletion on request)
```
- `suspended`: tenant stays logged in, data fully readable and exportable; creating students/assistants/groups is blocked; money, attendance, homework and exam-result commands still accepted; family app keeps working read-only (parents are never punished for the teacher's lapse).
- `cancel_at_period_end` flag: teacher turns off auto-renew; the tenant stays `active` until period end, then `cancelled`.
- Paying while `suspended` or `past_due` returns to `active` immediately with a new period starting from the payment date.

### 5.2 Paymob integration (reimplemented from the 2026-05-31 design)
Unchanged principles: **Unified Intention API + Unified Checkout** (hosted page; card, wallets, InstaPay in one), amounts in piasters (`toPiasters`, unit-tested), hybrid recurring because Paymob has no subscription engine.

Flow
1. Teacher app calls `POST /billing/checkout {plan_code, interval}`; API computes the EGP amount from `plans` (never trusts a client amount), creates a Paymob intention (all three methods enabled, `save_card` true, `merchant_order_id` = our `billing_payments.id`, `extras.tenant_id`), stamps a `pending` `billing_payments` row and returns the Unified Checkout URL. The app opens it in the **external browser**.
2. Paymob calls `POST /billing/paymob/webhook` (public route, no JWT). The handler: verifies **HMAC-SHA512** over the documented ordered field list with constant-time compare (401 on mismatch); loads our `billing_payments` row by `merchant_order_id`; checks **amount and currency** equal the stored pending row (mismatch: record `failed` with reason `amount_mismatch`, alert admin, do not activate); is **idempotent** on `provider_txn_id` UNIQUE (a replayed webhook is a no-op returning 200); on success activates/extends the subscription in one DB transaction and stores the card token if present; on failure marks `failed` and leaves state unchanged (first payment) or moves to `past_due` (renewal).
3. Always reply 200 after a valid, processed webhook (stop Paymob retries); persist raw payload in `billing_payments.raw`.

Hybrid recurring (daily job)
- A `billing.renewals` job (existing `jobs` module pattern, daily 04:00 Africa/Cairo; BullMQ when the Phase 2 queue lands, in-process `IntervalRunner` as the retention job today) selects subscriptions with `current_period_end` within 3 days and `status in (active, past_due)`.
- **Card + auto_renew:** charge the saved token (merchant-initiated) on the day of expiry (not 3 days early); success extends; failure sets `past_due` and starts dunning.
- **Wallet / InstaPay (cannot be auto-charged):** 3 days before expiry create a fresh intention and send the **renewal link** by email and in-app notification; teacher pays manually.
- Per-subscription try/catch (one failure never aborts the batch); `?dry_run` mode logs intended charges without billing; every attempt is a `billing_payments` row (`kind = initial | renewal`).

### 5.3 Dunning
| Day | Action |
|---|---|
| expiry − 3 | renewal reminder (email + notification); wallet/InstaPay: with renewal link |
| day 0 (expiry) | card charge attempted; on failure `past_due`, email + notification with update-payment link |
| day 3 | retry charge (card) + reminder |
| day 5 | final retry + "last day" notice |
| day 6 | `suspended` |

Grace is 5 days in `past_due` with full functionality (my call: a teacher mid-month must not lose his workflow over a card hiccup). Retry schedule is a constant in code, not tenant-configurable.

### 5.4 Paymob verification isolation
Every Paymob-specific detail (endpoint URLs, auth, intention payload, callback field names and HMAC field order, token-charge contract, card-token callback) lives in **one adapter**, `apps/api/src/billing/paymob/paymob.adapter.ts`, behind a `PaymentGateway` interface (`createIntention`, `chargeToken`, `verifyWebhook`, `parseWebhook`). Nothing else imports Paymob shapes. A `FakeGateway` implements the same interface for tests and local dev. Items that cannot be confirmed without a sandbox merchant account are listed in §15 as owner verification items (the old go-live checklist's unverified assumptions: `extras` echo path, card-token callback and its HMAC order, saved-token charge contract, callback ordering).

## 6. Limits enforcement

- **Server-side only.** The check lives in the `student.create` and assistant-invite command/endpoint paths (`apps/api/src/students/student.commands.ts`, `apps/api/src/staff/staff.service.ts`), via one `PlanLimitsService.assertCanCreate(tenant, 'student' | 'assistant')`. Clients show the usage bar but never decide.
- **Counting:** students with `status = 'active'` in the tenant; assistants = memberships with role `assistant`/`supervisor`/`cashier` and `status = 'active'` (owner not counted).
- **Online create past limit:** rejected with a structured error `plan_limit_reached {resource, limit, used, upgrade_hint}`; the app shows an upgrade sheet.
- **Offline create past limit** (command already in a device outbox): **accepted and flagged** per platform spec §5: the student row is created, `students.over_limit_at` is set, a teacher alert «تجاوزت حد خطتك» is raised, and the admin ledger counts it. New creates stay blocked until usage is back under the limit or the plan is upgraded. We never drop an offline command.
- **Suspended** tenants: create student/assistant/group rejected with `subscription_suspended`; all other commands per the anti-goal.
- Limits come from the tenant's current `subscriptions.plan_code` joined to `plans`; during trial the Pro limits apply. Cached per request; invalidated by the webhook.

## 7. Growth loops

### 7.1 Teacher referral (v1)
- Each tenant gets a `referral_code` (short, e.g. `T-8KQ3`) and link `mudarris.online/join?ref=<code>`.
- Reward: when a referred teacher's **first successful payment** lands (not sign-up, not trial), **both** teachers get **one free month**, credited as a **subscription extension** (`current_period_end += 1 month`; if the referrer is in trial or suspended, the month is stored as pending credit and applied at next activation).
- **Cap:** 12 free months per referrer per calendar year (rolling 365 days from first reward); beyond cap the referred teacher still gets his month.
- **Self-referral guard:** reject/hold the reward when referrer and referred share owner email, normalised phone, or Paymob card token / card fingerprint; held rewards go to the admin ledger as `held_fraud` for manual review.
- Attribution captured at sign-up (`ref` from link/code field), stored immutably on the tenant (`referred_by_tenant_id`, `referral_source`).

### 7.2 Family → teacher invite (v1)
- In the Family app, on a child's teacher card, **«ادعُ مدرس تاني»** opens the WhatsApp share sheet with text and the link `mudarris.online/join?ref=fam_<code>`.
- `fam_<code>` is a public, non-secret **invite code per enrollment-owner tenant** (derived server-side from the issuing tenant, not from the parent's access code, so it reveals nothing about the child). It attributes to the **teacher whose family it was** (the inviting teacher).
- If the invited teacher signs up and subscribes (first successful payment), the **inviting teacher** gets the same one-month reward and the cap applies together with 7.1. The invited teacher also gets his free month (consistent with 7.1).
- **No reward to parents** (owner/my call: no payouts, no tax or abuse surface); the parent's gain is a better app for the same child.
- Privacy: the link carries no student data; the invited teacher never learns which child triggered it (preserves platform spec anti-goal on cross-teacher visibility).

### 7.3 Teacher public page footer (web, deferred)
- Footer «بواسطة مدرّس» with CTA «ابدأ تجربتك المجانية» linking to `mudarris.online/signup?ref=<teacher_referral_code>&src=page`. Page footer is always present (not removable on any plan, my call; it is the cheapest acquisition channel).
- **Web implementation is deferred to the phase5 merge** (the web branch is held); this document only specifies the link contract so the web work can consume it. The API side (the `ref` capture at sign-up and the `/join` redirect target) ships with Phase 6.

### 7.4 Trial onboarding checklist
See §8.1.

## 8. Onboarding & lifecycle nudges

### 8.1 Time-to-first-value under 15 minutes
- Excel import of students already exists; do not rebuild.
- A **trial checklist** card on the teacher app home during trial (and until all done): ① أنشئ مجموعة ② أضف/استورد الطلاب ③ سجّل حضور ④ أصدر الفواتير ⑤ شارك أكواد أولياء الأمور.
- Completion is **server-tracked milestones**, not client state: `onboarding_milestones (tenant_id, key, reached_at)` written by the API as side effects of existing commands (`group.create`, `student.create`/import bulk, `attendance.mark`, first invoice generated, first family code shared/redeemed). Used for the app checklist (`GET /billing/onboarding`), the admin funnel and nudges ("you have 40 students but no attendance yet").
- Milestone keys: `group_created`, `students_added` (≥ 5), `attendance_taken`, `invoices_issued`, `family_code_shared` (first `family_device` registered counts as `family_code_redeemed`, the strongest activation signal).

### 8.2 Lifecycle nudges (email + in-app notification; no WhatsApp automation from our side)
| Trigger | Message intent |
|---|---|
| Trial day 1 | welcome + checklist + link to import guide |
| Trial day 7 | progress ("X of 5 done") or a nudge toward the missing step |
| Trial day 25 | 5 days left; plans and prices; referral offer |
| Trial day 29 | tomorrow ends; data is safe; one-tap subscribe |
| Trial expiry | suspended notice: nothing lost, money/attendance still work; subscribe link |
| Renewal − 3d | renewal reminder (wallet/InstaPay includes link) |
| past_due day 0 / 3 / 5 | payment failed; update method; last day |
| After suspension +7 / +30 | win-back with referral month incentive (my call) |

- Delivered by a daily `lifecycle.nudges` job over the existing `email` module (Resend/log sender) and `notifications` module (staff alert bell + FCM when available). A `lifecycle_events (tenant_id, kind, sent_at)` table deduplicates (each kind sent at most once per period).
- All copy is Arabic code templates (like the notification fan-out in platform spec §6), with the teacher's honorific from the profile.

## 9. Admin & metrics

API only in v1 (platform-admin role, TOTP, per platform spec §3.1); the admin web is a Phase 5 surface that will consume these.
- **Tenants list** with plan, state, trial end, active students, assistants, MRR contribution, over-limit flag, last activity.
- **MRR and revenue:** MRR = sum over `active` subscriptions of monthly-normalised `price_egp` (annual ÷ 12); also churned MRR, new MRR, expansion, net; `billing_payments` ledger.
- **Trial funnel:** sign-ups → each milestone → trial→paid by cohort week.
- **Referral ledger:** referrer, referred, source (teacher/family), status (`pending`, `granted`, `held_fraud`, `capped`), months granted.
- **Operations:** suspend/restore, grant or revoke free months (audited), manually extend trial (audited).
- All admin actions go to the existing audit log.

### 9.1 KPIs and funnel targets (year 1, my call)
Assumptions: trial→paid **25-30%** (use 27%), monthly churn **~5%** on paying teachers, ARPU ~350 EGP, 90 payers at month 12 (30,000 / 350 = 86; round up for headroom).

Required gross adds: steady-state with 5% churn needs ~4-5 replacements/month at 90 payers; ramping from 0 to 90 over 12 months with churn needs about **~120 gross new payers over the year**, i.e. **~10 paying signups/month on average, ramping ~3 → 15**. At 27% trial→paid that is **~37 trials/month on average (ramp ~11 → 55)**; at 25% conversion, ~40/month average. Trial supply therefore needs ~450-500 trials in the year.

| Month after launch | New trials | New payers (27%) | Payers (5% churn) | MRR @350 |
|---|---|---|---|---|
| 1-3 (beta to launch) | 10-15/mo | 3-4/mo | ~10 | 3,500 |
| 4-6 | 25-35/mo | 7-9/mo | ~35 | 12,000 |
| 7-9 | 40-50/mo | 11-13/mo | ~60 | 21,000 |
| 10-12 | 50-60/mo | 14-16/mo | ~90 | 31,500 |

Funnel health targets: ≥ 70% of trials create a group; ≥ 50% take attendance in first 3 days; ≥ 40% see a family code redeemed in trial (strongest predictor of conversion, to be validated with beta data); referral-attributed share of sign-ups ≥ 25% by month 9; involuntary churn (failed payment) ≤ 1.5%/month.

## 10. Data model additions

All billing tables are **platform-level or tenant-scoped with `tenant_id`** and follow the existing RLS conventions (tenant read via `app.tenant_id`; writes only by the API's service paths: webhook, jobs, admin). Migrations continue the numbering after `0030_retention.sql` (builder assigns numbers; e.g. `0031_billing.sql`).

- `plans` (platform table, seeded): `code` PK (`basic|pro|center`), `name_ar`, `price_month_egp numeric(10,2)`, `price_year_egp numeric(10,2)`, `max_students int null` (null = unlimited), `max_assistants int`, `features jsonb default '{}'`, `is_active bool`, `sort int`.
- `subscriptions` (one current row per tenant; unique partial index on non-cancelled): `id`, `tenant_id`, `plan_code`, `interval ('month'|'year')`, `price_egp` (snapshot), `status ('trial'|'active'|'past_due'|'suspended'|'cancelled')`, `trial_ends_at`, `current_period_start`, `current_period_end`, `payment_method ('card'|'wallet'|'instapay'|null)`, `auto_renew bool default false`, `cancel_at_period_end bool`, `cancelled_at`, `past_due_since`, `credit_months int default 0` (pending referral credit). `tenants.status` is kept in sync inside the same transaction (single writer: `SubscriptionService`).
- `billing_cards`: `id`, `tenant_id`, `subscription_id`, `provider_token` (encrypted at rest, never returned by any endpoint), `last4`, `brand`, `fingerprint_hash` (for self-referral guard), `is_active`, `created_at`. Only token and last4/brand; no PAN ever.
- `billing_payments`: `id` (= `merchant_order_id`), `tenant_id`, `subscription_id`, `kind ('initial'|'renewal'|'upgrade')`, `plan_code`, `interval`, `amount_egp`, `currency default 'EGP'`, `method`, `status ('pending'|'success'|'failed'|'refunded')`, `provider_order_id`, `provider_txn_id` UNIQUE (idempotency key), `error`, `raw jsonb`, `created_at`, `paid_at`.
- `billing_events`: append-only log of state transitions and webhook receipts (`tenant_id`, `type`, `provider_event_id` UNIQUE where not null, `payload jsonb`, `created_at`).
- `tenants`: add `referral_code text unique`, `referred_by_tenant_id uuid null`, `referral_source ('teacher'|'family'|'page'|null)`, `signup_ref text`.
- `referral_rewards`: `id`, `referrer_tenant_id`, `referred_tenant_id` UNIQUE (one reward per referred teacher), `source`, `status ('pending'|'granted'|'held_fraud'|'capped')`, `months int default 1`, `trigger_payment_id`, `granted_at`, `created_at`.
- `family_invite_links`: `tenant_id` PK, `code` unique (`fam_<code>`), `created_at` (stable per teacher; rotatable by admin).
- `onboarding_milestones`: `tenant_id`, `key`, `reached_at`, PK (`tenant_id`,`key`).
- `lifecycle_events`: `tenant_id`, `kind`, `period_key`, `sent_at`, UNIQUE (`tenant_id`,`kind`,`period_key`).
- `students`: add `over_limit_at timestamptz null` (flag for offline creates past the limit).
- Seed: one `trial` subscription per tenant at sign-up (`trial_ends_at = created_at + 30 days`); backfill for any existing dev tenants.

## 11. API surface

Teacher-authenticated (staff JWT; owner role required unless noted):
- `GET /billing/subscription`: plan, state, `trial_ends_at`/`current_period_end`, `days_left`, `usage {students, assistants}`, limits, `auto_renew`, `payment_method`, card `last4`/brand, pending credit months. (any staff may read; only owner sees card info)
- `GET /billing/plans`: public-safe plan catalogue (also unauthenticated variant for the marketing page).
- `POST /billing/checkout {plan_code, interval}` → `{checkout_url, payment_id}`.
- `POST /billing/auto-renew {enabled}`; `POST /billing/cancel` (sets `cancel_at_period_end`); `POST /billing/resume`.
- `GET /billing/payments`: payment history (amount, method, status, date).
- `GET /billing/onboarding`: checklist milestones.
- `GET /billing/referral`: `{code, link, family_invite_link, rewards[], months_granted_this_year, cap_remaining}`.

Public:
- `POST /billing/paymob/webhook` (HMAC-verified, no JWT, idempotent); `POST /billing/paymob/card-token` only if the sandbox shows a separate token callback (adapter decides).
- `GET /join?ref=...` (API-side attribution endpoint/redirect used by marketing site sign-up; stores `ref` in a short-lived cookie/param passed to sign-up). `POST /auth/signup` accepts `ref`.
- Family app: `GET /family/invite-link` (family-token authenticated; returns the share text and `mudarris.online/join?ref=fam_<code>` for that entry's tenant; no PII).

Platform-admin (separate admin auth + TOTP):
- `GET /admin/tenants?plan=&state=&q=`, `GET /admin/tenants/:id`
- `POST /admin/tenants/:id/suspend|restore`, `POST /admin/tenants/:id/extend-trial {days}`, `POST /admin/tenants/:id/grant-months {months, reason}`
- `GET /admin/metrics/mrr`, `GET /admin/metrics/funnel?from=&to=`, `GET /admin/referrals`, `POST /admin/referrals/:id/resolve {grant|reject}`
- `GET /admin/billing/payments`, `POST /admin/billing/payments/:id/reconcile` (re-query Paymob for a stuck pending payment).

Jobs (in `apps/api/src/jobs`): `billing.renewals` (daily), `billing.dunning` (same run, state transitions), `trial.expiry` (daily), `lifecycle.nudges` (daily), `billing.reconcile-pending` (hourly: pending payments older than 30 min re-queried).

## 12. App touch points

Teacher app (`apps/teacher`)
- New feature `lib/features/subscription/`: screen «الاشتراك»: plan name and state badge, days left, **usage vs limits** (students x/400, assistants y/5 with bars; amber at 80%, red at 100%), **upgrade / renew** button (calls `POST /billing/checkout`, opens `checkout_url` with `url_launcher` in the external browser; on return, pull `GET /billing/subscription`), plan comparison sheet, auto-renew toggle, payment history, referral card (code, copy, WhatsApp share) with months earned.
- Home (`lib/features/home`): trial checklist card (§8.1) and a persistent banner for `trial` (days left), `past_due` (pay now), `suspended` (read-only explanation, nothing is lost).
- Create-student and invite-assistant flows handle `plan_limit_reached` / `subscription_suspended` with the upgrade sheet; sync status page (`lib/features/sync`) surfaces "created past limit" flags.
- Billing state arrives in the normal pull (subscription summary as a small singleton feed) so the screen and banners work offline from cache; checkout itself needs connectivity.

Family app (`apps/family`)
- On the teacher card (`lib/features/teacher`) add «ادعُ مدرس تاني»: fetches `GET /family/invite-link` (cached), opens the OS share sheet (WhatsApp first). No account or payment UI of any kind in the Family app (keeps it free of store-billing concerns).
- Suspended teacher: the Family app keeps showing data read-only; no "teacher unpaid" wording is ever shown to parents (my call).

Web (deferred to the phase5 merge)
- Pricing page reading `GET /billing/plans`; `/join?ref=` landing and sign-up carrying `ref`; teacher public page footer «بواسطة مدرّس» (§7.3); admin UI over §11 admin endpoints. **Not built in phase6-growth**; the API contracts above are the interface.

## 13. Approaches considered

### 13.1 Billing integration
- **A. Port the old Supabase/edge-function design verbatim.** Rejected: the new platform has its own NestJS API and Postgres; there are no edge functions or pg_cron.
- **B. Unified Intention + Unified Checkout behind a single adapter, our own renewal job (chosen).** Same proven design as 2026-05-31: one hosted page for card, wallet, InstaPay; hybrid recurring by saved token plus renewal links. Vendor shapes isolated in one adapter, testable with a fake.
- **C. Paymob classic Accept (iframe/payment keys) with only cards.** Rejected: loses InstaPay and wallets, which are how many Egyptian teachers actually pay; iframe is the legacy path.
- **D. Manual bank/InstaPay transfer + admin approval.** Rejected as primary (does not scale, needs a human) but kept as an admin override (`grant-months`, manual period extension) for support cases.

### 13.2 Referral reward mechanics
- **A. Cash/credit payout to the referrer.** Rejected: payouts, tax and fraud surface for little gain.
- **B. Discount percentage on the next invoice.** Rejected: interacts badly with annual billing and wallet/InstaPay flows (no stored amount to discount).
- **C. Free months as subscription extension, double-sided, on first successful payment (chosen, owner direction).** Works for every payment method and plan; zero payout handling; the reward only exists after real revenue; trivial to cap and audit (`referral_rewards`).
- **D. Reward on sign-up/trial start.** Rejected: farmable with throwaway accounts.

## 14. Constraints
- **Google Play policy (risk, owner-verify):** the teacher app is a B2B SaaS client; checkout opens in the **external browser** and the app does not sell digital goods or unlock features in-app by payment UI inside the app. Play may still treat subscription purchase flow initiated from the app as in-scope for Play Billing; mitigation if challenged: remove the in-app upgrade button and keep payment on the web only (sign-in links to `mudarris.online/billing`) and display status without a call-to-action. Needs a Play Console policy check before submission (§15).
- Platform spec rules stand: no secrets in APKs (Paymob keys server-only), tenant isolation on every billing table, commands never lost.
- Paymob amounts in piasters; all money arithmetic in integer piasters server-side.
- All timestamps UTC; billing periods and nudges use `Africa/Cairo` calendar days.
- Card data: only Paymob tokens stored, encrypted at rest; never logged; webhook payload `raw` scrubbed of PAN fields.
- Tight infra: no extra service; reuse the jobs scheduler, email and notifications modules.
- Phase 6 branch builds on phases 2-4 APIs; web items wait for the phase5 merge.

## 15. Owner-only items
1. **Paymob merchant account** (business verification) and **sandbox + live keys**: API key, secret key, public key, HMAC secret, three integration IDs (card, wallet, InstaPay); callback URLs (transaction processed, card token) pointing to `/billing/paymob/webhook`.
2. **Sandbox verification** of the adapter's unverified assumptions: `extras` echo in callback, card-token callback and HMAC field order, saved-token charge contract, callback ordering, InstaPay callback fields. The builder implements against documented fields and a fake; the owner (or supervising engineer with keys) runs one real sandbox transaction per method.
3. **Google Play Console policy check** on the external-browser checkout in the teacher app (§14), before the first production submission.
4. **Pricing sanity check** with 3-5 beta teachers (incl. Badawy): willingness to pay at 199/399/699, student-count distribution, whether 120/400 thresholds fit.
5. **Transactional email domain** (SPF/DKIM) for billing reminders; **Egyptian tax/invoicing obligations** for SaaS receipts (e-invoice requirements), and whether Paymob receipts suffice.
6. Approve the (my call) items: trial without card, annual = 10×, footer not removable, 5-day grace, upgrade without proration.

## 16. Go-to-market playbook (brief)
1. **Beta (months -2 to 0):** 3-5 teachers including Badawy, free Pro for 3 months in exchange for weekly feedback, a testimonial and a referral to two other teachers.
2. **Facebook teacher groups:** answer real questions (billing disputes, attendance chaos), offer the free trial, never spam; one founder-voiced account.
3. **Short demo videos (30-60 s, Arabic):** the LAN hotspot exam with the kiosk, "parent sees all teachers in one app", "payment recorded offline, synced later"; posted to Facebook, TikTok, YouTube Shorts.
4. **WhatsApp-driven sales:** founder-led demo calls; shareable teacher-facing deck/link; follow-up scripts; nudges mirror the same copy.
5. **Center partnerships:** small centers renting rooms to several solo teachers: one referral deal to onboard their teachers (Center plan fits assistants-heavy teachers).
6. **Product-led loops:** family invite, teacher referral, page footer (§7).

Measure weekly: trials, milestone completion, trial→paid, churn, referral share, MRR vs the §9.1 curve.

## 17. What's left to the builder
Exact DDL and migration numbering; Paymob adapter field names and HMAC order from the then-current docs; queue vs in-process scheduler for the daily jobs; encryption method for card tokens (KMS or app-level AES-GCM with key from env); email/notification Arabic copy and the exact nudge schedule constants; how the subscription summary rides the sync feed; Flutter UI details and the plan-comparison sheet design (using brand tokens); referral code format and collision handling; rate limits on `/join` and the webhook; test plan (HMAC, piaster conversion, idempotent webhook, amount mismatch, dunning timeline with a fake clock, limit enforcement incl. offline-flagged creates, self-referral guard, RLS isolation on new tables).
