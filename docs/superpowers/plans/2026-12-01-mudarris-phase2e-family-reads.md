# Mudarris Phase 2e — Family Read Endpoints Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A read-only REST API for the Family app. One device token (redeemed from one parent or student access code) reads exactly one student at one teacher:
- the teacher's public branding;
- the student's own summary (group, schedule, status);
- attendance and homework by month;
- money, for parent scope only;
- exam results, with the interface fixed now and filled by 2c;
- a combined `home` payload for the first screen in one round trip.

Every response carries a strong ETag, so a pull-to-refresh with nothing new costs a 304 and no body. Student scope never sees an amount, anywhere. No route accepts a student id.

**Architecture:** Builds on `main` after Phase 2b (`cb5643d`). Everything lives in `src/family/`:
- `FamilyAuthGuard` (Phase 1) resolves `{tenantId, studentId, scope, deviceId}` from `Authorization: Family <token>`. It is hardened here: deleted student → 401, a per-device rate limit, and a per-IP limit on failed lookups.
- One `FamilyReadService` runs each request inside a single `withTenant` transaction (RLS stays on) and only ever filters by the context's `student_id`. Scope shaping happens in **separate serializer functions per scope** (`*.parent.ts` / `*.student.ts` views). A student view type has no amount field to forget to delete.
- A `FamilyEtagInterceptor` hashes the final body with the scope. It answers `304` when `If-None-Match` matches. The guard runs first, so a revoked token gets 401, never 304.
- Exams go through a `FAMILY_EXAMS_SOURCE` provider. 2e binds an empty source, and 2c rebinds it. No family route or response shape changes when 2c lands.
- No new tables and no migrations.

