# Mudarris Phase 2b — Money (Invoices, Payments, Credit) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Invoices keyed by (tenant, student, month), priced from the teacher's billing rules, billing calendar, group price or attended sessions, and student discount. Payments and reopens are append-only events, and invoice status is derived from them in an order-independent way. Overpayment becomes student credit plus a conflict the teacher sees. A fee, discount, group or calendar change after payment becomes an adjustment the teacher confirms. A server job generates invoices idempotently on each tenant's bill day in its own time zone. A minimal month report feeds the teacher home screen. All writes go through the Phase 2a command engine and all reads go through its change feed.

**Architecture:** Builds on Phase 2a (`apps/api`, branch `main` at `97b6463`). A new `src/money/` module registers its command handlers in `CommandRegistry` and its feed entities in `FeedRegistry` (R7). Every money write runs inside the `SyncWriter.run` transaction that already holds the tenant seq lock (R6). That lock makes every write for one tenant (command batches, the invoice job, attendance hooks) run one after another, so two writers never race on an invoice row. The invoice row keeps **cached derived columns** (`collected`, `overpaid`, `status`, `last_reopen_ts`). They are written only by `InvoiceLedger.recompute`, which re-reads the invoice's whole event ledger and runs the pure `deriveInvoiceState`. Any arrival order of the same events therefore gives the same state. The pure pricing function `computeInvoiceAmount` works on a stored `pricing` snapshot. A paid invoice keeps its amounts. When the current rules give a different amount, the difference becomes an adjustment proposal. Repricing runs from a new engine extension point, after-apply hooks on `CommandRegistry`. They run inside the triggering command's savepoint, so a fee change and its repricing commit or roll back together. Tables are keyed by `student_id` with `(tenant_id, student_id)` indexes, so Phase 2e family reads can serve one access code's student directly.

**Tech Stack:** Phase 2a stack. Nothing new is added. The invoice job is an in-process interval runner, not BullMQ (see Decisions). Money arithmetic uses `bigint` piastres in TypeScript and `numeric(12,2)` in Postgres.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md` §1 (money promise), §2 anti-goals, §5 Sync "Money" bullets, §7 billing rules, §8 suspended tenants. 2a plan and ledger: `docs/superpowers/plans/2026-11-30-mudarris-phase2a-core-sync.md`, `.superpowers/sdd/2026-11-30-mudarris-phase2a-core-sync/progress.md` (R4–R14). Phase 1 rulings: `docs/decisions/phase1-rulings.md`. Port reference (read-only): `~/Projects/DM/docs/SYNC_ARCHITECTURE.md` §1 (defects A–G), §3.3, §3.5; `supabase/migrations/20261124000300_invoice_partial_payments.sql` (`record_invoice_payment`), `20261123000500_billing_calendar.sql`; `apps/tutoring_app/lib/features/invoices/domain/usecases/generate_invoices_usecase.dart`, `.../entities/billing_calendar.dart`, `lib/core/constants/app_constants.dart`.

## Global Constraints

Inherited unchanged from Phase 1 and 2a:
- RLS on every tenant table through `enable_tenant_rls`. Composite tenant FKs (R13). `APP_GRANTS` allow-list. `enable_change_feed` on synced tables.
- Server-stamped `updated_at`. Errors use `{error:{code,message}}`. Cross-tenant ids → `not_found`, byte-identical to the result for a random uuid.
- Audit in the same transaction as the change.
- R4 `jsonb` only. R6 every synced write goes through `SyncWriter.run`. R7 registries. R8 a 4xx HttpException becomes a stored rejection. R9 tests read the seq head first and assert relative seqs. R10 a schema that throws gives `validation_failed`. R12 payload uuids go through `zUuid` (lowercased), and natural keys converge.
- Migrations continue `0016_money_ledger.sql`, `0017_invoice_adjustments.sql`. Never edit 0001–0013.

Money-specific (exact values):
- **Amounts:** `numeric(12,2)` in Postgres. JSON decimal strings matching `^\d{1,10}(\.\d{1,2})?$`, plus `^-?…$` for signed deltas only. Kysely/pg read numeric as `string`; keep it that way.
  - TypeScript arithmetic only through `src/common/money.ts` (`bigint` piastres). Never `Number()`, `parseFloat` or `+` on an amount.
  - Rounding is half-up to 1 piastre, except a calendar partial month, which rounds half-up to a whole pound (Badawy rule).
- **Month key:** `^\d{4}-(0[1-9]|1[0-2])$` = calendar month in the tenant time zone.
  - A command may name any month from `2020-01` up to tenant current month + 2 (parents prepay). Outside that range → `validation_failed`.
- **Natural ids:**
  - Invoice id = uuid v5 of `invoice|<studentId lowercase>|<YYYY-MM>`.
  - Billing calendar row id = uuid v5 of `billing_calendar|<YYYY-MM>`.
  - Both use namespace `MONEY_ID_NAMESPACE = '3c9a5e0f-8d27-4b6e-a1f4-52e07b9d6c13'`. Phase 3 ships the same function in Dart.
- **Event ids:** a payment event id is the `commandId` of the command that created it. The PK backstops `sync_commands` idempotency.
- **Ordering (spec §5, SYNC_ARCHITECTURE §3.3):**
  - `effective_ts = least(clientTs, date_trunc('milliseconds', now()) + interval '5 minutes')`.
  - A reopen at `effective_ts = R` voids every payment and credit event of that invoice with `effective_ts < R`. Events with `effective_ts >= R` count. Only the latest reopen matters.
  - Payments among themselves are commutative (sums). Arrival order decides nothing else in money.
- **Invoice status (stored):** `pending | partial | paid | cancelled`.
  - **Overdue is never stored** (Badawy defect B). Every surface derives it as: status in (`pending`, `partial`) and tenant today > `dueOn + graceDays` (from `teacher_profiles`).
  - `dueOn` = last day of the invoice month. `issuedOn` = `billDay` of the invoice month.
- **Never refuse money:**
  - A payment for a cancelled, holiday, unbillable or soft-deleted-student invoice is accepted. The excess becomes credit plus a conflict.
  - No money command is ever rejected for tenant status (`trial`/`past_due`/`suspended`) or plan limits (spec §8).
- **Append-only:** `payment_events` grants are `SELECT, INSERT` only. A catalog test asserts `UPDATE`/`DELETE` fail with `42501`. Invoices are never deleted; cancel is a status.
- **Permissions:**

  | Command | Permission |
  |---|---|
  | `payment.record` | `collect_payments` |
  | `payment.reopen`, `invoice.*`, `invoice_adjustment.*`, `credit.*`, `money_conflict.resolve` | `edit_invoices` |
  | `billing_calendar.set` | `manage_settings` |

  | Feed entity | View permission |
  |---|---|
  | `invoices`, `invoice_adjustments`, `billing_calendar` | `view_invoices` |
  | `payment_events`, `student_credits`, `money_conflicts` | `view_payments` |
  | `GET /reports/money` | `view_reports` |

- **New rejection codes:** `not_billable`, `invoice_has_payments`, `adjustment_not_open`, `insufficient_credit`, `exceeds_remaining`, `conflict_not_open`.
- **Audit actions** (add to `AUDIT_ACTIONS`): `invoice.generated`, `invoice.created`, `invoice.cancelled`, `invoice.uncancelled`, `invoice.repriced`, `invoice.adjusted`, `adjustment.proposed`, `adjustment.confirmed`, `adjustment.dismissed`, `payment.recorded`, `payment.reopened`, `credit.applied`, `credit.refunded`, `money_conflict.raised`, `money_conflict.resolved`, `billing_calendar.changed`.
  - The job and hooks audit with `actorType:'system'`, `actorId:null`, or with the triggering staff actor when run from a command.
  - Money audit `data` carries `before`/`after` of `{gross, discount, net, collected, status}`.
- **New env:** `INVOICE_JOB_ENABLED` (boolean, default `true`) and `INVOICE_JOB_INTERVAL_MS` (int ≥ 60000, default `3600000`). Add both to `.env.example` and `deploy/.env.example`. `createTestApp` forces `INVOICE_JOB_ENABLED=false`.

## Review Focus

1. **Two assistants collect the same invoice offline.** Net `250.00`. A records `250.00` and B records `250.00` with different command ids.
   - Invoice ends `collected "500.00"`, `status 'paid'`, `overpaid "250.00"`. `student_credits.balance "250.00"`. Exactly one open `overpayment` conflict with `amount "250.00"`.
   - Replaying both batches changes nothing (no seq, no event, no audit).
   - Test in Task 5.
2. **A device offline for a day sends a late reopen after newer payments.** Net `300.00`.
   - Setup: P0 `100.00` at day1 09:00, applied. P1 `200.00` at day1 12:00, applied → `paid`. Reopen R with clientTs day1 10:00 and `seenCollected "100.00"` arrives on day2.
   - Expected: `collected "200.00"`, `partial`, P1 still counted.
   - Then P2 `50.00` with clientTs day1 09:30 arrives on day3. It is stored but not counted, and a `voided_payment` conflict `amount "50.00"` is raised.
   - All 24 arrival permutations of {P0, P1, R, P2} give an identical derived state.
   - Test in Task 3 (pure permutations) and Task 5 (through commands).
3. **Fee change mid-month after a partial payment.** Group price `200.00`, invoice net `200.00`, `100.00` paid. `group.patch pricePerMonth "300.00"`.
   - Invoice net stays `"200.00"`, still `partial`. One `proposed` adjustment with `delta "100.00"`.
   - A second change to `"350.00"` supersedes it (`delta "150.00"`). Confirming the old id → `adjustment_not_open`. Confirming the new one → net `"350.00"`, remaining `"250.00"`.
   - An unpaid invoice of another student in the same group is repriced in place to `"350.00"` with no proposal.
   - Test in Task 7.
4. **Invoice job runs twice, concurrently, or crashes mid-tenant; Cairo local midnight with DST.**
   - Two sequential `runOnce(now)` calls and two concurrent ones create each invoice once. The second run leaves `last_seq` and the audit count unchanged.
   - A failure injected at tenant B's 2nd invoice leaves B with 0 invoices (not 1) and A complete. A rerun completes B without touching A's seq.
   - Bill day 25 with `Africa/Cairo`:
     - `2026-11-24T21:59:00Z` (23:59 local, UTC+2) → no November invoice. `2026-11-24T22:00:00Z` → created.
     - Summer DST, observed in Egypt since 2023: `2026-07-24T20:59:00Z` → none. `2026-07-24T21:00:00Z` (00:00 local, UTC+3) → created.
   - Test in Task 10.
5. **Payment for a month with no invoice racing the job, and two devices racing on the same missing month.**
   - `payment.record` (s, `2026-11`, `250.00`) fired together with `runOnce(2026-11-25 Cairo)` → exactly one invoice row with id = `invoiceId(s,'2026-11')`, net `"250.00"`, `paid`, one `invoices` feed entry. The job's audit/`origin` never overwrites the payment's.
   - Two concurrent batches from two devices each paying `125.00` on the missing month → one invoice, `collected "250.00"`.
   - Test in Task 10.

---

### Task 1: Money primitives, month helpers, natural ids

**Files:**
- Create: `apps/api/src/common/money.ts`, `apps/api/src/common/money.spec.ts`, `apps/api/src/money/money-ids.ts`, `apps/api/src/money/money-ids.spec.ts`
- Modify: `apps/api/src/common/dates.ts` (+ `dates.spec.ts`), `apps/api/src/groups/group.commands.ts`, `apps/api/src/students/student.commands.ts` (replace their local `money` regex with `zMoney`)

**Interfaces:**
- `zMoney` (non-negative string), `zPositiveMoney` (> 0), `zSignedMoney` (`^-?\d{1,10}(\.\d{1,2})?$`, ≠ 0).
- `parseMoney(s: string): bigint` (piastres; throws on a malformed value, so call it only on validated or DB values) and `formatMoney(p: bigint): string` (always 2 decimals, `-` prefix for negatives).
- `percentOf(p: bigint, percent: string | number, round: 'piastre' | 'pound'): bigint`, half-up. `minMoney`, `maxMoney`, `sumMoney`.
- `dates.ts`:
  - `zMonth`, `isValidMonth(s)`, `monthOf(date: string): string`, `addMonths(month: string, n: number): string`, `lastDayOfMonth(month: string): string` (`YYYY-MM-DD`).
  - `tenantTodaySql(tz, now?)`: a Kysely `sql` fragment `((coalesce(${now}::timestamptz, now())) at time zone ${tz})::date`.
- `invoiceId(studentId: string, month: string): string`, `calendarRowId(month: string): string`, `MONEY_ID_NAMESPACE`.

- [ ] **Step 1: Write the failing tests:**
  - `parseMoney('250') === 25000n`, `parseMoney('0.5') === 50n`, `formatMoney(8250n) === '82.50'`, `formatMoney(-10000n) === '-100.00'`.
  - `percentOf(25000n, 33, 'pound') === 8300n` (82.50 → 83). `percentOf(33333n, '10', 'piastre') === 3333n`. `percentOf(12500n, '33', 'pound') === 4100n` (41.25 → 41).
  - `zSignedMoney.safeParse('0').success === false`. `zMoney.safeParse(250.5).success === false`.
  - `addMonths('2026-12', 1) === '2027-01'`, `lastDayOfMonth('2028-02') === '2028-02-29'`, `isValidMonth('2026-13') === false`.
  - `invoiceId(s, '2026-11')` is stable, is a v5 uuid, is case-insensitive in `s`, and differs from `invoiceId(s, '2026-12')`.
  - The full 2a suite stays green after the regex swap.
- [ ] **Step 2:** Run `pnpm -C apps/api test -- money dates money-ids` → FAIL.
- [ ] **Step 3:** Implement (bigint only; `percentOf` = `(p * bp * 2n + 10000n) / 20000n` with `bp` = basis points; the `pound` mode rounds the piastre result to a multiple of 100 half-up).
- [ ] **Step 4:** Run → PASS. Commit `feat(money): decimal-string money, month helpers, invoice natural ids`.

### Task 2: Pricing (pure)

**Files:**
- Create: `apps/api/src/money/pricing.ts`, `apps/api/src/money/pricing.spec.ts`

**Interfaces:**
```ts
export interface PricingInputs {            // stored as invoices.pricing (jsonb) — the snapshot a paid invoice keeps
  mode: 'monthly' | 'per_session';
  groupId: string | null;
  unitPrice: string;                        // monthly fee (private override applied) or per-session price
  halfMonth: boolean;                       // monthly only: join month and join day >= halfMonthThreshold
  calendarPercent: number;                  // monthly only, 1..100 (0 never reaches here: unbillable)
  discount: { type: 'none' | 'sibling' | 'free' | 'custom'; value: string; isPercent: boolean; siblingPercent: string };
}
export interface PricingSource {
  month: string;
  student: { joinDate: string | null; groupId: string | null; isPrivate: boolean; customMonthlyFee: string | null;
             discountType: PricingInputs['discount']['type']; discountValue: string; discountIsPercent: boolean };
  group: { id: string; status: string; billingMode: 'monthly' | 'per_session'; pricePerMonth: string; pricePerSession: string } | null;
  profile: { halfMonthThreshold: number; siblingDiscountPercent: string };
  calendarPercent: number;                  // 100 when the month has no billing_calendar row
}
export function pricingInputsFor(src: PricingSource): PricingInputs | null;   // null = not billable
export function computeInvoiceAmount(p: PricingInputs, sessionCount: number): { gross: string; discount: string; net: string };
```
**Algorithm (implement exactly):**
```
pricingInputsFor:
  group = src.group if present and group.status <> 'deleted', else null
  privateFee = student.isPrivate && student.customMonthlyFee != null
  if !group && !privateFee            -> null
  mode = privateFee || !group ? 'monthly' : group.billingMode
  if mode == 'monthly' && src.calendarPercent == 0 -> null        // holiday
  unitPrice = mode == 'per_session' ? group.pricePerSession : (privateFee ? customMonthlyFee : group.pricePerMonth)
  halfMonth = mode == 'monthly' && joinDate != null && monthOf(joinDate) == month && day(joinDate) >= halfMonthThreshold
  calendarPercent = mode == 'monthly' ? src.calendarPercent : 100