**Tech Stack:** Phase 2b stack. Nothing new.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md` §3.1 (family access model), §3.2 (data ownership), §3.3 (Family app content: parent = payments, attendance, homework, exams, teacher links; student = same minus amounts), §3.4 (teacher branding), §5 last line ("Family app is online-first: read endpoints + local cache"), §8 (suspended = read-only, data kept). Rulings: `docs/decisions/phase1-rulings.md` (R6, R7, R17 fail-closed), `phase2a-rulings.md` (R11 deleted student loses access), `phase2b-rulings.md` (R13/R15 counted events). Port reference (read-only):
- `~/Projects/DM/apps/parent_app/lib/features/{home,payments,attendance,homework,exams}/*_repository.dart`
- `~/Projects/DM/supabase/functions/student-portal/home.ts` (`subscriptionOf`: the student sees paid/due/overdue, never amounts)

## Global Constraints

Inherited unchanged from Phase 1, 2a and 2b:
- RLS through `withTenant`. Every query also filters `tenant_id` and `student_id` explicitly (defence in depth).
- Errors use `{error:{code,message}}`. A foreign or unknown id → `404 not_found`, byte-identical to a random uuid.
- Money is JSON decimal strings, and arithmetic goes only through `src/common/money.ts`. Dates are `YYYY-MM-DD` read via `to_char` (2b R5). Overdue is derived, never stored: `displayStatus(status, dueOn, graceDays, tenantToday)` from `src/money/ledger.ts`.
- Every new route is fail-closed (P1 R17 / 2a R2). Family routes live only in `FamilyController`, which carries the class-level `@FamilyAuthenticated()`. `POST /family/redeem` stays the only public family route.
- No change to `sync_changes`, the command registry or the feed registry. Family reads do not use the staff change feed.
- No migrations are expected. If one becomes necessary, it starts at `0060_` (the controller renumbers parallel plans).

Family-specific (exact values):
- **Auth header:** `Authorization: Family <deviceToken>`. Any failure is `401 unauthorized` with one fixed message (`Invalid device token`):
  - missing token, unknown token, revoked device, rotated or deactivated code (existing `family_device_lookup`);
  - **student `deleted_at` not null or row missing** (new check in the guard, inside the same `withTenant` as the `last_seen_at` touch).
  - The family app must drop the key on 401. It is never retried.
- **Scope rule:** `scope = 'student'` responses contain **no amount**. That means no key in `AMOUNT_KEYS = ['amount','gross','discount','adjustmentsTotal','net','collected','paid','remaining','overpaid','balance','creditBalance','outstanding','outstandingTotal','price','pricePerMonth','pricePerSession','customMonthlyFee','fee']` at any depth, and no string value matching `^-?\d{1,10}\.\d{2}$` at any depth. `GET /family/money` with student scope → `403 forbidden_scope`.
- **Never exposed to either scope:**
  - staff ids (`marked_by`, `actor_id`) and internal ids beyond the row's own id;
  - payment internals: reopen events, voided events, `seen_*`, `restores_event_id`, `client_ts`, `received_at`, payment `note`;
  - the invoice `pricing` snapshot, `origin`, `last_reopen_ts` and `overpaid`;
  - money conflicts and adjustment proposals;
  - the student's phones, parent name/phone, discount fields, `custom_monthly_fee`, `exemption_reason`, `family_id`, `notes`, `card_code`;
  - billing rules and the tenant's `status`.
- **Notes:** attendance/homework `notes` (teacher-written) go to **parent scope only**.
- **Months:** `?month=YYYY-MM` (`zMonth`) means the calendar month in the tenant time zone (`teacher_profiles.timezone`).
  - Omitted → the tenant's current month at request time (`CLOCK`).
  - The allowed range is `2020-01` to tenant current month + 2 (`MIN_MONEY_MONTH`, same as money). Outside it → `400 validation_failed`.
- **Tenant today** = `tenantTodaySql(tz, new Date(clock()))`. It is computed once per request and returned as `today` in every response that derives anything from it. The client never derives overdue itself.
- **Caching headers on every `GET /family/*` 200 and 304:**
  - `ETag: "f1.<base64url(sha256('f1|' + scope + '|' + canonicalJson(body))) first 22 chars>"`
  - `Cache-Control: private, no-cache`
  - `Vary: Authorization`
  - `If-None-Match` is parsed as a comma list. `W/` prefixes are ignored for comparison and `*` matches. A match → `304` with an empty body.
  - Express's automatic weak ETag must not apply on these routes. Our header is set first; a test asserts the exact format.
- **Rate limits** (fixed window via `RateLimiter`, Redis):
  - Authenticated: **120 requests/min per device** (`family:dev:<deviceId>`), across all family routes; over → `429 rate_limited`.
  - Failed token lookups: **30/min per IP** (`family:badtoken:ip:<ip>`); over → `429` before the DB lookup.
  - `FamilyController` is `@SkipThrottle()` for the global 600/min per-IP limiter. Egyptian mobile carriers put many parents behind one CGNAT address.
  - `POST /family/redeem` keeps its own 10/min per IP.
- **Tenant status:** family reads are allowed for `trial | active | past_due | suspended` (spec §8: suspended is read-only, data kept). One function `familyReadsAllowed(status): boolean` returns `true` for all four, so Phase 6 can flip it in one place. The status is not exposed.
- **Freshness:** no family WebSocket in 2e. The client refreshes on app open/resume, on pull-to-refresh and when a 2d push notification arrives. ETag makes this cheap.
- **Audit:** reads are not audited. `last_seen_at` keeps its at-most-hourly touch.
- **Teacher-provided text** (display name, slogan, bio, group name, location) is returned verbatim. All other strings are enum keys the client localizes.

## Review Focus

1. **An amount leaks to student scope through a nested object.** Examples: the `home` money block, a payment array, an exam detail with fees, or the teacher block.
   - For every family route with a seeded student who has a paid invoice, a partial invoice, credit `"50.00"`, a refund, attendance and homework: deep-walk the student-scope JSON. Assert that no key is in `AMOUNT_KEYS` and that no string matches the money regex.
   - The same walk on parent scope must find the money (guards against a vacuous test).
   - `GET /family/money` as student → `403 forbidden_scope`.
   - Test in Task 7, with unit coverage of each `*.student.ts` serializer in Tasks 3–6.
2. **A revoked or rotated device keeps reading through its cached ETag.**
   - The parent token GETs `/family/home` and gets ETag E. The teacher revokes the device (and separately rotates the code). The same request with `If-None-Match: E` → **401**, not 304.
   - A student token sending the parent's ETag for the same student → `200`, with a different ETag (the scope is in the hash).
   - A deleted student (`entity.delete`) → 401 even if the codes were somehow still active. Simulate by re-activating the code row as owner in the test.
   - Test in Task 1.
3. **A sibling's data is reachable by id guessing.**
   - No route takes a student id. `GET /family/exams/:examId` (and any later detail route) filters by the token's student.
   - Siblings A and B share `family_id` in tenant T. A's parent token requesting B's exam id, B's invoice id as an exam id, or a random uuid → three byte-identical `404 not_found` bodies.
   - A's token never sees B's attendance on a day both attended the same group.
   - Tenant U's student with the same name and same group name is never visible.
   - Query-string tricks (`?studentId=<B>`, `?tenantId=<U>`) are ignored. Unknown query keys → `400 validation_failed`, never honoured.
   - Test in Task 7.
4. **The overdue status is stale against the server, or wrong at the grace boundary.**
   - Invoice for `2026-11`: `dueOn 2026-11-30`, `graceDays 5`, unpaid. With `CLOCK` at `2026-12-05T21:59:00Z` (Cairo 23:59, Dec 5) → `pending`. At `2026-12-05T22:00:00Z` (Cairo 00:00, Dec 6) → `overdue`, and the ETag changes with no row changed.
   - `profile.patch graceDays 10` → back to `pending` at the same instant.
   - Student scope at the same instants: `subscription.state` goes `due` → `overdue` → `due`.
   - `payBy` = `2026-12-05` is returned, so the client never computes it.
   - Test in Task 4.
5. **Month boundaries in the tenant time zone.**
   - Attendance on `2026-11-30` and `2026-12-01`. `CLOCK = 2026-11-30T22:30:00Z` (Cairo 00:30, Dec 1). `GET /family/attendance` without `month` → `month '2026-12'` with only the Dec 1 row. `?month=2026-11` → only the Nov 30 row.
   - A tenant with `timezone 'Asia/Dubai'` at `2026-11-30T20:30:00Z` (Dubai 00:30, Dec 1) → `'2026-12'`, while a Cairo tenant at the same instant (22:30, Nov 30) → `'2026-11'`.
   - `?month=2019-12` and current + 3 → `400 validation_failed`.
   - Test in Task 3.

---

### Task 1: Read foundation: guard hardening, ETag interceptor, per-device limits

**Files:**
- Create:
  - `apps/api/src/family/family-etag.interceptor.ts` and `apps/api/src/family/family-etag.spec.ts`
  - `apps/api/src/family/family-read.throttle.ts`
  - `apps/api/src/family/family-read.service.ts` (skeleton + `tenantContext`)
  - `apps/api/src/family/family-query.ts`
  - `apps/api/test/support/family.ts`
  - `apps/api/test/family/family-auth.e2e-spec.ts`
- Modify: `apps/api/src/family/family-auth.guard.ts`, `apps/api/src/family/family.controller.ts`, `apps/api/src/family/family.module.ts` (+ `{provide: CLOCK, useValue: () => Date.now()}`)

**Interfaces:**
```ts
// family-auth.guard.ts — unchanged FamilyContext; canActivate now:
// 1. no/invalid header → count `family:badtoken:ip:<ip>` (30/60s) → 401 (429 when over, checked BEFORE the lookup)
// 2. family_device_lookup(hash) → none → count bad-token → 401
// 3. withTenant(d.tenant_id): select students.deleted_at where id = d.student_id and tenant_id = d.tenant_id
//    → missing or deleted → 401; touch last_seen_at (hourly) in the same trx
export function familyReadsAllowed(status: 'trial' | 'active' | 'past_due' | 'suspended'): boolean; // true for all (Phase 6 hook)

// family-read.throttle.ts
@Injectable() export class FamilyReadThrottleGuard implements CanActivate {} // after FamilyAuthGuard: `family:dev:<deviceId>` 120/60s → 429

// family-etag.interceptor.ts
export const FAMILY_ETAG_VERSION = 'f1';
export function familyEtag(scope: AccessScope, body: unknown): string;          // '"f1.<22 chars>"'
export function ifNoneMatchHits(header: string | undefined, etag: string): boolean; // comma list, W/ ignored, '*' matches
@Injectable() export class FamilyEtagInterceptor implements NestInterceptor {}  // sets ETag, Cache-Control, Vary; 304 + empty body on hit

// family-read.service.ts
export interface TenantReadContext { tz: string; graceDays: number; today: string; currentMonth: string; now: Date }
// loads teacher_profiles(timezone, grace_days) + tenant today/month in one query; missing profile → fail closed 401
async tenantContext(trx: Transaction<DB>, f: FamilyContext): Promise<TenantReadContext>;

// family-query.ts
export const zFamilyMonthQuery: z.ZodType<{ month?: string }>; // .strict(): unknown keys → 400 validation_failed
export function assertFamilyMonth(month: string, currentMonth: string): void; // 2020-01 .. current+2 else 400
```
- `FamilyController` decorators become `@Controller('family') @FamilyAuthenticated() @SkipThrottle() @UseGuards(FamilyReadThrottleGuard) @UseInterceptors(FamilyEtagInterceptor)`. Guard order is auth → throttle.
- `GET /family/me` keeps its shape and gains the ETag headers.
- `test/support/family.ts`:
  - `familyToken(app, staffToken, studentId, scope): Promise<string>` (rotate + redeem)
  - `familyGet(app, token, path, headers?)`
  - `deepKeys(obj): string[]` and `deepStrings(obj): string[]`

- [ ] **Step 1: Write the failing tests** (`family-etag.spec.ts`, `family-auth.e2e-spec.ts`):
  - `familyEtag('parent', b) !== familyEtag('student', b)`. It is stable under key order (canonical JSON) and matches `^"f1\.[A-Za-z0-9_-]{22}"$`.
  - `ifNoneMatchHits('W/"x", "f1.abc"', '"f1.abc"') === true`. `ifNoneMatchHits('*', e) === true`. `ifNoneMatchHits(undefined, e) === false`.
  - `/family/me` → 200 with `ETag`, `Cache-Control: private, no-cache` and `Vary` containing `Authorization`. Repeating with `If-None-Match` → 304 with an empty body and the same ETag.
  - **RF2:** revoke the device → same request with `If-None-Match` → 401. Rotate the code → 401. A student token with the parent's ETag → 200.
  - **RF2:** `entity.delete` the student, then (as owner) set its code `active = true` and its devices `revoked_at = null` → still 401 (guard student check).
  - The 121st request in a minute from one device → 429. A second device of the same student is unaffected.
  - The 31st bad token in a minute from one IP (`trustProxy: 1`, `X-Forwarded-For`) → 429. Good tokens from that IP still work.
  - 700 requests from 6 devices behind one IP all pass (global IP limiter skipped).
  - Tenant set to `suspended` (owner SQL) → reads still 200.
  - `?month=2026-11&studentId=x` on a month route → 400 (unit test of `zFamilyMonthQuery`).
- [ ] **Step 2:** Run `pnpm -C apps/api test -- family-etag && pnpm -C apps/api test:e2e -- family-auth` → FAIL.
- [ ] **Step 3:** Implement. The interceptor reads `req.family.scope` set by the guard. A 304 is `res.status(304)` plus a return of `undefined`, after setting the headers.
- [ ] **Step 4:** Run → PASS, and also `test/family/access-codes.e2e-spec.ts` (unchanged behaviour). Commit `feat(family): read foundation — deleted-student 401, ETag/304, per-device limits`.

### Task 2: Teacher branding `GET /family/teacher`

**Files:**
- Create: `apps/api/src/family/views/teacher.view.ts`, `apps/api/test/family/family-teacher.e2e-spec.ts`
- Modify: `family.controller.ts`, `family-read.service.ts`

**Interfaces:**
```ts
export interface FamilyTeacherView {
  tenantId: string;
  slug: string | null;                         // client builds mudarris.online/<slug>
  displayName: string;                         // teacher_profiles.display_name (teacher text, verbatim)
  honorific: 'mister' | 'ustaz' | 'miss' | 'ustaza';
  gender: 'male' | 'female';
  subjects: string[];
  gradesTaught: string[];                      // grade keys
  slogan: string | null;
  bio: string | null;
  contactPhone: string | null;
  links: { platform: string; url: string }[];  // teacher_links ordered by sort_order, platform
  branding: { logoUrl: null; accentColor: null }; // placeholder until Phase 5 adds the columns; fixed keys now
  timezone: string;
}
export function familyTeacherView(p: TeacherProfileRow, slug: string | null, links: LinkRow[]): FamilyTeacherView;
```
- Same for both scopes. It never includes `billing`, `registrationOpen`, `currency` or tenant status.

- [ ] **Step 1: Write the failing tests:**
  - After `profile.patch` (honorific `miss`, subjects, slogan Arabic text) and two `teacher_link.set` → exact body, Arabic text byte-identical.
  - `deepKeys` contains none of `billDay`, `graceDays`, `billing`, `status`.
  - A second `GET` with the ETag → 304. After `profile.patch slogan` → 200 with a new ETag.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(family): teacher branding read`.

### Task 3: Student summary, attendance, homework

**Files:**
- Create: `apps/api/src/family/views/student.view.ts`, `apps/api/src/family/views/sessions.view.ts`, `apps/api/test/family/family-sessions.e2e-spec.ts`
- Modify: `family.controller.ts`, `family-read.service.ts`

**Interfaces:**
```ts
// GET /family/student
export interface FamilyStudentView {
  id: string; name: string;
  status: 'active' | 'inactive' | 'suspended';
  joinDate: string | null;
  group: { id: string; name: string; subject: string; stage: string; gradeYear: string; isOnline: boolean;
           schedule: FamilyScheduleItem[] } | null; // null if no group or group status 'deleted'
  privateSchedule: FamilyScheduleItem[] | null;   // only when is_private, else null
}
export interface FamilyScheduleItem { day: string; time: string; durationMinutes: number; location?: string }
// GET /family/attendance?month=YYYY-MM   and   GET /family/homework?month=YYYY-MM
export interface FamilyDaysView<S extends string> {
  month: string; today: string;
  counts: Partial<Record<S, number>>;
  days: { date: string; groupId: string; status: S; notes?: string | null }[]; // newest first; `notes` key present only in parent scope
}
export type AttendanceStatus = 'present' | 'absent' | 'late';
export type HomeworkStatus = 'not_submitted' | 'done' | 'not_done' | 'late';
export function familyDays<S extends string>(rows: { date: string; group_id: string; status: S; notes: string | null }[], scope: AccessScope, month: string, today: string): FamilyDaysView<S>;
```
- SQL: `where tenant_id = f.tenantId and student_id = f.studentId and date >= <month>-01 and date <= lastDayOfMonth(month)`. `date` is read via `to_char`. Group colour/price and `max_students` are never included.

- [ ] **Step 1: Write the failing tests:**
  - **RF5 (all bullets).** `CLOCK` overridden through `createTestApp({overrides:[{token: CLOCK, value: () => fixedMs}]})`.
  - Parent scope days carry `notes`. Student scope days have no `notes` key (`'notes' in day === false`).
  - Counts: present 2, late 1, absent 1 → `{present:2, late:1, absent:1}`.
  - The student view never contains `phone`, `parentPhone`, `discountType`, `customMonthlyFee`, `familyId`, `cardCode` or `notes` (`deepKeys`).
  - A group with status `deleted` → `group: null`. A private student → `privateSchedule` set.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(family): student summary, attendance and homework by tenant month`.

### Task 4: Money (parent) and subscription state (student)

**Files:**
- Create:
  - `apps/api/src/family/views/money.parent.ts`, `apps/api/src/family/views/money.student.ts`
  - `apps/api/src/family/views/money.spec.ts`
  - `apps/api/test/family/family-money.e2e-spec.ts`
- Modify: `family.controller.ts`, `family-read.service.ts`

**Interfaces:**
```ts
// GET /family/money  (parent scope; student → 403 forbidden_scope)
export interface FamilyInvoiceView {
  id: string; month: string;
  status: 'pending' | 'partial' | 'paid' | 'cancelled' | 'overdue';  // displayStatus at tenant today
  mode: 'monthly' | 'per_session'; sessionCount: number | null;
  gross: string; discount: string; adjustmentsTotal: string; net: string;
  paid: string;        // min(collected, net); the excess is credit, shown in creditBalance
  remaining: string;   // cancelled → '0.00'
  dueOn: string; payBy: string;  // payBy = dueOn + graceDays (last day before overdue)
  cancelReason: 'manual' | 'holiday' | 'no_sessions' | null;
}
export interface FamilyPaymentView {
  id: string;                          // the counted event id (restore: the restore event's id)
  kind: 'payment' | 'credit_applied' | 'refund';
  month: string | null;                // null for refunds
  amount: string;
  method: 'cash' | 'instapay' | 'wallet' | 'other' | null; // restore → the restored event's method; credit_applied → null
  paidOn: string;                      // tenant-local date of effective_ts (restore → the restored event's)
}
export interface FamilyMoneyView {
  today: string;
  creditBalance: string;               // student_credits.balance, '0.00' when no row (may be negative: shown as is)
  outstandingTotal: string;            // Σ remaining of non-cancelled invoices with displayStatus overdue|pending|partial and month <= currentMonth
  invoices: FamilyInvoiceView[];       // all months, newest first
  payments: FamilyPaymentView[];       // counted only, newest first by effective_ts, then id
}
// student scope — the only money-derived thing a student ever sees (Badawy subscriptionOf, ported)
export type SubscriptionState = 'overdue' | 'due' | 'paid' | 'none';
export interface FamilySubscriptionView { state: SubscriptionState; month: string | null }
export function subscriptionOf(invoices: { month: string; status: FamilyInvoiceView['status'] }[], currentMonth: string): FamilySubscriptionView;
```
- **Counted** = `kind in ('payment','credit')` and `effective_ts >= coalesce(invoice.last_reopen_ts, '-infinity')`. This is the documented client rule; `last_reopen_ts` is the R15-derived cache. Refund events (`kind 'refund'`, no invoice) are always listed. Reopen and voided events are never listed.
- Restore events (`method 'restore'`) are listed with the restored event's `method` and `paidOn`. The voided original is not listed. Each cash receipt therefore appears exactly once.
- `subscriptionOf`:
  - the earliest `overdue` month → `overdue`;
  - else the current month is `pending`/`partial` → `due`;
  - else any live invoice → `paid` (month = current, or the latest paid);
  - no live invoice → `none`.
  - Future-month unpaid invoices (prepay window) never make the state `due`.

- [ ] **Step 1: Write the failing tests:**
  - **Unit:** `subscriptionOf` truth table (none, paid, due, overdue beats due, future unpaid ignored, cancelled ignored). The `money.student.ts` view type and output contain no `AMOUNT_KEYS`.
  - **E2E (via 2b commands):**
    - Invoice A `250.00` paid by two payments `100.00` and `150.00` (cash, instapay).
    - Invoice B `250.00` with `100.00` paid → partial.
    - A reopen on A voiding the `100.00` (`seenEventIds` include it), then `money_conflict.resolve` restore.
    - `credit.refund 20.00` after an overpayment of `70.00`.
    - Expected: `payments` lists A's `150.00` instapay, the restore shown as `100.00` cash on the original date, B's `100.00` and the refund. No reopen and no voided entry; amounts sum to cash actually held.
    - `creditBalance "50.00"`. `invoices[A].paid "250.00"`, `remaining "0.00"`. `invoices[B].status` matches `displayStatus`. No `pricing`, `origin`, `overpaid`, `lastReopenTs`, `seenEventIds`, `actorId` or `note` key anywhere.
  - **RF4 (all bullets).** `CLOCK` at the two instants, plus the `graceDays` patch.
  - Student token → `GET /family/money` → `403 {error:{code:'forbidden_scope'}}`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. All sums go through `parseMoney`/`formatMoney` or SQL `numeric`; never `Number()`. **Step 4:** Run → PASS. Commit `feat(family): parent money view and student subscription state`.

### Task 5: Exams interface (filled by 2c)

**Files:**
- Create: `apps/api/src/family/exams.source.ts`, `apps/api/test/family/family-exams.e2e-spec.ts`
- Modify: `family.controller.ts`, `family.module.ts`

**Interfaces:**
```ts
export const FAMILY_EXAMS_SOURCE = Symbol('FAMILY_EXAMS_SOURCE');
export interface FamilyExamResultSummary {
  examId: string; title: string; subject: string | null; examDate: string | null;
  status: 'graded' | 'essay_pending' | 'absent';
  score: string | null; totalMarks: string | null; percent: number | null; // marks, not money — allowed in student scope
  submittedAt: string | null;
}
export interface FamilyExamDetail extends FamilyExamResultSummary {
  answers: { questionId: string; kind: 'mcq' | 'numeric' | 'essay'; correct: boolean | null; marks: string | null; maxMarks: string | null }[];
  gradedPaperUrls: string[];   // short-lived signed URLs (2c storage); [] until then
}
export interface FamilyExamsSource {
  list(trx: Transaction<DB>, f: FamilyContext, opts: { limit: number; before?: string }): Promise<FamilyExamResultSummary[]>;
  detail(trx: Transaction<DB>, f: FamilyContext, examId: string): Promise<FamilyExamDetail | null>; // null → 404 not_found
  latest(trx: Transaction<DB>, f: FamilyContext): Promise<FamilyExamResultSummary | null>;          // for home
}
export class EmptyExamsSource implements FamilyExamsSource {} // [] / null / null
// GET /family/exams?limit=20&before=<ISO submittedAt>   → { items: FamilyExamResultSummary[], trend: { examId: string; percent: number }[] }  (trend = last 10 graded, oldest first)
// GET /family/exams/:examId                               → FamilyExamDetail | 404
```
- 2c contract, documented in FAMILY_API.md:
  - The 2c source must filter by `f.studentId`.
  - It must only return `essay_pending` rows as `essay_pending`, never as a score.
  - It must not return exam questions/answer keys beyond `correct`.
  - It rebinds `FAMILY_EXAMS_SOURCE` in its own module. No family code changes.

- [ ] **Step 1: Write the failing tests:**
  - `GET /family/exams` → `{items:[], trend:[]}` for both scopes.
  - `GET /family/exams/<random uuid>` → 404, and `/family/exams/not-a-uuid` → 404 (`ParseUuidOr404Pipe`).
  - A test-only source registered via `overrides` returning one row for the token's student: proves the controller passes `FamilyContext` through and student scope sees `score`.
  - `limit=0`, `limit=51` → 400.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(family): exams read interface (empty source until 2c)`.

### Task 6: Home `GET /family/home` (one round trip)

**Files:**
- Create: `apps/api/src/family/views/home.view.ts`, `apps/api/test/family/family-home.e2e-spec.ts`
- Modify: `family.controller.ts`, `family-read.service.ts`

**Interfaces:**
```ts
export interface FamilyHomeBase {
  scope: AccessScope;
  today: string; month: string;                        // tenant today / current month
  teacher: FamilyTeacherView;
  student: FamilyStudentView;
  attendance: { counts: Partial<Record<AttendanceStatus, number>>; lastDays: { date: string; status: AttendanceStatus }[] }; // current month, last 5
  homework:   { counts: Partial<Record<HomeworkStatus, number>>;   lastDays: { date: string; status: HomeworkStatus }[] };
  latestExam: FamilyExamResultSummary | null;          // from FAMILY_EXAMS_SOURCE
}
export interface FamilyHomeParent extends FamilyHomeBase {
  scope: 'parent';
  money: { currentInvoice: FamilyInvoiceView | null; outstandingTotal: string; creditBalance: string; lastPayment: FamilyPaymentView | null };
}
export interface FamilyHomeStudent extends FamilyHomeBase {
  scope: 'student';
  subscription: FamilySubscriptionView;               // no `money` key at all
}
export type FamilyHomeView = FamilyHomeParent | FamilyHomeStudent;
```
- Built from the same service functions as Tasks 2–5, in **one** `withTenant` transaction (`repeatable read`, so the pieces agree). The student variant is built by `homeStudent()`, which never calls the money loader. That is structural, not a filter.

- [ ] **Step 1: Write the failing tests:**
  - Parent home equals the composition of `/family/teacher`, `/family/student` and the money/attendance slices for the same `CLOCK`. Field-by-field equality, so the pieces never drift from the detail routes.
  - The student home has `subscription` and no `money` key.
  - A query count ≤ 10 per home request (wrap the Kysely instance with a counting plugin in the test).
  - ETag 304 on repeat. A new attendance mark → 200 with a new ETag.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(family): combined home read`.

### Task 7: Scope and isolation matrix

**Files:**
- Create: `apps/api/test/family/family-isolation.e2e-spec.ts`

**Interfaces:**
- Fixture:
  - Tenant T: siblings A and B (same `family_id`, same group). A has a paid invoice, a partial one, credit `"50.00"`, a refund, attendance and homework with notes.
  - Tenant U: student C with the same name, the same group name and money.
  - Tokens: A-parent, A-student, B-parent, C-parent.
- `const FAMILY_GET_ROUTES = ['/family/me','/family/home','/family/teacher','/family/student','/family/attendance','/family/homework','/family/money','/family/exams']`. A test asserts this list equals the GET routes reflected from `FamilyController` (Nest `PATH_METADATA` on each handler), so a new route is never untested.

- [ ] **Step 1: Write the failing tests:**
  - **RF1:** For every route as A-student, the response is 200 (or 403 for `/family/money`). `deepKeys ∩ AMOUNT_KEYS = ∅` and no `deepStrings` value matches `^-?\d{1,10}\.\d{2}$`. As A-parent, `/family/home` and `/family/money` contain `"50.00"` (non-vacuous).
  - **RF3:**
    - every id in any A-parent response (`deepStrings` that are uuids) ∈ {A's id, A's group, T's tenant id, A's invoice/event/attendance/homework ids}, and never B's or C's;
    - `/family/exams/<B's invoice id>`, `/family/exams/<C's student id>` and `/family/exams/<random>` → byte-identical 404 bodies;
    - `?studentId=<B>` and `?tenantId=<U>` on every month route → 400 `validation_failed`, and on routes without a query → 400 (strict query schema on all routes).
  - A-parent and B-parent ETags for `/family/teacher` are **equal** (same teacher, same scope). This is expected: the ETag is a pure content hash and reveals nothing beyond the body.
  - The C-parent token with `If-None-Match` set to A-parent's home ETag → 200 (different body).
- [ ] **Step 2:** Run → FAIL on any gap left by Tasks 1–6 (expected: the strict query schema on non-month routes). **Step 3:** Fix in the owning task's files. **Step 4:** Run → PASS three times in a row. Commit `test(family): scope and isolation matrix`.

### Task 8: `docs/FAMILY_API.md` and drift guard

**Files:**
- Create: `docs/FAMILY_API.md`, `apps/api/test/family/family-api-doc.e2e-spec.ts`
- Modify: `docs/SYNC_PROTOCOL.md` (one paragraph under the intro: "Family app reads are not part of this protocol; see `docs/FAMILY_API.md`")

**Interfaces:**
- `FAMILY_API.md` sections:
  - Auth and 401 semantics (drop the key);
  - scopes and `AMOUNT_KEYS`;
  - caching (ETag format, `If-None-Match`, `Cache-Control`, "a 401 always wins over 304");
  - freshness (open/resume, pull-to-refresh, push from 2d; no WS);
  - rate limits (exact numbers);
  - months and `today`;
  - error codes (`unauthorized`, `forbidden_scope`, `not_found`, `validation_failed`, `rate_limited`);
  - the 2c exams source contract;
  - then one `## GET /family/<path>` heading per route with a `Scope: parent | student | both` line, a `Response (parent):` ```json block and, where the shape differs, a `Response (student):` ```json block.
- Drift test (`family-api-doc.e2e-spec.ts`):
  1. The `## GET /family/...` headings equal the reflected `FamilyController` GET routes plus `## POST /family/redeem`.
  2. For each route and scope, against the Task 7 fixture, the **key-path set** of the live response equals the key-path set of the documented JSON example. Paths are written like `invoices[].status`, and arrays are judged by the union of their elements. Optional keys are marked in the doc example with the value `"<optional>"` and allowed missing.
  3. No documented `Response (student)` block contains a key in `AMOUNT_KEYS`.

- [ ] **Step 1: Write the failing tests** (doc absent → FAIL).
- [ ] **Step 2:** Run `pnpm -C apps/api test:e2e -- family-api-doc` → FAIL.
- [ ] **Step 3:** Write the doc from real responses (copy, then mark optional keys).
- [ ] **Step 4:** Run the full `pnpm -C apps/api lint typecheck test test:e2e` → PASS (including the unchanged `protocol-doc.e2e-spec.ts`). Commit `docs(family): FAMILY_API.md + drift guard`.

---

## Phase 2e exit criteria
- CI green. The Review Focus tests pass three runs in a row.
- `FAMILY_API.md` drift test green. No migration added (or one at `0060_`, renumbered by the controller).
- `scripts/smoke.sh` (or the deploy smoke) gains: redeem a seeded code → `GET /family/home` 200 → the same with `If-None-Match` → 304.

## Decisions made in this plan
- **Plain REST with content-hash ETags, not a family change feed.** One student's data is a few dozen rows, so building the body is cheap. A body hash cannot go stale through an overdue flip at midnight, a grace-day change or a deleted row; a `max(updated_at)` fingerprint would miss all three. The 304 saves what matters on Egyptian mobile data, the bytes.
- **No family WebSocket in 2e.** Freshness comes from open/resume, pull-to-refresh and 2d push notifications. An idle socket per family device costs server memory for data that changes a few times a week. The spec's "per family account" channel assumed accounts, which no longer exist.
- **Auth runs before the ETag check, and the scope is in the hash.** A revoked or rotated token always gets 401, never 304. A student token can never get a 304 for a parent's cached body.
- **The guard also checks that the student is not deleted.** R11 already deactivates codes on delete. This is the second lock, and it costs no migration because it reuses the guard's existing `withTenant`.
- **Separate serializers per scope, and the student home never calls the money loader.** Leaks are prevented by construction, and the deep-walk tests check every route.
- **Student scope gets `subscription.state` (`overdue | due | paid | none`) and no amounts.** This ports Badawy's `subscriptionOf`: a student knows whether to remind the parent, nothing more. `/family/money` → `403 forbidden_scope`.
- **Parent payments list only counted cash events plus refunds.** A restore is shown with the original payment's method and date, and reopens and voided events are hidden. The parent sees the teacher's current truth with each receipt listed once. Conflicts stay between teacher and staff.
- **`paid` = min(collected, net), and overpayment shows as `creditBalance`.** This matches the 2b report identity, so a parent never sees "paid 320 of 250".
- **The server returns `today`, `status` (overdue derived) and `payBy`.** The client never computes overdue or tenant dates, so a device with a wrong clock or time zone shows the same thing as the teacher.
- **Teacher notes on attendance and homework are parent-scope only.** They are written to the parent, and a disciplinary note should not land on the student's phone.
- **Exams are an injectable `FAMILY_EXAMS_SOURCE` with an empty default.** The route shapes are frozen now and 2c rebinds the provider. Scores are marks, not money, so students see them.
- **Family reads stay allowed for suspended tenants**, through one `familyReadsAllowed()` hook. Spec §8 keeps data read-only, and parents should not be punished for the teacher's billing. Phase 6 can change it in one line.
- **Family routes skip the global per-IP throttle and use 120/min per device plus 30/min per IP for bad tokens.** Egyptian carriers' CGNAT puts many parents on one IP, and device tokens are 256-bit, so per-IP limits only matter for junk-token floods.
- **No route takes a student or tenant id, and unknown query keys are 400.** Id guessing has nothing to aim at, and a later "helpful" `?studentId=` can't slip in unnoticed.
- **Reads are not audited.** `last_seen_at` (hourly) already shows device activity to the teacher, and per-read audit rows would be write amplification from an unauthenticated-adjacent surface.
- **A new `docs/FAMILY_API.md` instead of growing SYNC_PROTOCOL.md.** It is a different client contract (REST plus ETag, not commands plus feed). Its drift test compares live response key paths, not only headings.