computeInvoiceAmount:
  per_session: gross = unitPrice * sessionCount
  monthly:     fee = halfMonth ? round_piastre(unitPrice / 2) : unitPrice
               gross = calendarPercent < 100 ? percentOf(fee, calendarPercent, 'pound') : fee
  discount: none -> 0 | free -> gross | sibling -> percentOf(gross, siblingPercent, 'piastre')
            custom -> isPercent ? percentOf(gross, value, 'piastre') : min(value, gross)
  net = gross - discount
```
Sibling discount applies only to students whose `discountType` is `'sibling'`. It is never inferred from `familyId` (see Decisions).

- [ ] **Step 1: Write the failing tests** (group monthly `250.00` unless stated; results as `{gross, discount, net}`):
  - Join `2026-11-15` with threshold 15 → `125.00/0.00/125.00`. Join `2026-11-14` → `250.00`. Join in an earlier month → `250.00`.
  - Calendar 50 → `125.00`. Calendar 33 → `83.00`. Half month plus 33 → `41.00`.
  - Calendar 0 → `null`. Per-session group with calendar 0 → not null.
  - Discounts: sibling with profile `"50.00"` → discount `125.00`. Custom 10% of `333.33` → `33.33`. Custom fixed `400.00` → discount `250.00`, net `0.00`. Free → net `0.00`.
  - Private student with custom fee `600.00` in a `250.00` group → `600.00`. Private with no group and fee `600.00` → `600.00`, mode monthly.
  - No group and not private → `null`. Deleted group → `null`.
  - Per-session `75.50` × 3 → `226.50`. Half month and calendar 50 are ignored for per-session. × 0 → `0.00`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): pure invoice pricing from billing rules`.

### Task 3: Ledger derivation (pure)

**Files:**
- Create: `apps/api/src/money/ledger.ts`, `apps/api/src/money/ledger.spec.ts`

**Interfaces:**
```ts
export type LedgerEvent = { id: string; kind: 'payment' | 'credit' | 'reopen'; amount: bigint | null; effectiveTs: Date };
export type InvoiceStatus = 'pending' | 'partial' | 'paid' | 'cancelled';
export interface InvoiceState { collected: bigint; overpaid: bigint; status: InvoiceStatus; lastReopenTs: Date | null; countedIds: string[] }
export function deriveInvoiceState(net: bigint, cancelled: boolean, events: LedgerEvent[]): InvoiceState;
export function voidedBy(reopenTs: Date, events: LedgerEvent[], priorLastReopenTs: Date | null): bigint; // amount a new reopen voids
export function displayStatus(status: InvoiceStatus, dueOn: string, graceDays: number, today: string): InvoiceStatus | 'overdue';
```
**Algorithm (implement exactly):**
```
lastReopenTs = max(effectiveTs of kind 'reopen') or null
counted      = events with kind in (payment, credit) and (lastReopenTs == null or effectiveTs >= lastReopenTs)
collected    = sum(counted.amount);  due = cancelled ? 0 : net
overpaid     = max(0, collected - due)
status       = cancelled ? 'cancelled' : collected >= due ? 'paid' : collected > 0 ? 'partial' : 'pending'
               (due == 0 and nothing collected => 'paid': nothing is owed, e.g. a free student)
countedIds   = counted ids sorted
voidedBy(R, events, prior) = sum(amount of payment/credit events with effectiveTs < R and (prior == null or effectiveTs >= prior))
displayStatus = status in (pending, partial) and today > dueOn + graceDays days ? 'overdue' : status
```

- [ ] **Step 1: Write the failing tests:**
  - Net `250.00` with two payments of `250.00` → `collected 50000n`, `overpaid 25000n`, `paid`.
  - **Review Focus 2 (pure):** the {P0, P1, R, P2} scenario from Review Focus 2. Assert `collected 20000n`, `partial`, `countedIds [P1]`, and `deepEqual` across all 24 permutations.
  - Payment at exactly `R` counts (`>=`).
  - Two reopens: only the later one matters.
  - `cancelled` with `100.00` collected → `overpaid 10000n`, `cancelled`.
  - Net 0 with no events → `paid`.
  - `voidedBy(R, [P0], null) === 10000n`.
  - `displayStatus('pending','2026-11-30',5,'2026-12-05') === 'pending'`. Same with `'2026-12-06'` → `'overdue'`. `('paid', …)` → `'paid'`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): order-independent invoice state derivation`.

### Task 4: Money schema, ledger service, feed entities

**Files:**
- Create: `apps/api/migrations/0016_money_ledger.sql`, `apps/api/src/money/{money.module,invoice-ledger.service,money.views,money.feed}.ts`
- Modify: `apps/api/src/db/schema.ts`, `apps/api/src/app.module.ts` (import `MoneyModule`), `apps/api/src/audit/audit.service.ts` (all 2b actions), `apps/api/test/db/migrate.e2e-spec.ts` (`APP_GRANTS` + append-only test)
- Test: `apps/api/test/money/ledger-db.e2e-spec.ts`

**Interfaces (DDL, key columns; every table gets `tenant_id uuid NOT NULL REFERENCES tenants(id)`, `UNIQUE (tenant_id, <id>)`, composite FKs, `updated_at`, `enable_tenant_rls`, and `enable_change_feed`):**
- `billing_calendar`: `month text CHECK (month ~ '^\d{4}-(0[1-9]|1[0-2])$')`, `percent smallint NOT NULL CHECK (percent BETWEEN 0 AND 99)`, `id uuid NOT NULL` (= `calendarRowId`), `PRIMARY KEY (tenant_id, month)`.
  - Grants CRUD. A full month (100%) has no row.
- `invoices`:
  - Keys: `id uuid PRIMARY KEY` (= `invoiceId`), `student_id uuid NOT NULL`, `month text NOT NULL CHECK (…)`, `group_id uuid NULL`, `UNIQUE (tenant_id, student_id, month)`, indexes `(tenant_id, month)` and `(tenant_id, student_id)`.
  - Pricing: `mode text NOT NULL CHECK (mode IN ('monthly','per_session'))`, `session_count int CHECK (session_count >= 0)`, `pricing jsonb NOT NULL`.
  - Amounts:
    - `gross numeric(12,2) NOT NULL CHECK (gross >= 0)`
    - `discount numeric(12,2) NOT NULL CHECK (discount >= 0 AND discount <= gross)`
    - `adjustments_total numeric(12,2) NOT NULL DEFAULT 0`
    - `net numeric(12,2) GENERATED ALWAYS AS (gross - discount + adjustments_total) STORED` with `CHECK (gross - discount + adjustments_total >= 0)`
  - Derived cache: `collected numeric(12,2) NOT NULL DEFAULT 0`, `overpaid numeric(12,2) NOT NULL DEFAULT 0`, `last_reopen_ts timestamptz`, `status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','partial','paid','cancelled'))`.
  - Lifecycle: `issued_on date NOT NULL`, `due_on date NOT NULL`, `origin text NOT NULL CHECK (origin IN ('job','payment','attendance','manual'))`, `cancelled_at timestamptz`, `cancel_reason text CHECK (cancel_reason IN ('manual','holiday','no_sessions'))`, `created_at`.
  - Grants SELECT, INSERT, UPDATE.
- `payment_events`:
  - `id uuid PRIMARY KEY` (= commandId), `student_id uuid NOT NULL`, `invoice_id uuid NULL`, `month text NULL`.
  - `kind text NOT NULL CHECK (kind IN ('payment','credit','reopen','refund'))`, `amount numeric(12,2) CHECK (amount > 0)`, `CHECK ((kind = 'reopen') = (amount IS NULL))`, `CHECK ((kind = 'refund') = (invoice_id IS NULL))`.
  - `method text CHECK (method IN ('cash','instapay','wallet','other'))`, `note text`.
  - `client_ts timestamptz NOT NULL`, `effective_ts timestamptz NOT NULL`, `received_at timestamptz NOT NULL DEFAULT now()`, `actor_id uuid NOT NULL REFERENCES staff_users(id)`.
  - Indexes `(tenant_id, invoice_id)`, `(tenant_id, student_id)`.
  - **Grants SELECT, INSERT only.**
- `student_credits`: `student_id uuid PRIMARY KEY` (feed id column `student_id`), `balance numeric(12,2) NOT NULL DEFAULT 0` (signed). Grants SELECT, INSERT, UPDATE.
- `money_conflicts`:
  - Columns: `id uuid PRIMARY KEY`, `student_id`, `invoice_id NULL`, `kind text CHECK (kind IN ('overpayment','voided_payment','credit_overdrawn'))`, `amount numeric(12,2) NOT NULL CHECK (amount > 0)`, `payment_event_id uuid NULL`.
  - Status: `status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','resolved'))`, `resolution text CHECK (resolution IN ('acknowledged','payment_restored','cleared'))`, `resolved_by uuid`, `resolved_at`, `created_at`.
  - Partial unique indexes, one each: `(tenant_id, invoice_id) WHERE status='open' AND kind='overpayment'` and `(tenant_id, student_id) WHERE status='open' AND kind='credit_overdrawn'`.
  - Grants SELECT, INSERT, UPDATE.
- `InvoiceLedger` (injectable):
  - `ensureInvoice(trx, tenantId, studentId, month, origin, opts?: { allowUnbillable?: boolean; skipEmptySessions?: boolean }): Promise<{ id: string; created: boolean } | null>`
    - Loads the `PricingSource` with RLS'd selects (student including soft-deleted, group, profile, calendar), plus the session count for per-session (present/late attendance of the student in that month, any group).
    - `INSERT … ON CONFLICT (tenant_id, student_id, month) DO NOTHING`.
    - Unbillable: returns `null`, unless `allowUnbillable`, in which case it inserts zero amounts with `mode 'monthly'`.
    - `skipEmptySessions`: returns `null` for a per-session invoice with 0 sessions.
    - Audits `invoice.generated` (job) or `invoice.created`.
  - `recompute(trx, tenantId, invoiceId, actor: AuditActor): Promise<{ before: InvoiceMoney; after: InvoiceMoney }>`
    - Loads the invoice and its events and calls `deriveInvoiceState`.
    - Updates the cache columns (an unchanged state writes the same values, so no seq bump).
    - Upserts the overpayment conflict: it opens when `overpaid > 0`, updates `amount` while open, and resolves as `cleared` when `overpaid` returns to 0. Audits `money_conflict.raised` on open.
    - Recomputes the student's credit (below).
  - `recomputeCredit(trx, tenantId, studentId, actor)`:
    - `balance = Σ invoices.overpaid − Σ counted credit events − Σ refunds` for the student.
    - `balance < 0` opens or updates `credit_overdrawn` (amount = −balance). Otherwise it clears that conflict.
  - `type AuditActor = { type: 'staff'; id: string } | { type: 'system' }`.
- Views:
  - `invoiceView`: `{id, studentId, month, groupId, mode, sessionCount, pricing, gross, discount, adjustmentsTotal, net, collected, overpaid, remaining, status, lastReopenTs, issuedOn, dueOn, origin, cancelledAt, cancelReason, updatedAt}`.
    - `remaining` = cancelled ? `"0.00"` : `max(0, net − collected)`.
    - Clients derive per-event `counted` as `effectiveTs >= lastReopenTs`.
  - `paymentEventView`: `{id, studentId, invoiceId, month, kind, amount, method, note, clientTs, effectiveTs, receivedAt, actorId}`.
  - `studentCreditView`: `{studentId, balance}`.
  - `moneyConflictView`: `{id, studentId, invoiceId, kind, amount, paymentEventId, status, resolution, resolvedBy, resolvedAt, createdAt}`.
  - `calendarView`: `{id, month, percent}`.
- Feed entities: `invoices`, `payment_events`, `student_credits`, `money_conflicts`, `billing_calendar`, with permissions per Global Constraints.

- [ ] **Step 1: Write the failing tests:**
  - Catalog (`migrate.e2e-spec.ts`): `APP_GRANTS` adds `billing_calendar: CRUD`, `invoices`/`student_credits`/`money_conflicts: ['SELECT','INSERT','UPDATE']`, `payment_events: ['SELECT','INSERT']`. The RLS, composite-FK and feed-trigger catalog tests pass. As the app role with tenant set, `update payment_events set amount = 1` and `delete from payment_events` reject with `42501`.
  - `ledger-db.e2e-spec.ts`:
    - Inside `SyncWriter.run`, `ensureInvoice` for a student in a `250.00` group returns `created:true`, then `created:false` on a second call. One row. `net` reads `"250.00"`. `due_on` reads `2026-11-30` for month `2026-11`.
    - Inserting `invoices` with `adjustments_total = -300` on gross 250 → `23514`.
    - Two `payment` events of `250.00` inserted, then `recompute` → `status 'paid'`, `overpaid "250.00"`, `student_credits.balance "250.00"`, one open `overpayment` conflict. A second `recompute` adds no seq (R9: read the head first).
    - Feed as owner returns the `invoices`, `payment_events`, `student_credits` and `money_conflicts` upserts with views as above. A cashier (no `view_payments`) receives `invoices` only.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run full e2e → PASS. Commit `feat(money): invoice ledger schema, recompute, credit, feed entities`.

### Task 5: `payment.record` and `payment.reopen`

**Files:**
- Create: `apps/api/src/money/payment.commands.ts`, `apps/api/test/support/money.ts` (`seedBillableStudent(app, token, {price, mode?, joinDate?}) → {studentId, groupId}`, `invoiceOf(tdb, tenantId, studentId, month)`, `currentCairoMonth(offset = 0)`)
- Test: `apps/api/test/money/payments.e2e-spec.ts`

**Interfaces:**
- `payment.record {studentId, month, amount: PositiveMoney, method?: 'cash'|'instapay'|'wallet'|'other' (default 'cash'), note?: string ≤ 500}` (`collect_payments`).
  - Steps: validate the month range, then `ensureInvoice(…, 'payment', {allowUnbillable:true})`.
  - Insert the event with `kind 'payment'`, `id = ctx.commandId`, `client_ts = ctx.clientTs`, and `effective_ts` per Global Constraints.
  - If the invoice has `last_reopen_ts` and `effective_ts < last_reopen_ts`, open a `voided_payment` conflict with `payment_event_id`.
  - Then `recompute` and audit `payment.recorded`.
  - Result: `{entityId: invoiceId, data: {status, collected, remaining, overpaid}}`.
- `payment.reopen {studentId, month, seenCollected: Money, reason?: string ≤ 500}` (`edit_invoices`). A missing invoice → `not_found`.
  - Steps: `voided = voidedBy(R, events, last_reopen_ts)`, then insert the reopen event.
  - If `voided > seenCollected`, open a `voided_payment` conflict with `amount = voided − seenCollected` (payments the reopening device never saw).
  - Then `recompute` and audit `payment.reopened` (before/after).
- Student lookup includes soft-deleted students. An unknown or cross-tenant student → `not_found`.

- [ ] **Step 1: Write the failing tests:**
  - **Happy path:** monthly `250.00` student, payment `100.00` → `partial`, remaining `"150.00"`, one event, audit row. Then `150.00` → `paid`.
  - **Missing invoice:** payment for a month with no invoice creates it with `origin 'payment'` and net `"250.00"`.
  - **Unbillable months:** payment `200.00` for a holiday month (set `billing_calendar` 0 via owner SQL here; Task 7 adds the command) → invoice net `"0.00"`, `overpaid "200.00"`, credit `"200.00"`, conflict `overpayment`.
  - **Review Focus 1:** two "devices" pay `250.00` each on a `250.00` invoice → state as in Review Focus 1. Resending both batches → `replayed:true`, event count 2, `last_seq` unchanged.
  - **Review Focus 2 (commands):** P0, P1, R, P2 with explicit `clientTs` (day1 = two days ago) → final `collected "200.00"`, `partial`.
    - Exactly one `voided_payment` conflict, `amount "50.00"`, `paymentEventId` = P2's command id.
    - R's `seenCollected "100.00"` equals what it voided, so it raises no conflict.
  - **Reopen voiding unseen payments:** reopen with `seenCollected "0.00"` after one `100.00` payment → `voided_payment` `"100.00"`.
  - **Clock clamp:** clientTs 1 day in the future → stored `effective_ts` ≤ `received_at + 5 min`.
  - **Rejections:** amount `"0"` → `validation_failed`. Month `addMonths(current, 3)` → `validation_failed`. Tenant B's student → `not_found`, byte-identical to a random uuid. An assistant (no `collect_payments`) → `forbidden`. Reopen by a role lacking `edit_invoices` → `forbidden`.
  - **Never refuse money:** owner SQL sets `tenants.status='suspended'` → `payment.record` is `applied`. Payment for a soft-deleted student → `applied`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): payment.record and payment.reopen ordered by client time`.

### Task 6: Invoice commands (create, cancel, uncancel, manual adjust)

**Files:**
- Create: `apps/api/src/money/invoice.commands.ts`
- Test: `apps/api/test/money/invoices.e2e-spec.ts`

**Interfaces (all `edit_invoices`; invoice addressed by `{studentId, month}`):**
- `invoice.create {studentId, month}` → `ensureInvoice(…, 'manual')`.
  - Already existing → `applied` with `entityId` = the existing id (idempotent, like `lesson.create`).
  - Unbillable → `not_billable`.
- `invoice.cancel {studentId, month, reason?: string ≤ 200}`:
  - `collected > 0` → `invoice_has_payments` (reopen first).
  - Sets `cancelled_at`, `cancel_reason 'manual'`, then `recompute`. Audit `invoice.cancelled`.
  - Already cancelled → `applied`, no write.
- `invoice.uncancel {studentId, month}` → clears both columns, then `recompute`. Audit `invoice.uncancelled`.
- `invoice.adjust {studentId, month, delta: SignedMoney, reason: string 1..200}`:
  - `adjustments_total += delta`. A resulting net < 0 → `validation_failed` (`23514`).
  - Then `recompute`. Audit `invoice.adjusted`.
  - The `invoice_adjustments` history row for a manual adjustment is added in Task 7; this task records it in the audit only.

- [ ] **Step 1: Write the failing tests:**
  - `invoice.create` twice with different command ids → both `applied`, same `entityId` = `invoiceId(s, month)`, one row. For a student with no group and not private → `not_billable`.
  - Cancel an unpaid invoice → `status 'cancelled'`, `remaining "0.00"`. Cancel one with `50.00` collected → `invoice_has_payments`.
  - Payment `100.00` on a cancelled invoice → `applied`, `overpaid "100.00"`, credit `"100.00"`, `overpayment` conflict.
  - Uncancel → `partial` with net `"250.00"`, overpaid `"0.00"`, conflict `resolved/cleared`, credit `"0.00"`.
  - `invoice.adjust {delta:"-50.00"}` → net `"200.00"`. `{delta:"-500.00"}` → `validation_failed`.
  - A cashier with `edit_invoices` revoked → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): invoice create, cancel, uncancel, manual adjust`.

### Task 7: Repricing, adjustment proposals, billing calendar

**Files:**
- Create: `apps/api/migrations/0017_invoice_adjustments.sql`, `apps/api/src/money/{repricer,adjustment.commands,calendar.commands,money.hooks}.ts`
- Modify: `apps/api/src/sync/commands/command.registry.ts`, `apps/api/src/sync/commands/commands.service.ts`, `apps/api/src/sync/commands/command.types.ts`, `apps/api/src/money/invoice.commands.ts` (`invoice.adjust` also inserts a `manual`/`confirmed` row), `apps/api/test/db/migrate.e2e-spec.ts`
- Test: `apps/api/test/sync/after-apply-hooks.e2e-spec.ts`, `apps/api/test/money/repricing.e2e-spec.ts`

**Interfaces:**
- Engine extension point:
  - `type AfterApplyHook = (ctx: CommandContext, payload: unknown, result: { entityId?: string; data?: object }) => Promise<void>`.
  - `CommandRegistry.afterApply(type: string, hook: AfterApplyHook): void` and `hooksFor(type): AfterApplyHook[]`.
  - `CommandsService.applyOne` awaits every hook after `handler.apply`, inside the same savepoint. A hook's `CommandRejection` rejects the whole command and rolls back the handler's writes. Any other error → `retry`.
- DDL `invoice_adjustments`:
  - Keys: `id uuid PRIMARY KEY` (newId), `invoice_id uuid NOT NULL` (composite FK), `student_id`, `month`.
  - Content: `kind text CHECK (kind IN ('rules','manual'))`, `delta numeric(12,2) NOT NULL CHECK (delta <> 0)`, `proposed_pricing jsonb`, `proposed_gross numeric(12,2)`, `proposed_discount numeric(12,2)`, `CHECK ((kind = 'rules') = (proposed_gross IS NOT NULL))`.
  - Reason: `reason text NOT NULL CHECK (reason IN ('student_changed','group_changed','rules_changed','calendar_changed','manual'))`, `note text`.
  - Status: `status text CHECK (status IN ('proposed','confirmed','dismissed','superseded'))`, `CHECK (kind = 'rules' OR status = 'confirmed')`.
  - Actors: `created_by uuid NULL` (null = system), `decided_by uuid`, `decided_at`, `created_at`.
  - Partial unique index `(tenant_id, invoice_id) WHERE status = 'proposed'`.
  - Grants SELECT, INSERT, UPDATE. Feed entity `invoice_adjustments` (`view_invoices`): `{id, invoiceId, studentId, month, kind, delta, proposedGross, proposedDiscount, reason, note, status, createdBy, decidedBy, decidedAt, createdAt}`.
- `Repricer`:
  - `repriceStudent(trx, tenantId, studentId, reason, actor)`, `repriceGroup(trx, tenantId, groupId, reason, actor)`, `repriceTenant(trx, tenantId, reason, actor)`, `repriceMonth(trx, tenantId, month, reason, actor)`.
  - Each returns `{ repriced: string[]; proposed: string[]; cancelled: string[]; restored: string[] }`.
  - The window for student, group and tenant repricing is invoices with `month >= tenant current month`. `repriceMonth` takes only that month, regardless of the window.
- Hooks (`money.hooks.ts`):
  - `student.patch` → `repriceStudent(…, 'student_changed')`.
  - `group.patch` → `repriceGroup(…, 'group_changed')` (invoices with that `group_id` plus current students of the group).
  - `profile.patch` → `repriceTenant(…, 'rules_changed')` only when `fields` has `siblingDiscountPercent` or `halfMonthThreshold`.
- Commands:
  - `invoice_adjustment.confirm {id}` (`edit_invoices`): only `proposed` (otherwise `adjustment_not_open`). Copies `proposed_pricing/gross/discount` into the invoice, sets status `confirmed`, then `recompute`. Audit `adjustment.confirmed`.
  - `invoice_adjustment.dismiss {id}` → status `dismissed`. Audit.
  - `billing_calendar.set {month, percent: int 0..100}` (`manage_settings`): 100 deletes the row (tombstone), otherwise upserts it with `id = calendarRowId(month)`. Then `repriceMonth(…, 'calendar_changed')`. Audit `billing_calendar.changed` with before/after.

**Algorithm — `repriceInvoice(inv)` (not determined by the tests; implement exactly):**
```
fresh  = pricingInputsFor(current source)              // null = not billable
count  = inv.mode == 'per_session' ? sessionCount(inv) : null
if inv.cancelled:
    if inv.cancel_reason in ('holiday','no_sessions') and fresh and amount(fresh,count).net > 0:
        set pricing/amounts from fresh, clear cancel  -> restored
    return
if inv.collected == 0:                                  // unpaid (incl. fully voided by reopen)
    if fresh == null and reason == 'calendar_changed':  cancel 'holiday' -> cancelled
    elif fresh: set pricing/gross/discount/mode/group_id/session_count from fresh when different
                -> repriced (audit invoice.repriced before/after)
    supersede any open proposal; recompute; return
kept = inv.mode == 'per_session' ? amount(inv.pricing, count) : {inv.gross, inv.discount}
write kept in place if it differs (attendance count only)
target = fresh ? amount(fresh, count) : {gross: 0, discount: 0}
delta  = (target.gross - target.discount) - (kept.gross - kept.discount)
if delta == 0: supersede open proposal
elif open proposal has the same proposed amounts: nothing
elif latest dismissed proposal has the same proposed amounts: nothing   // a dismissal is not re-proposed
else: mark open proposal 'superseded'; insert proposal {delta, proposed_*} -> proposed (audit adjustment.proposed)
recompute
```

- [ ] **Step 1: Write the failing tests:**
  - `after-apply-hooks.e2e-spec.ts` (test-only handler and hook through `createTestApp({providers})`):
    - A hook runs after the handler and sees its write.
    - A hook throwing `CommandRejection('x')` → result `rejected x`, handler write rolled back, nothing stored except the rejection.
    - A hook throwing `Error` → `retry`.
  - **Review Focus 3** as stated (with `100.00` paid, the invoice stays `partial`, net `"200.00"`).
  - **Discount change after full payment:** `student.patch {discountType:'custom', discountValue:'50.00', discountIsPercent:false}` on a `paid` `250.00` invoice → net still `"250.00"`, `paid`, proposal `delta "-50.00"`. Confirm → net `"200.00"`, `overpaid "50.00"`, credit `"50.00"`, `overpayment` conflict.
  - **Dismissal sticks:** dismiss → no new proposal on an identical `student.patch` replay with a new command id.
  - **Unpaid repricing is in place:** `group.patch` on an unpaid invoice → in place, audit `invoice.repriced` with `before.net "200.00"`, `after.net "350.00"`, no proposal.
  - **Window:** an unpaid invoice of the previous month is untouched.
  - **Calendar:** `billing_calendar.set {month: M, percent: 0}` → unpaid invoice of M `cancelled` with `cancelReason 'holiday'`; a partially paid one gets a proposal to `"0.00"`. `{percent: 50}` → the holiday-cancelled invoice is restored at `"125.00"`. `{percent: 100}` → feed `billing_calendar` `op:'delete'`.
  - **Profile rules:** `profile.patch {siblingDiscountPercent: 25}` reprices an unpaid sibling invoice to discount `"62.50"`.
  - **No-op edits:** a `profile.patch {slogan}` without billing fields changes no invoice and adds no seq beyond the profile's own.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run full e2e → PASS. Commit `feat(money): repricing with adjustment proposals, billing calendar`.

### Task 8: Per-session invoices from attendance

**Files:**
- Modify: `apps/api/src/money/money.hooks.ts` (hooks on `attendance.mark`, `attendance.clear`), `apps/api/src/money/repricer.ts` (`refreshSessions(trx, tenantId, studentId, month, actor)`)
- Test: `apps/api/test/money/per-session.e2e-spec.ts`

**Interfaces:**
- `refreshSessions`:
  - Runs when the student's current group is `per_session`, or when an invoice for `monthOf(date)` exists with `mode 'per_session'`.
  - Missing invoice and count > 0 → `ensureInvoice(…, 'attendance', {skipEmptySessions:true})`. Existing invoice → `repriceInvoice`.
  - An unpaid invoice whose count drops to 0 → `cancel_reason 'no_sessions'`. It is restored when sessions return.
- Sessions counted: the student's `present`/`late` attendance in the month across all groups, priced at the invoice's `pricing.unitPrice`.
- A paid per-session invoice: a count change applies in place (`kept`). A `pricePerSession` change becomes a proposal.

- [ ] **Step 1: Write the failing tests** (per-session group, `75.00` per session):
  - Mark `present` on 3 dates → invoice `origin 'attendance'`, `sessionCount 3`, net `"225.00"`. Re-marking `late` on one date keeps 3. `absent` → 2, `"150.00"`.
  - Payment `150.00` → `paid`. Another `present` → net `"225.00"`, `partial`, remaining `"75.00"`, no proposal.
  - `group.patch pricePerSession "80.00"` → proposal `delta "15.00"` (3 × 5).
  - Clearing all marks of an unpaid month → `cancelled/no_sessions`. A new mark → restored.
  - Prepayment `300.00` before any session → invoice net `"0.00"`, `overpaid "300.00"`, conflict open. 4 sessions marked → net `"300.00"`, `overpaid "0.00"`, conflict `cleared`, credit `"0.00"`.
  - A monthly-group student's attendance never creates or touches an invoice.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): per-session invoices follow attendance`.

### Task 9: Credit and conflict commands

**Files:**
- Create: `apps/api/src/money/credit.commands.ts`
- Test: `apps/api/test/money/credit.e2e-spec.ts`

**Interfaces (all `edit_invoices`):**
- `credit.apply {studentId, month, amount: PositiveMoney}`:
  - `ensureInvoice(…, 'manual')` (unbillable → `not_billable`).
  - `amount > balance` → `insufficient_credit`. `amount > remaining` of the target → `exceeds_remaining`.
  - Inserts a `kind 'credit'` event (id = commandId, `effective_ts` per Global Constraints), then `recompute`. Audit `credit.applied`.
- `credit.refund {studentId, amount: PositiveMoney, note?: string ≤ 500}`:
  - `amount > balance` → `insufficient_credit`.
  - Inserts a `kind 'refund'` event (cash returned to the family), then `recomputeCredit`. Audit `credit.refunded`.
- `money_conflict.resolve {id, action: 'acknowledge' | 'restore_payment'}`:
  - The conflict must be `open` (otherwise `conflict_not_open`). `restore_payment` is valid only for `voided_payment` (otherwise `validation_failed`).
  - `restore_payment` inserts a `payment` event of `conflict.amount` on the conflict's invoice with `id = commandId`, `client_ts = effective_ts = now` and `note 'restored <conflict id>'`, then `recompute`.
  - Sets `resolution` (`acknowledged` / `payment_restored`), `resolved_by`, `resolved_at`. Audit `money_conflict.resolved`.
- **Credit is never applied automatically** (see Decisions).

- [ ] **Step 1: Write the failing tests:**
  - From the Review Focus 1 state (credit `"250.00"`):
    - `credit.apply` `250.00` to the next month (net `"250.00"`) → next invoice `paid` via one `credit` event. Credit `"0.00"`. The original overpayment conflict is still `open` until resolved.
    - `credit.apply` `1.00` more → `insufficient_credit`.
  - `credit.refund` `100.00` from a `250.00` credit → balance `"150.00"`, one `refund` event with `invoiceId null`. `credit.refund` `200.00` → `insufficient_credit`.
  - **Credit overdrawn:** after applying `250.00` credit, `payment.reopen` on the source invoice (seenCollected `"500.00"`) → source collected `"0.00"`, balance `"-250.00"`, one open `credit_overdrawn` conflict `amount "250.00"`.
  - **Restoring a voided payment:** `money_conflict.resolve {restore_payment}` on the Task 5 `voided_payment` (`50.00`) → a new counted event, invoice collected `+50.00`, conflict `resolved/payment_restored`. Resolving again → `conflict_not_open`. `restore_payment` on an `overpayment` conflict → `validation_failed`.
  - An assistant without `edit_invoices` → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): explicit credit apply/refund and conflict resolution`.

### Task 10: Monthly invoice job

**Files:**
- Create: `apps/api/src/money/{invoice-job,invoice-scheduler}.ts`
- Modify: `apps/api/src/config/env.ts`, `apps/api/.env.example`, `deploy/.env.example`, `apps/api/test/support/app.ts` (env default `INVOICE_JOB_ENABLED: false`)
- Test: `apps/api/test/money/invoice-job.e2e-spec.ts`

**Interfaces:**
- `InvoiceJob.runOnce(now: Date, hooks?: { onInvoice?: (tenantId: string, n: number) => void }): Promise<{ tenants: number; created: number; failed: string[] }>`
  - Reads `select id from tenants order by id` (app role has SELECT; `tenants` has no RLS). All statuses are included (see Decisions).
  - Per tenant, in its own `SyncWriter.run(tenantId, …)`:
    - `today = tenantTodaySql(profile.timezone, now)`.
    - `months = [addMonths(monthOf(today), -1)] ∪ (day(today) >= bill_day ? [monthOf(today)] : [])`.
    - For each month, take students with `deleted_at IS NULL`, `status = 'active'` and `monthOf(coalesce(join_date, created_at::date)) <= month`.
    - Call `ensureInvoice(…, 'job', {skipEmptySessions:true})`. Per-session students are created only when they have sessions; attendance normally creates them first.
    - Existing invoices, including cancelled ones, are never touched.
  - A tenant that throws is rolled back, logged, and listed in `failed`; the run continues with the next tenant.
- `InvoiceScheduler` (`OnApplicationBootstrap`/`OnApplicationShutdown`):
  - When `INVOICE_JOB_ENABLED`, it runs `runOnce(new Date(clock()))` 30 s after boot and every `INVOICE_JOB_INTERVAL_MS`.
  - An in-process `running` flag skips overlapping ticks. Several API processes are safe by construction (tenant lock + `ON CONFLICT DO NOTHING`).
  - Uses the `CLOCK` token.

- [ ] **Step 1: Write the failing tests** (students joined `2026-11-01` in a `250.00` monthly group unless stated):
  - **Review Focus 4, time zones:**
    - Cairo boundaries exactly as listed (two tenants; the July case uses students joined `2026-07-01`).
    - A tenant on `Asia/Dubai` (UTC+4) at `2026-11-24T20:00:00Z` (00:00 local on the 25th) → created, while Cairo at the same instant → not created.
  - **Review Focus 4, idempotency:**
    - A second `runOnce` with the same `now` → `created 0`, `last_seq` and `audit_log` count unchanged.
    - `Promise.all` of two runs → invoice count = students, `invoice.generated` audits = students.
  - **Review Focus 4, crash mid-tenant:** `onInvoice` throws at tenant B's 2nd invoice → B 0 invoices, A complete, `failed [B]`. Rerun → B complete, A's `last_seq` unchanged.
  - **Catch-up:** `now` = `2026-12-03` Cairo, student joined `2026-11-20` and created after Nov 25 → November invoice net `"125.00"` (half month). No December invoice yet (before bill day).
  - **Exclusions:**
    - Student `status 'inactive'` or soft-deleted → none.
    - A holiday month (calendar 0) → none.
    - A manually cancelled existing invoice stays cancelled.
    - A `suspended` tenant still gets invoices.
  - **Review Focus 5:**
    - `Promise.all([postCommands(payment.record s 2026-11 "250.00"), job.runOnce(2026-11-25T08:00Z)])` → one invoice, `paid`, net `"250.00"`. The `origin` is whichever ran first, and the other path did not alter it.
    - Two concurrent batches paying `"125.00"` each on another student's missing month → one invoice, `collected "250.00"`, `paid`.
  - **Scheduler:** with the env enabled, a 100 ms interval and an injected clock, `runOnce` is called at least twice and never concurrently (spy).
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(money): idempotent tenant-timezone monthly invoice job`.

### Task 11: Month report, protocol doc, drift guard

**Files:**
- Create: `apps/api/src/money/{reports.controller,reports.service}.ts`, `apps/api/test/money/reports.e2e-spec.ts`
- Modify: `docs/SYNC_PROTOCOL.md`, `apps/api/test/sync/protocol-doc.e2e-spec.ts` (unchanged logic; it must pass with the new registrations)

**Interfaces:**
- `GET /reports/money?month=YYYY-MM` (`@RequirePermission(Permission.ViewReports)`). Bad month → `400 validation_failed`.
- Response: `200 {month, expected, collected, outstanding, overdueOutstanding, creditTotal, counts: {invoices, paid, partial, pending, overdue, cancelled}}`, all money strings.
  - `expected` = Σ net of non-cancelled invoices of the month.
  - `collected` = Σ min(collected, net) of the same invoices (overpayment excluded; it is credit).
  - `outstanding` = Σ max(0, net − collected) of the same invoices.
  - `overdueOutstanding` = the same restricted to `displayStatus = 'overdue'` at tenant today.
  - `creditTotal` = Σ positive `student_credits.balance` of the tenant.
  - Invariant: `expected = collected + outstanding`.
- `SYNC_PROTOCOL.md`:
  - A `### \`<type>\`` section with a `Permission:` line for each of the 12 new commands.
  - Six rows in "Feed entities".
  - A new "Money" section covering:
    - the invoice natural id and namespace (verbatim);
    - `clientTs` is now used for reopen ordering (replaces the 2a "never used" wording) and the 5-minute clamp;
    - how to derive `counted` and `overdue` on the device;
    - `seenCollected` semantics;
    - the new rejection codes;
    - "never refuse money";
    - the client rule that a payment is always a delta (never a running total).

- [ ] **Step 1: Write the failing tests:**
  - Three invoices of the month with nets `250`, `250`, `100`, collections `250`, `100`, `0`, plus one cancelled invoice (`300`) → `expected "600.00"`, `collected "350.00"`, `outstanding "250.00"`.
  - An extra `50.00` overpayment on the first invoice leaves `collected "350.00"` and makes `creditTotal "50.00"`.
  - Dates set so one unpaid invoice is past `dueOn + graceDays` → `counts.overdue 1` and `overdueOutstanding` equals its remaining.
  - Cashier (no `view_reports`) → 403. `month=2026-13` → 400.
  - Drift test: every new command and feed entity is documented with matching permission.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement and write the doc. **Step 4:** Run full `pnpm -C apps/api lint typecheck test test:e2e` → PASS. Commit `feat(money): month money report; docs(sync): money protocol`.

---

## Phase 2b exit criteria
- CI green.
- Review Focus tests pass three runs in a row.
- `payment_events` has no UPDATE/DELETE grant (catalog test).
- `grep -rn "parseFloat\|Number(" apps/api/src/money` returns nothing that touches an amount (reviewer check).
- `docs/SYNC_PROTOCOL.md` matches the registries.
- Staging smoke (`deploy/smoke.sh`) extended with one `payment.record` plus `GET /reports/money` returning `OK`.

## Decisions made in this plan
- **The command id is the payment event id.** Idempotency is already guaranteed by `sync_commands`; a second id adds a way to diverge.
- **All payments carry amounts.** "Paid" is derived (`collected >= net`), with no "mark paid" event. Badawy's paid-vs-installment split existed only to stay compatible with old apps.
- **Reopen voids events older than its `client_ts`; payments are summed in any order.** This is the spec §5 / §3.3 rule, expressed so the state is a pure function of the event set (permutation-tested).
- **`seenCollected` on reopen plus a `voided_payment` conflict.** client_ts ordering alone could silently void cash the reopening device never saw. The teacher must see it (anti-goal: lost payment).
- **A late payment older than the latest reopen is stored, not counted, and raised as a conflict.** This keeps Badawy's rule without dropping cash silently. `restore_payment` is one tap.
- **Derived columns are cached on `invoices` and written only by `recompute` from the full ledger.** Feed rows carry the state and the device never re-derives money, yet the source of truth stays the append-only log.
- **Overdue is never stored; clients derive it from `dueOn + graceDays`.** A time-based flip would produce no feed entry (Badawy defect B), and a grace-day change then applies everywhere instantly.
- **Overpayment becomes student credit plus a conflict, and credit is applied or refunded only by explicit command.** Applying it automatically would hide the double collection the conflict exists to show, and the teacher may prefer to return the cash.
- **Credit may go negative after a reopen, which raises `credit_overdrawn`.** Refusing the reopen would block correcting a mistake; the conflict keeps it visible.
- **Paid invoices keep a pricing snapshot, and rule changes become proposals.** This is spec §5. A proposal is superseded by newer rules and never re-proposed once dismissed, so the teacher is not nagged.
- **Unpaid invoices are repriced in place, but only for the current month and later. Calendar changes apply to their own month.** A December fee change must not rewrite an unpaid July bill.
- **Per-session attendance counts change paid invoices in place; per-session price changes are proposals.** Attendance is the bill itself. Freezing it after payment loses later sessions (a Badawy gap).
- **Per-session counts include present/late attendance in any group.** A make-up session in another group is still a session the student attended.
- **The sibling discount applies only to `discountType 'sibling'` at the tenant percentage, never inferred from `familyId`.** Badawy dropped auto sibling discounts. Spec §7 keeps the percentage as a rule the teacher opts each student into.
- **Calendar partial months round to whole pounds; everything else rounds to the piastre, half-up.** This matches Badawy's billing that teachers already know.
- **Payments for unbillable months create a zero invoice, and the excess becomes credit.** Money is never refused (anti-goal). Per-session prepayment is absorbed automatically as sessions accrue.
- **System cancellations (`holiday`, `no_sessions`) reverse automatically; manual cancellations never do.** The teacher's decision is final, the system's is not.
- **The invoice job is an in-process interval runner, not BullMQ, in 2b.** Correctness comes from the tenant lock and `ON CONFLICT DO NOTHING`, not the queue. `runOnce(now)` is a pure entry point 2d can wrap in a BullMQ repeatable job unchanged.
- **The job runs hourly and bills the previous month plus the current month once `bill_day` is reached in the tenant's time zone.** It self-heals downtime across a month boundary and back-dated joins without unbounded catch-up from wrong join dates.
- **Time-zone math is done in Postgres with IANA names, and tests cover Egyptian DST.** Egypt has observed DST since 2023, so a fixed +2 offset is wrong half the year.
- **The job bills tenants in every status, including suspended.** It is cheap, nothing is missing when the tenant is restored, and spec §8 keeps data intact.
- **One transaction per tenant per job run.** A crash rolls back only that tenant, and a rerun completes it.
- **Repricing runs from after-apply hooks in the command engine, not inside 2a handlers.** The repricing commits atomically with the triggering change, and the 2a modules stay unaware of money.
- **The `payment_events` grant is INSERT-only.** Append-only is enforced by the database, not by code review.
- **Payment methods are `cash | instapay | wallet | other`.** These are the common Egyptian channels; Badawy's `qr_scan` was a capture method, not a payment method.
- **The report counts overpayment as credit, not as month collection.** `expected = collected + outstanding` then always holds.
- **Tables carry `student_id` with `(tenant_id, student_id)` indexes; no family endpoints in 2b.** Phase 2e reads per access code without schema change.
