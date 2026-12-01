# Mudarris Phase 2d — Notifications, Push, Jobs, Password Reset Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Families and staff hear about what matters, and only once.
- A transactional **notification outbox** is written in the same transaction as the change that causes it, so a rolled-back change never notifies.
- **Recipients:**
  - Family notifications are per student, with an audience (`parent`, `student`, `both`). Anything that shows money is `parent` only.
  - Staff alerts go to the teacher and the assistants who hold the permission.
- **Delivery:** an FCM HTTP v1 worker with idempotent claims, leases, backoff and dead-token pruning.
- **In-app lists:** an in-app list with seen marks for family devices (new routes in the existing Phase 2e family module, under its guard, rate limits, ETag rules and `FAMILY_API.md` drift test) and for staff.
- **Event sources:** payment recorded, attendance, homework, pending registration, exam results (Phase 2c: when a result becomes family-visible, or a visible grade changes), and a daily summary per tenant time zone with Arabic copy built from the teacher's honorific and gender.
- **Other:** optional quiet hours, per-device mute preferences, staff password reset by email, and a 90-day `sync_commands` retention job.

**Architecture:** Builds on Phases 2b, 2c and 2e (`apps/api`, branch `main` at `a7525f0`).
- **New module.** A new `src/notifications/` module owns:
  - the outbox tables;
  - `NotificationService.enqueue(trx, …)`, which writes the notification row and its per-device delivery rows (the fan-out) in the caller's transaction;
  - the copy templates (pure functions);
  - the delivery worker.
- **Event sources** call `enqueue` from inside the triggering transaction:
  - Command events use after-apply hooks on `CommandRegistry` (the 2b extension point). They run inside the command's savepoint, so the notification commits or rolls back with the command, and hooks never run on replay.
  - Pending registrations call `enqueue` directly inside the registration's `SyncWriter.run`.
  - Exam results: `ExamResults` (`src/exams/exam-results.service.ts`) gains a listener registry, `onVisibleChange(listener)`, in the style of `CommandRegistry.afterApply`. `ExamResults.recompute`, and a new `ExamResults.refreshVisibility` that wraps `refreshFamilyVisibility`, call the listeners inside the command's transaction whenever a result's `family_visible` goes from false to true, or a visible result's grade changes. `ExamResultNotifier` registers itself in `onModuleInit`. Audits are never parsed after the fact.
  - The daily summary job writes its own transaction per tenant.
- **Module graph (no cycles):** `NotificationsModule` imports `SyncModule` and `ExamsModule`. `ExamsModule` does **not** import `NotificationsModule`, and the listener registration avoids that dependency. `FamilyModule` and `RegistrationsModule` import `NotificationsModule`.
- **Postgres is the queue.** The worker claims due deliveries across tenants through one `SECURITY DEFINER` function using `FOR UPDATE SKIP LOCKED` plus a lease and a claim token. It sends through a `PushSender` interface and acks with the claim token as a fence.
- **Background jobs** are in-process interval runners, as in 2b. The 2b scheduler is generalised into one `IntervalRunner` and reused by the push worker, the daily summary job and the retention job.
- **Email** goes through an `EmailSender` interface; push goes through `PushSender`. Tests bind fakes, so they never touch the network.

**Tech Stack:** Phase 2b stack. Nothing new is added:
- FCM OAuth uses the existing `jsonwebtoken` (RS256) and Node 22 `fetch`.
- Email uses `fetch` to the provider's HTTP API.
- No BullMQ (see Decisions).

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md`:
- §3.1: family access model, and staff password reset by email.
- §3.3: one SaaS Firebase project.
- §4.1: jobs.
- §6: notification fan-out, daily summary, push retries and dead-token pruning.
- §7: honorific and gender in generated copy.

Roadmap Phase 2 row and "2d" bullet in `docs/superpowers/plans/2026-11-30-mudarris-phase2a-core-sync.md` ("Later sub-plans"). Rulings: `docs/decisions/phase1-rulings.md`, `phase2a-rulings.md`, `phase2b-rulings.md`, `phase2c-rulings.md` (R1, R5, R6, R11 and the "Phase 2d" deferred item), `phase2e-rulings.md`. Family contract: `docs/FAMILY_API.md`.

Port reference (read-only, `~/Projects/DM`):
- `supabase/functions/_shared/fcm.ts`: HTTP v1 send and the UNREGISTERED check.
- `supabase/functions/dispatch-parent-web-push/index.ts`: the claim, release and retry protocol.
- `supabase/functions/daily-parent-summary/index.ts`: summary lines, Arabic month names, the "already sent" check.
- `supabase/migrations/20260323130000_parent_notify_attendance_homework_exam.sql` and `20261127000100_homework_notification_labels.sql`: Arabic labels.

## Changes since drafting (2026-12-02)

The plan was drafted against Phase 2b (`cb5643d`). It is rebased here on `main` at `a7525f0`, after Phases 2c (exams) and 2e (family reads) merged. Scope and task intent are unchanged.
- **Migrations renumbered** `0040/0041/0042` → `0028_notifications.sql`, `0029_password_reset.sql`, `0030_retention.sql` (last applied: `0027_exam_lan_secrets.sql`). The "controller renumbers" note and the "no 2c tables" rule are removed.
- **Exam results are wired to the real 2c code** instead of a stub:
  - `ExamResults.onVisibleChange` listeners are called from `recompute` and from the new `ExamResults.refreshVisibility`. `exam.set_status` switches to `refreshVisibility`.
  - They fire on `family_visible` false → true and on a grade change while visible (R6, R11).
  - The dedupe key is no longer `<version>`, because `exam_results` has no version column. It is now a per-result announcement counter (see Global Constraints).
  - `copy.examResult` gains `change`.
  - `ExamResultsSource` is bound to a new `ExamFamilyReads.visibleOnDay`. This keeps 2c R1 (`ExamFamilyReads` is the single family gate).
- **Family routes fit Phase 2e:**
  - The GETs go in `FamilyController`, so they get `FamilyEtagInterceptor`, `FamilyReadThrottleGuard` and `@FamilyAuthenticated`.
  - The writes go in a new `FamilyNotificationsController` in `src/family/`, which has no ETag interceptor and adds a write limit.
  - `FAMILY_API.md` and its drift test are updated in Task 7, not left to Task 11.
- **Catalog tests:** the new tenant tables go into `NOT_SYNCED` as well as `APP_GRANTS`. Owner policies that already exist (`memberships`/`family_devices` SELECT, from 0003/0004) are no longer recreated. The retention definer functions get the owner DELETE policies they need.
- **Stale references fixed:**
  - `PUSH_SENDER` is defined in Task 5, not Task 4. Tasks 5 and 9 bind the fakes in `test/support/app.ts`.
  - `membershipForUser` lives in `src/auth/tokens.ts`.
  - The `teacher_profiles` feed view is in `src/settings/profile.service.ts`. The quiet-hours pair is validated on the merged row, as honorific/gender are.
  - The cashier preset already has `view_students`, so tests use a custom permission set.
  - `logout` gains an optional `pushToken`.
  - `retention.pruned` is added to `AUDIT_ACTIONS` in Task 10.
  - Hooked commands need `Side effect:` lines in `SYNC_PROTOCOL.md` (protocol drift test) in Task 6.
  - Dead-token handling in the worker relies on claim-time token resolution plus a per-run dead-token set.
  - `staff_devices` uses a composite `(tenant_id, user_id)` FK to `memberships`.

## Global Constraints

Inherited unchanged from Phase 1, 2a, 2b, 2c and 2e:
- RLS on every tenant table through `enable_tenant_rls`. Composite tenant FKs (R13). `APP_GRANTS` allow-list, and every tenant table outside the change feed listed in `NOT_SYNCED` (both in `test/db/migrate.e2e-spec.ts`). Owner-only `SECURITY DEFINER` functions are created by the migrating role, as in `0004_family_lookup.sql`.
- Errors use `{error:{code,message}}`. Cross-tenant ids → `not_found`. Audit in the same transaction as the change. Every new route is `@Public` / `@AuthenticatedOnly` / `@RequirePermission` / `@FamilyAuthenticated` (2a R2, fail closed).
- 2a R6: every transaction that writes a synced table goes through `SyncWriter.run`. Notification tables are **not** synced, so the summary job may use plain `withTenant`.
- 2a R9: relative seqs in tests. All time-dependent code takes `now` from the `CLOCK` token, or as a `runOnce(now)` argument.
- Never edit an applied migration.
- **Migration numbers:** this plan uses `0028_notifications.sql`, `0029_password_reset.sql` and `0030_retention.sql`. The last applied migration is `0027_exam_lan_secrets.sql`.
- **Family routes (Phase 2e):**
  - Every family route is `@FamilyAuthenticated()` and `@SkipThrottle()`, and runs `FamilyReadThrottleGuard` (120/min per device, `family:dev:<deviceId>`, across all family routes) after the auth guard.
  - GETs live in `FamilyController`, so they get `FamilyEtagInterceptor`: the ETag hashes scope + body, and a 401 always wins over a 304.
  - Writes never go through the ETag interceptor.
  - Every family route is documented in `docs/FAMILY_API.md` in the same change. Its drift test (`test/family/family-api-doc.e2e-spec.ts`) must stay green.
  - A student scope never receives an `AMOUNT_KEYS` key, nor a money notification.
  - Any unknown query key is `400 validation_failed`.
- **Exam results (Phase 2c):**
  - Family visibility is decided only by `isFamilyVisible`/`refreshFamilyVisibility` (`src/exams/family-visibility.ts`). Results are shown only once the exam is `finished` (R11).
  - Family reads of results go only through `ExamFamilyReads` (R1).
  - 2d never re-derives visibility and never parses `exam_result.grade_changed` audits.
- `CLOCK` is provided per module (`{ provide: CLOCK, useValue: () => Date.now() }`, as in `FamilyModule`/`ExamsModule`). `NotificationsModule` provides its own, and tests override it with `createTestApp({overrides})`.

Notification-specific (exact values):
- **Kinds** (`NotificationKind`):

  | Kind | Recipient | Audience | Mutable by family | Source |
  |---|---|---|---|---|
  | `attendance_present` (present + late) | family | `both` | yes | hook `attendance.mark` |
  | `attendance_absent` | family | `both` | yes | hook `attendance.mark` |
  | `homework` | family | `both` | yes | hook `homework.mark` |
  | `payment_recorded` | family | **`parent`** | yes | hook `payment.record` |
  | `exam_result` | family | `both` | yes | `ExamResultNotifier` (an `ExamResults.onVisibleChange` listener) |
  | `daily_summary` | family | one row `parent` + one row `student` | yes | summary job |
  | `pending_registration` | staff | permission `view_students` | n/a | registration submit |

- **Money never reaches a student scope.**
  - Every notification row carries `contains_money boolean`, set by the template.
  - A DB `CHECK (NOT contains_money OR audience = 'parent')` and a `CHECK (kind <> 'payment_recorded' OR audience = 'parent')` enforce it in the database.
  - Family reads filter: parent scope sees `audience IN ('parent','both')`, student scope sees `audience IN ('student','both')`. Fan-out uses the same filter.
- **Dedupe:**
  - `UNIQUE (tenant_id, dedupe_key)`, written with `ON CONFLICT DO NOTHING`. A duplicate writes no notification and no delivery.
  - Keys:
    - `attendance|<attendanceRowId>|<status>`
    - `homework|<homeworkRowId>|<status>`
    - `payment|<paymentEventId>`
    - `exam_result|<resultId>|<n>`. Here `n` = 1 + the `n` of the result's latest `exam_result` notification, or 1 when there is none. A notification is written only when the family-visible `effectiveScore`/`totalMarks` differs from that latest notification's `data.score`/`data.total`, so a result that is re-shown with the same grade stays silent. `exam_results` has no version column. The `exam_results` row lock, taken by `recompute`'s `FOR UPDATE` or by `refreshFamilyVisibility`'s UPDATE, serialises writers.
    - `daily_summary|<parent|student>|<studentId>|<YYYY-MM-DD>`
    - `pending_registration|<registrationId>`
- **What is not notified:**
  - Attendance or homework dated more than 2 days before tenant-local today (a backfill).
  - Anything for a soft-deleted student.
  - `attendance.clear` and `homework.clear`.
  - A `payment.record` whose event is not counted (older than the latest reopen: staff resolve it first).
  - An exam result that is not family-visible (hidden, draft, essay pending, or an exam not `finished`), a result being hidden, and a rank-only change.
- **Delivery:**
  - One `notification_deliveries` row per (notification, device) for devices that have a push token at fan-out time and have not muted the kind. No token → in-app only.
  - Lease `120 s`. Batch `50`. Per-request timeout `10 s`. Send concurrency `10`.
  - Backoff after a retryable failure: `min(30 s × 2^(attempts−1), 1 h)`, or `Retry-After` when it is larger.
  - Max attempts `8`, then `failed`.
  - A delivery whose notification is older than `24 h` becomes `expired` and is not sent.
  - Statuses: `pending | sent | dead | failed | expired | skipped`.
- **At-least-once with collapse:** a crash between the FCM send and the ack can resend. Every message carries `android.notification.tag = notificationId`, `android.collapse_key = notificationId` and `data.notificationId`, so a resend replaces the same banner, and the app dedupes by id.
- **Push payload:**
  - `notification {title, body}`.
  - `data {notificationId, kind, tenantId, studentId?, audience?}`. All values are strings and there are never amounts in `data`.
  - `android {priority:'HIGH', ttl:'86400s', notification.channel_id}`. The channel ids are:
    - `money` for `payment_recorded`;
    - `school` for attendance, homework, exam and summary;
    - `staff` for staff alerts.
- **Quiet hours** (optional, per tenant):
  - `quiet_hours_start` and `quiet_hours_end` are local hours 0–23, both null or both set. The window may wrap past midnight.
  - A delivery created inside the window gets `next_attempt_at` = the next local `quiet_hours_end:00`, computed in SQL with the IANA zone. The in-app row appears immediately.
- **Daily summary:**
  - `daily_summary_enabled` (default `true`) and `daily_summary_hour` (default `21`, tenant-local).
  - It is sent for tenant-local *today* once the local hour is ≥ `daily_summary_hour`, and only until local midnight. A missed day is not sent late.
  - It goes only to students with attendance, homework or exam results that day.
  - The parent row adds the open dues lines. The student row never has amounts.
- **Arabic copy** lives in code (`src/notifications/copy.ts`) and is pure.
  - Honorific: `mister→مستر`, `ustaz→أستاذ`, `miss→ميس`, `ustaza→أستاذة`. Teacher reference = `<honorific> <profile.display_name>`.
  - Verbs agree with the teacher's `gender`.
  - Western digits. Money is formatted with `formatMoney` plus ` ج.م`.
  - Month names: `يناير … ديسمبر` (Badawy list). Weekdays: `الأحد … السبت`.
- **Retention:**
  - `sync_commands` with `received_at` older than **90 days**.
  - `notifications` older than 180 days (deliveries cascade).
  - `password_reset_tokens` expired more than 1 day ago.
  - The prune functions enforce the floors themselves, whatever argument is passed.
- **Password reset:**
  - The token is 32 random bytes as base64url and is stored only as its sha256. TTL **30 min**, single use.
  - A new request voids the user's earlier unused tokens.
  - The request response is always `202 {"status":"sent"}`, identical for unknown, disabled and real emails. The email is sent after the response, off the request path.
  - Confirm revokes every refresh token of the user and deletes their staff push devices.
  - Limits:
    - request: 5 per 15 min per IP, and 3 per hour per email hash (`emailKey` from `login-throttle.guard.ts`);
    - confirm: 10 per 15 min per IP.
  - The link is `${APP_WEB_URL}/reset-password#token=<token>`. The fragment keeps the token out of server and proxy logs.
- **New permissions:** none. Staff alerts are filtered by the kind's permission (owner sees all). Device and preference routes need only a valid staff or family token.
- **Audit actions** (add to `AUDIT_ACTIONS`):
  - `auth.password_reset_requested`: only when the user exists, with the tenant from `membershipForUser`.
  - `auth.password_reset`.
  - `retention.pruned`: tenant null, `actorType:'system'`, data = counts.
- **New env** (in `apps/api/.env.example`, `deploy/.env.example`, `deploy/docker-compose.yml` and the `docs/RUNBOOK.md` table):

  | Var | Default | Rule |
  |---|---|---|
  | `PUSH_WORKER_ENABLED` | `true` | boolean |
  | `PUSH_WORKER_INTERVAL_MS` | `2000` | int ≥ 500 |
  | `PUSH_PROVIDER` | `log` | `fcm` \| `log` |
  | `FCM_SERVICE_ACCOUNT_B64` | — | required iff `PUSH_PROVIDER=fcm`; base64 of the service-account JSON (must parse, with `project_id`, `client_email`, `private_key`) |
  | `SUMMARY_JOB_ENABLED` | `true` | boolean |
  | `SUMMARY_JOB_INTERVAL_MS` | `300000` | int ≥ 60000 |
  | `RETENTION_JOB_ENABLED` | `true` | boolean |
  | `RETENTION_JOB_INTERVAL_MS` | `21600000` | int ≥ 60000 |
  | `EMAIL_PROVIDER` | `log` | `resend` \| `log` |
  | `RESEND_API_KEY` | — | required iff `EMAIL_PROVIDER=resend` |
  | `EMAIL_FROM` | `مدرّس <no-reply@mudarris.online>` | non-empty |
  | `APP_WEB_URL` | `https://mudarris.online` | https URL, no trailing slash |

  - `createTestApp` forces `PUSH_WORKER_ENABLED`, `SUMMARY_JOB_ENABLED` and `RETENTION_JOB_ENABLED` to `false` (as it already does for `INVOICE_JOB_ENABLED`), and binds `FakePushSender` / `FakeEmailSender` (`test/support/fakes.ts`).
  - `log` providers never print a reset token when `NODE_ENV=production`. At boot, a `log` provider in production logs a warning and does not refuse to start.

## Review Focus

1. **A notification for a change that rolled back.**
   - `payment.record` with a test-only after-apply hook, registered after the notification hook, that throws `CommandRejection('x')` → the result is `rejected x`. There are 0 `notifications` and 0 `notification_deliveries`. The worker's next `runOnce` sends nothing.
   - The same hook throwing `Error` → `retry` → nothing written.
   - Replaying the applied batch (same command ids) → still exactly one notification and one delivery per device.
   - A public registration that fails its CHECK (`400 validation_failed`) → no staff alert.
   - Test in Task 6.
2. **Duplicate pushes after a worker crash or retry.**
   - Two `PushWorker.runOnce` calls with `Promise.all` over 120 due deliveries (the fake sender sleeps 20 ms) → every delivery is sent exactly once (fake send count per delivery = 1). Each row is `sent` with one claim id.
   - A "crash": the fake records the send, then throws a non-provider error before the ack.
     - After the lease, it is resent exactly once, with the same `tag`/`collapseKey` = notificationId.
     - The stale first worker's late ack (old claim id) updates 0 rows.
   - A `503` gets `next_attempt_at = now + 30 s`. A second `503` with `Retry-After: 300` gets `now + 300 s`. After 8 attempts the delivery is `failed`.
   - `UNREGISTERED` → the delivery is `dead`. The token is cleared on **every** family and staff device row that holds it, in all tenants, and no other pending delivery to that token is attempted.
   - Test in Task 5.
3. **Payment amounts leaking to a student-scope device.**
   - A student with one parent-scope and one student-scope device, both with push tokens. `payment.record "250.00"` → exactly one delivery, to the parent device.
     - `GET /family/notifications` with the student token returns no `payment_recorded` item.
     - The parent token returns it, with `250.00` in the body.
   - The daily summary student row has `contains_money=false`, and its body has no `ج.م`.
   - Raw inserts of `payment_recorded` with audience `both`, or of `contains_money=true` with audience `student`, fail with `23514`.
   - A revoked device and a device whose code was rotated get no delivery, and a pending delivery to them becomes `skipped` at claim.
   - Test in Task 6 (sources and fan-out) and Task 7 (read endpoint).
4. **Daily summary sent twice, or at the wrong local time across DST.**
   - Cairo, `daily_summary_hour 21`:
     - Winter (UTC+2): `2026-11-30T18:59:00Z` → none. `2026-11-30T19:00:00Z` → sent.
     - Summer (UTC+3): `2026-07-15T17:59:00Z` → none. `2026-07-15T18:00:00Z` → sent.
   - A tenant on `Asia/Dubai` at `2026-11-30T17:00:00Z` (21:00 local) → sent, while Cairo at the same instant → not.
   - Two concurrent `runOnce` → one parent row and one student row per student per date. A rerun at 21:30 local → 0 new rows and 0 new deliveries.
   - `2026-11-30T22:00:00Z` (00:00 local on Dec 1) with nothing sent on Nov 30 → no Nov 30 summary, and no Dec 1 summary yet.
   - Quiet hours 22→7 and summary hour 23 → the in-app row exists at 23:00 local, and the delivery has `next_attempt_at` = 07:00 local the next day (DST-correct).
   - Test in Task 8.
5. **Password-reset token replay or account enumeration.**
   - Request for an existing, an unknown and a disabled-membership email → same status `202`, same body, and the same header set (excluding `date`/`etag`). Exactly one email, to the existing user only.
   - `password_reset_tokens` holds only `sha256(token)`. Confirm succeeds once; a second confirm → `400 invalid_token`. Two concurrent confirms → exactly one `204`.
   - At 30 min + 1 s (injected clock) → `invalid_token`. A second request voids the first token.
   - After confirm: every refresh token of the user is revoked, their `staff_devices` are deleted, and login works with the new password.
   - The 6th request per IP in 15 min → `429`. The 4th per email in an hour → `429`, with the same body as the other 429s.
   - Test in Task 9.

---

### Task 1: Interval runner, env, test fakes

**Files:**
- Create: `apps/api/src/common/interval-runner.ts`, `apps/api/src/common/interval-runner.spec.ts`, `apps/api/test/support/fakes.ts`
- Modify: `apps/api/src/money/invoice-scheduler.ts` (use `IntervalRunner`; behaviour unchanged), `apps/api/src/config/env.ts` (+ `env.spec.ts`), `apps/api/.env.example`, `deploy/.env.example`, `deploy/docker-compose.yml`, `apps/api/test/support/app.ts`

**Interfaces:**
```ts
export interface IntervalRunnerOptions { name: string; enabled: boolean; intervalMs: number; bootDelayMs: number; run: () => Promise<void>; logger: Logger }
/** setTimeout(min(bootDelayMs, intervalMs)) + setInterval, unref'd (as InvoiceScheduler today); skips a tick while a run is in flight; stop() + drain() on shutdown. */
export class IntervalRunner {
  constructor(opts: IntervalRunnerOptions);
  start(): void;
  /** Stops timers and awaits the in-flight run (call from OnModuleDestroy, before the pool closes). */
  stopAndDrain(): Promise<void>;
}
```
- Env schema: every variable in the Global Constraints table, with `.refine` for `FCM_SERVICE_ACCOUNT_B64` iff `fcm` and `RESEND_API_KEY` iff `resend`. `FCM_SERVICE_ACCOUNT_B64` is decoded and parsed at load: bad JSON or missing keys → `Invalid environment`.
- `test/support/fakes.ts`:
  - `FakePushSender`: records the messages it receives. It returns a scripted result per token (`setResult(token, r)`), with an optional `delayMs` and an optional `throwAfterRecord`.
  - `FakeEmailSender`: records `{to, subject, text}`.
  - `createTestApp` binds both by default through the `PUSH_SENDER` / `EMAIL_SENDER` tokens. Task 5 and Task 9 define those tokens and each adds its binding to `test/support/app.ts`. Until then the fakes file only exports the classes.

- [ ] **Step 1: Write the failing tests:**
  - `interval-runner.spec.ts` with jest fake timers:
    - The first run happens at `bootDelayMs`, then every interval.
    - A run that takes 3 intervals is never overlapped (a spy shows max concurrency 1).
    - `stopAndDrain()` awaits the in-flight run, and no run starts afterwards.
    - `enabled:false` → never runs.
  - `env.spec.ts`:
    - `PUSH_PROVIDER=fcm` without the account → throws. With valid base64 JSON → ok. With base64 of `{}` → throws.
    - `EMAIL_PROVIDER=resend` without a key → throws.
    - `APP_WEB_URL=http://x` → throws.
    - Defaults match the table.
  - The existing `InvoiceScheduler` tests (`describe('InvoiceScheduler')` in `test/money/invoice-job.e2e-spec.ts`) stay green unchanged.
- [ ] **Step 2:** Run `pnpm -C apps/api test -- interval-runner env` → FAIL.
- [ ] **Step 3:** Implement. Refactor `InvoiceScheduler` onto `IntervalRunner` (same boot delay of 30 s, same logs).
- [ ] **Step 4:** Run `pnpm -C apps/api test && pnpm -C apps/api test:e2e -- invoice-job` → PASS. Commit `refactor(jobs): shared IntervalRunner; env for push, summary, retention, email`.

### Task 2: Notification schema, claim and prune functions

**Files:**
- Create: `apps/api/migrations/0028_notifications.sql`
- Modify: `apps/api/src/db/schema.ts`, `apps/api/test/db/migrate.e2e-spec.ts` (`APP_GRANTS`, `NOT_SYNCED`, CHECK tests, definer-function tests)
- Test: `apps/api/test/notifications/schema.e2e-spec.ts`

**Interfaces (DDL):**
```sql
CREATE TABLE notifications (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  recipient text NOT NULL CHECK (recipient IN ('family','staff')),
  student_id uuid,                                   -- family only
  audience text CHECK (audience IN ('parent','student','both')),   -- family only
  permission text,                                   -- staff only: needed to see it (owner always sees)
  kind text NOT NULL,
  title text NOT NULL CHECK (char_length(title) BETWEEN 1 AND 200),
  body text NOT NULL CHECK (char_length(body) BETWEEN 1 AND 2000),
  data jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(data) = 'object'),
  contains_money boolean NOT NULL DEFAULT false,
  dedupe_key text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, id),
  UNIQUE (tenant_id, dedupe_key),
  FOREIGN KEY (tenant_id, student_id) REFERENCES students (tenant_id, id),
  CHECK ((recipient = 'family') = (student_id IS NOT NULL AND audience IS NOT NULL)),
  CHECK (recipient = 'staff' OR permission IS NULL),
  CHECK (NOT contains_money OR audience = 'parent'),
  CHECK (kind <> 'payment_recorded' OR audience = 'parent')
);
CREATE INDEX notifications_family_idx ON notifications (tenant_id, student_id, created_at DESC, id DESC) WHERE recipient = 'family';
CREATE INDEX notifications_staff_idx  ON notifications (tenant_id, created_at DESC, id DESC) WHERE recipient = 'staff';

CREATE TABLE staff_devices (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  user_id uuid NOT NULL,
  push_token text NOT NULL CHECK (char_length(push_token) BETWEEN 1 AND 4096),
  platform text NOT NULL DEFAULT 'android' CHECK (platform IN ('android')),
  device_name text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (tenant_id, push_token),
  FOREIGN KEY (tenant_id, user_id) REFERENCES memberships (tenant_id, user_id)   -- composite tenant FK (R13); memberships has UNIQUE (tenant_id, user_id)
);

CREATE TABLE notification_deliveries (
  id uuid PRIMARY KEY,
  tenant_id uuid NOT NULL REFERENCES tenants(id),
  notification_id uuid NOT NULL,
  target text NOT NULL CHECK (target IN ('family_device','staff_device')),
  device_id uuid NOT NULL,                           -- family_devices.id or staff_devices.id (polymorphic, no FK)
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','sent','dead','failed','expired','skipped')),
  attempts int NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  claim_id uuid,
  claimed_until timestamptz,
  sent_at timestamptz,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (tenant_id, notification_id) REFERENCES notifications (tenant_id, id) ON DELETE CASCADE,
  UNIQUE (notification_id, target, device_id)
);
CREATE INDEX notification_deliveries_due_idx ON notification_deliveries (next_attempt_at, id) WHERE status = 'pending';

ALTER TABLE family_devices
  ADD COLUMN push_token text CHECK (char_length(push_token) BETWEEN 1 AND 4096),
  ADD COLUMN push_token_updated_at timestamptz,
  ADD COLUMN muted_kinds text[] NOT NULL DEFAULT '{}',
  ADD COLUMN notifications_seen_at timestamptz;
CREATE INDEX family_devices_push_token_idx ON family_devices (push_token) WHERE push_token IS NOT NULL;
ALTER TABLE memberships ADD COLUMN alerts_seen_at timestamptz;
ALTER TABLE teacher_profiles
  ADD COLUMN daily_summary_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN daily_summary_hour smallint NOT NULL DEFAULT 21 CHECK (daily_summary_hour BETWEEN 0 AND 23),
  ADD COLUMN quiet_hours_start smallint CHECK (quiet_hours_start BETWEEN 0 AND 23),
  ADD COLUMN quiet_hours_end smallint CHECK (quiet_hours_end BETWEEN 0 AND 23),
  ADD CONSTRAINT quiet_hours_pair CHECK ((quiet_hours_start IS NULL) = (quiet_hours_end IS NULL) AND (quiet_hours_start IS NULL OR quiet_hours_start <> quiet_hours_end));
```
- RLS:
  - `enable_tenant_rls` on `notifications`, `notification_deliveries` and `staff_devices`.
  - None of these are change-feed tables: add `notifications`, `notification_deliveries` and `staff_devices` to `NOT_SYNCED` (the catalog test requires every other tenant table to carry the feed trigger). `family_devices` and `memberships` are already in `NOT_SYNCED`. `teacher_profiles` is already a feed table, so its new columns flow through the feed once `profileView` maps them (Task 4).
- Grants (to `mudarris_app`):
  - `notifications`: `SELECT, INSERT`. Append-only; deletion happens only through the retention definer function.
  - `notification_deliveries`: `SELECT, INSERT, UPDATE`.
  - `staff_devices`: `SELECT, INSERT, UPDATE, DELETE`.
- Owner policies (pattern from 0004, created only when `current_user <> 'mudarris_app'`):
  - `FOR SELECT` on `notifications`.
  - `FOR SELECT, UPDATE` on `notification_deliveries`.
  - `FOR SELECT, DELETE` on `staff_devices`.
  - `FOR UPDATE` on `family_devices`.
  - Do **not** recreate the owner SELECT policies that already exist: `auth_lookup_owner_select` on `memberships` (0003), and `family_lookup_owner_select` on `family_devices` and `access_codes` (0004).
- Functions (owner-created, `SECURITY DEFINER`, `SET search_path = public, pg_temp`, `REVOKE ALL FROM PUBLIC`, `GRANT EXECUTE TO mudarris_app`):
  - `quiet_hours_release(p_now timestamptz, p_tz text, p_start int, p_end int) RETURNS timestamptz` (STABLE, not definer):
    - Returns `p_now` when not inside the window.
    - Otherwise returns the next local `p_end:00` converted back with `AT TIME ZONE p_tz`.
  - `claim_notification_deliveries(p_now timestamptz, p_limit int, p_lease_seconds int, p_claim uuid) RETURNS TABLE (delivery_id uuid, tenant_id uuid, notification_id uuid, kind text, title text, body text, data jsonb, student_id uuid, audience text, target text, device_id uuid, push_token text, attempts int, notification_created_at timestamptz)`:
    ```sql
    -- 1. pick: status='pending' AND next_attempt_at <= p_now AND (claimed_until IS NULL OR claimed_until <= p_now)
    --    ORDER BY next_attempt_at, id LIMIT least(p_limit, 200) FOR UPDATE SKIP LOCKED
    -- 2. UPDATE picked SET claim_id = p_claim, claimed_until = p_now + make_interval(secs => p_lease_seconds), attempts = attempts + 1
    -- 3. RETURN joined with notifications, and push_token resolved NOW (not at fan-out):
    --    family_device: d.revoked_at IS NULL AND code.active AND d.push_token
    --    staff_device:  membership (tenant, user) status = 'active' AND sd.push_token
    --    anything else -> push_token NULL (worker marks the delivery 'skipped')
    ```
  - `prune_push_token(p_token text) RETURNS int`: sets `push_token = NULL` on every `family_devices` row with that token and deletes the `staff_devices` rows with it, in all tenants. Returns the number of rows touched.

- [ ] **Step 1: Write the failing tests:**
  - `migrate.e2e-spec.ts` grants are the exact allow-list above, and the three new tables are in `NOT_SYNCED` (the feed-trigger catalog test stays green).
  - RLS: tenant A cannot see B's notifications or deliveries.
  - CHECK `23514` on:
    - `payment_recorded` with audience `both`;
    - `contains_money=true` with audience `student`;
    - a family row without `student_id`;
    - a quiet-hours start without an end;
    - start = end.
  - A composite FK to another tenant's student fails.
  - `mudarris_app` cannot `UPDATE` or `DELETE` `notifications` (`42501`).
  - `claim_notification_deliveries` as `mudarris_app`, outside any tenant context:
    - It returns due rows from two tenants, and a second call within the lease returns none.
    - After `p_now + 121 s` the rows return again, with `attempts` 2.
    - A row whose family device is revoked returns `push_token NULL`.
  - `prune_push_token` clears the token on a family device in tenant A and deletes a staff device in tenant B.
  - `quiet_hours_release` for Cairo, window 22→7:
    - `2026-11-30T20:30:00Z` (22:30 local) → `2026-12-01T05:00:00Z`.
    - `2026-07-15T21:00:00Z` (00:00 local, UTC+3) → `2026-07-16T04:00:00Z`.
    - `2026-11-30T10:00:00Z` → unchanged.
    - Window 13→15 at 14:00 local → 15:00 local the same day.
- [ ] **Step 2:** Run `pnpm -C apps/api test:e2e -- migrate notifications/schema` → FAIL.
- [ ] **Step 3:** Write the migration and the `schema.ts` types.
- [ ] **Step 4:** Run → PASS. Commit `feat(notifications): outbox, deliveries, staff devices, claim/prune definer functions`.

### Task 3: Arabic copy templates (pure)

**Files:**
- Create: `apps/api/src/notifications/copy.ts`, `apps/api/src/notifications/copy.spec.ts`, `apps/api/src/notifications/kinds.ts`

**Interfaces:**
```ts
export const FAMILY_KINDS = ['attendance_present','attendance_absent','homework','payment_recorded','exam_result','daily_summary'] as const;
export const STAFF_KINDS = ['pending_registration'] as const;
export type NotificationKind = (typeof FAMILY_KINDS)[number] | (typeof STAFF_KINDS)[number];
export const STAFF_KIND_PERMISSION: Record<(typeof STAFF_KINDS)[number], Permission> = { pending_registration: Permission.ViewStudents };  // src/permissions/permission.enum.ts
export const CHANNEL: Record<NotificationKind, 'money' | 'school' | 'staff'>;

export interface TeacherVoice { honorific: 'mister' | 'ustaz' | 'miss' | 'ustaza'; gender: 'male' | 'female'; displayName: string }
export interface Rendered { title: string; body: string; containsMoney: boolean }
export function teacherRef(t: TeacherVoice): string;                     // 'مستر أحمد'
export function arabicDate(isoDate: string): string;                       // '2026-11-30' -> 'الاثنين 30 نوفمبر'
export function arabicMonth(month: string): string;                        // '2026-11' -> 'نوفمبر 2026'
export const copy: {
  attendance(t: TeacherVoice, a: { student: string; date: string; status: 'present' | 'late' | 'absent' }): Rendered;
  homework(t: TeacherVoice, h: { student: string; date: string; status: 'not_submitted' | 'done' | 'not_done' | 'late' }): Rendered;
  paymentRecorded(t: TeacherVoice, p: { student: string; month: string; amount: string; remaining: string }): Rendered;  // containsMoney: true
  examResult(t: TeacherVoice, r: { student: string; examTitle: string; score: string; total: string; change: 'shown' | 'grade_changed' }): Rendered;
  dailySummary(t: TeacherVoice, s: { student: string; date: string; audience: 'parent' | 'student';
    attendance: 'present' | 'late' | 'absent' | null; homework: string[]; results: { examTitle: string; score: string; total: string }[];
    dues: { month: string; remaining: string }[] }): Rendered;          // dues ignored unless audience === 'parent'
  pendingRegistration(r: { name: string; gradeYear: string }): Rendered;
};
```
**Copy (exact strings; `{t}` = `teacherRef`, `{d}` = `arabicDate`):**
```
attendance present: title 'تسجيل حضور'  body 'تم تسجيل حضور {student} حصة {t} يوم {d}'
attendance late:    title 'تسجيل حضور'  body 'تم تسجيل حضور {student} (متأخر) حصة {t} يوم {d}'
attendance absent:  title 'تسجيل غياب'  body 'تم تسجيل غياب {student} عن حصة {t} يوم {d}'
homework:           title 'الواجب'       body 'واجب {student} يوم {d}: {label}'
                    labels: done 'تم التسليم' | not_submitted 'لم يُسلّم' | not_done 'غير مكتمل' | late 'تم التسليم متأخرًا'
payment:            title 'تم استلام الدفع'
                    body  'تم استلام {amount} ج.م من مصروفات {arabicMonth} لـ{student}.' + (remaining == '0.00' ? ' تم السداد بالكامل.' : ' المتبقي {remaining} ج.م.')
exam_result:        title 'نتيجة امتحان' (change 'shown') | 'تعديل نتيجة امتحان' (change 'grade_changed')
                    body '{student} — {examTitle}: {score} من {total}'   ({score} = effectiveScore, {total} = totalMarks, marks strings as stored, e.g. '17.00')
daily_summary:      title 'ملخص اليوم'
                    lines: 'ملخص يوم {d} — {student}', 'الحضور: حاضر|متأخر|غائب' (if any), 'الواجب: {labels joined "، "}' (if any),
                           'الامتحانات: {examTitle} {score} من {total}' (each), parent only: 'مصروفات مستحقة: {arabicMonth} — المتبقي {remaining} ج.م' (each),
                           footer male '{t} يتمنى لكم يومًا سعيدًا' / female '{t} تتمنى لكم يومًا سعيدًا'
pending_registration: title 'طلب تسجيل جديد'  body '{name} — {gradeLabelAr}' (grade labels from the 12 Egyptian grade keys, e.g. '1st_secondary' -> 'الصف الأول الثانوي')
```
- `containsMoney` is true for `paymentRecorded`, and for `dailySummary` only when the audience is `parent` and there are dues lines.

- [ ] **Step 1: Write the failing tests:**
  - Each string above, exactly, for `mister` and `ustaza` (the footer verb agrees with gender), and both `examResult` titles.
  - `arabicDate('2026-11-30') === 'الاثنين 30 نوفمبر'`. `arabicMonth('2027-01') === 'يناير 2027'`.
  - `paymentRecorded(..., {amount:'250.00', remaining:'0.00'})` ends with `تم السداد بالكامل.`, and `containsMoney` is true.
  - `dailySummary` with `audience:'student'` and dues present → there is no dues line, the body does not contain `ج.م`, and `containsMoney` is false.
  - Every rendered title is ≤ 200 code points and every body ≤ 2000 (the summary is truncated at line boundaries, ending in `…`).
  - All 12 `GRADES` keys (`src/common/egypt.ts`) have labels.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(notifications): Arabic copy templates with teacher honorific and gender`.

### Task 4: NotificationService (outbox write and fan-out), quiet hours, profile fields

**Files:**
- Create: `apps/api/src/notifications/{notifications.module,notification.service}.ts`
- Modify: `apps/api/src/app.module.ts`, `apps/api/src/settings/profile.commands.ts` (four new patchable fields in `fieldsSchema` and `COLUMNS`), `apps/api/src/settings/profile.service.ts` (`SELECT_PROFILE` and `profileView`: the feed and `GET /settings/profile` view), `docs/SYNC_PROTOCOL.md` (the `profile.patch` field list and the `teacher_profiles` row of the feed-entities table)
- Test: `apps/api/test/notifications/enqueue.e2e-spec.ts`

**Interfaces:**
```ts
export type FamilyEnqueue = { recipient: 'family'; kind: (typeof FAMILY_KINDS)[number]; studentId: string; audience: 'parent' | 'student' | 'both'; rendered: Rendered; data?: Record<string, string>; dedupeKey: string };
export type StaffEnqueue  = { recipient: 'staff';  kind: (typeof STAFF_KINDS)[number]; rendered: Rendered; data?: Record<string, string>; dedupeKey: string };
@Injectable() export class NotificationService {
  /** Writes the notification and its deliveries in `trx` (caller's tenant context). Returns null on a dedupe hit (nothing written). */
  enqueue(trx: Transaction<DB>, tenantId: string, n: FamilyEnqueue | StaffEnqueue, now: Date): Promise<{ id: string; deliveries: number } | null>;
  /** Teacher voice (honorific, gender, display name, timezone, quiet hours) for templates; one query. */
  voice(trx: Transaction<DB>): Promise<TeacherVoice & { timezone: string; quietStart: number | null; quietEnd: number | null }>;
}
```
**Algorithm (implement exactly):**
```
assert rendered.containsMoney ⇒ audience == 'parent' (throw Error: programming bug, never a rejection)
insert notification (id newId(), contains_money = rendered.containsMoney) ON CONFLICT (tenant_id, dedupe_key) DO NOTHING RETURNING id
  none returned -> return null
release = quiet_hours_release(now, tz, quietStart, quietEnd) when both set, else now
family: devices = family_devices d JOIN access_codes c ON (c.tenant_id, c.id) = (d.tenant_id, d.access_code_id)
          WHERE c.student_id = studentId AND c.active AND d.revoked_at IS NULL AND d.push_token IS NOT NULL
            AND (audience = 'both' OR c.scope = audience) AND NOT (kind = ANY(d.muted_kinds))
staff:  devices = staff_devices sd JOIN memberships m ON (m.tenant_id, m.user_id) = (sd.tenant_id, sd.user_id)
          WHERE m.status = 'active' AND (m.role = 'owner' OR STAFF_KIND_PERMISSION[kind] = ANY(m.permissions))
insert one delivery per device (status 'pending', next_attempt_at = release) ON CONFLICT DO NOTHING
```
- `profile.patch` gains `dailySummaryEnabled: boolean`, `dailySummaryHour: int 0..23`, `quietHoursStart: int 0..23 | null` and `quietHoursEnd: int 0..23 | null`.
  - The quiet-hours pair is validated in `apply` on the **merged** row (`fields.x ?? cur.x`, as `honorific`/`gender` are merged today), with the same rule as the CHECK. A violation → `CommandRejection('validation_failed')`. A zod-only rule would wrongly reject a patch of `quietHoursStart` alone when an end is already stored.
  - Permission is unchanged (`manage_settings`). The feed view of `teacher_profiles` (`profileView` in `profile.service.ts`) gains the four fields.
  - `NotificationsModule` imports `SyncModule` and `ExamsModule`, provides its own `CLOCK`, and exports `NotificationService` (later tasks add their exports).

- [ ] **Step 1: Write the failing tests** (they call `enqueue` inside `SyncWriter.run` from a test-only provider):
  - A family `both` notification for a student with parent device P (token), student device S (token) and parent device Q (no token) → 2 deliveries (P, S), 0 for Q.
  - `audience:'parent'` → only P.
  - P with `muted_kinds {'homework'}` → no delivery for a `homework` notification, but the notification row exists.
  - A revoked device and a device on a rotated code → no delivery.
  - The same `dedupeKey` twice → the second returns `null`, and the row counts are unchanged.
  - `containsMoney` with `audience:'both'` → throws, and nothing is written.
  - Staff fan-out: owner device ✓; assistant with `view_students` ✓; a cashier whose custom permission set excludes `view_students` ✗ (the cashier preset includes it); disabled assistant ✗.
  - Quiet hours 22→7 Cairo, `now 2026-11-30T20:30:00Z` → `next_attempt_at 2026-12-01T05:00:00Z`.
  - `profile.patch {quietHoursStart: 22}` alone on a profile with no quiet hours → `validation_failed`. `{quietHoursStart: 22, quietHoursEnd: 7}` → applied and in the feed. Then `{quietHoursStart: 23}` alone → applied (merged pair). A cashier → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(notifications): transactional enqueue with device fan-out, mutes, quiet hours`.

### Task 5: Push sender (FCM HTTP v1) and delivery worker

**Files:**
- Create: `apps/api/src/notifications/push/{push-sender,fcm-sender,log-sender}.ts`, `apps/api/src/notifications/push/fcm-sender.spec.ts`, `apps/api/src/notifications/{push-worker,push-scheduler}.ts`
- Modify: `apps/api/src/notifications/notifications.module.ts` (providers, `PUSH_SENDER` binding), `apps/api/test/support/app.ts` (bind `FakePushSender` to `PUSH_SENDER` by default)
- Test: `apps/api/test/notifications/push-worker.e2e-spec.ts`

**Interfaces:**
```ts
export const PUSH_SENDER = Symbol('PUSH_SENDER');
export interface PushMessage { token: string; title: string; body: string; data: Record<string, string>; channelId: 'money' | 'school' | 'staff'; collapseKey: string }
export type PushResult =
  | { ok: true }
  | { ok: false; kind: 'dead'; error: string }                          // token gone: prune
  | { ok: false; kind: 'retry'; error: string; retryAfterMs?: number }  // 429/5xx/network/timeout/401
  | { ok: false; kind: 'fatal'; error: string };                        // bad message: no retry, token kept
export interface PushSender { send(m: PushMessage): Promise<PushResult> }

export class FcmHttpV1Sender implements PushSender {
  constructor(serviceAccount: { project_id: string; client_email: string; private_key: string }, fetchFn?: typeof fetch, clock?: Clock);
}
export class PushWorker {
  /** Claims up to `limit` due deliveries, sends with concurrency 10, acks with the claim id as a fence. */
  runOnce(now: Date, opts?: { limit?: number; leaseSeconds?: number }): Promise<{ claimed: number; sent: number; retried: number; dead: number; failed: number; expired: number; skipped: number }>;
}
```
- FCM:
  - OAuth: an RS256 JWT `{iss: client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: 'https://oauth2.googleapis.com/token', iat, exp: iat+3600}` → `POST https://oauth2.googleapis.com/token` (`grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer`). The access token is cached until 5 min before its `expires_in`, and on a `401` from FCM it is dropped once.
  - Send: `POST https://fcm.googleapis.com/v1/projects/{project_id}/messages:send` with `{message:{token, notification:{title, body}, data, android:{priority:'HIGH', ttl:'86400s', collapse_key, notification:{channel_id, tag: collapseKey}}}}`, using `AbortSignal.timeout(10_000)`.
- **Classification (exact):**
  - `200` → ok.
  - `404`, or a body with `UNREGISTERED`, or `403` with `SENDER_ID_MISMATCH` → `dead`.
  - `400` with `INVALID_ARGUMENT`:
    - when the message mentions the registration token → `dead`;
    - otherwise → `fatal`.
  - `429`, `500`, `503`, a network error or a timeout → `retry`, with `retryAfterMs` from `Retry-After` (seconds or HTTP date).
  - `401`/`403` otherwise → `retry` (a config problem; `error` is logged once per minute).
- **Worker algorithm (implement exactly):**
  ```
  claim = newId(); rows = claim_notification_deliveries(now, limit=50, lease=120, claim)
  per row (pool of 10):
    if now - notification_created_at > 24h        -> finish(row, 'expired')
    elif push_token is null or in deadTokens        -> finish(row, 'skipped')
    else r = sender.send({token, title, body, data: {notificationId, kind, tenantId, studentId?, audience?}, channelId: CHANNEL[kind], collapseKey: notificationId})
      ok    -> finish(row, 'sent', sent_at = now)
      dead  -> finish(row, 'dead'); prune_push_token(token); add token to this run's deadTokens set
               (rows of other runs resolve push_token NULL at claim -> 'skipped'; prune_push_token leaves no device to look up afterwards)
      fatal -> finish(row, 'failed', last_error)
      retry -> attempts >= 8 ? finish(row, 'failed') : finish(row, 'pending', next_attempt_at = now + max(min(30s·2^(attempts-1), 1h), retryAfterMs ?? 0), claimed_until = null)
    an unexpected throw (bug) -> leave the row claimed (lease expiry retries it), log error
  finish = withTenant(row.tenant_id): UPDATE notification_deliveries SET … WHERE id = row.delivery_id AND claim_id = claim AND status = 'pending'
  last_error truncated to 500 chars and never contains the token
  ```
- `PushScheduler`:
  - An `IntervalRunner` (`PUSH_WORKER_ENABLED`, `PUSH_WORKER_INTERVAL_MS`, boot delay 5 s).
  - Loops `runOnce` while `claimed === limit`, with at most 10 loops per tick.
  - Binds `PUSH_SENDER` to `FcmHttpV1Sender` when `PUSH_PROVIDER=fcm`, else to `LogPushSender`, which logs kind and tenant only.

- [ ] **Step 1: Write the failing tests:**
  - `fcm-sender.spec.ts` with a fake `fetch`:
    - The OAuth JWT has the exact claims, and its signature verifies with the public half of a test RSA key.
    - The token is cached across 2 sends and refreshed after the expiry.
    - Each classification row maps as stated (one case each, `Retry-After: 120` → `120000`).
    - The exact message body shape.
    - A timeout → `retry`.
  - `push-worker.e2e-spec.ts` covers **Review Focus 2** as stated, plus:
    - A 25 h old notification → `expired` and not sent.
    - A delivery to a device revoked after fan-out → `skipped` and not sent.
    - `fatal` → `failed` after 1 attempt.
    - A retry clears `claimed_until`, so the next due run claims it.
    - `last_error` never contains the token.
  - Scheduler: with the env enabled and a 100 ms interval, `runOnce` is called at least twice and never concurrently.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(push): FCM HTTP v1 sender and fenced, leased delivery worker`.

### Task 6: Event sources (hooks, registration alert, exam results)

**Files:**
- Create: `apps/api/src/notifications/{notification.hooks,exam-result-notifier}.ts`
- Modify:
  - `apps/api/src/notifications/notifications.module.ts`: providers, and export `ExamResultNotifier`.
  - `apps/api/src/registrations/registrations.service.ts`: enqueue inside the existing `writer.run`.
  - `apps/api/src/registrations/registrations.module.ts`: import `NotificationsModule`.
  - `apps/api/src/exams/exam-results.service.ts`: the listener registry, the calls from `recompute`, and the new `refreshVisibility`.
  - `apps/api/src/exams/family-visibility.ts`: `refreshFamilyVisibility` returns the rows it showed.
  - `apps/api/src/exams/exam.commands.ts`: `exam.set_status` calls `this.results.refreshVisibility`.
  - `docs/SYNC_PROTOCOL.md`: `Side effect:` lines for the newly hooked commands.
- Test: `apps/api/test/notifications/sources.e2e-spec.ts`

**Interfaces:**
- `NotificationHooks implements OnModuleInit` registers `afterApply` for `payment.record`, `attendance.mark` and `homework.mark`. Each hook body runs in a nested savepoint `notify`, guarded like `guardMoneyRefresh` (`src/money/money.helpers.ts`):
  - On **any** error the hook rolls back to the savepoint, logs `error` with the command id and kind, and returns. A notification bug never rejects or retries the command (see Decisions).
  - A `CommandRejection` thrown by a **later** hook still rolls back the notification, because it is inside the command's savepoint.
- The protocol drift test (`test/sync/protocol-doc.e2e-spec.ts`, "documents a `Side effect:` line exactly for the commands with after-apply hooks") needs these `SYNC_PROTOCOL.md` edits in this task:
  - Add a `Side effect:` line to `payment.record` and to `homework.mark`.
  - Extend `attendance.mark`'s existing line. It already has one, from the money hook.
- `payment.record`:
  - Load the invoice's events after the handler, and test whether the event `ctx.commandId` is counted, using `deriveInvoiceState(...).countedIds` from `src/money/ledger.ts`.
  - When it is counted, enqueue `payment_recorded` with audience `parent` and data `{studentId, month, invoiceId}`.
  - The amount is `p.amount`. `remaining = max(0, net − collected)`, which is the hook's `result.data.remaining` from `resultOf`.
- `attendance.mark` / `homework.mark`:
  - Skip when the student is soft-deleted, or when `date < tenant today − 2 days`. Use `tenantTodaySql(tz, now)` from `src/common/dates.ts`, with `now` from `CLOCK`.
  - Kind: `present`/`late` → `attendance_present`, `absent` → `attendance_absent`. Homework: every status → `homework`.
  - The row id is `sessionRowId(kind, studentId, groupId, date)` (`src/sessions/session-ids.ts`). Dedupe key with the row id and status (Global Constraints).
- **Exam results (2c hook point, inside the same transaction):**
  ```ts
  // src/exams/exam-results.service.ts
  export interface ExamResultVisibleChange {
    resultId: string; examId: string; studentId: string;
    change: 'shown' | 'grade_changed';            // shown: family_visible false -> true; grade_changed: visible before and after, grade snapshot (rank excluded) differs
    after: { effectiveScore: string; totalMarks: string; percentage: string };
  }
  export type ExamResultListener = (trx: Transaction<DB>, tenantId: string, e: ExamResultVisibleChange) => Promise<void>;
  class ExamResults {
    /** Registered at module init (like CommandRegistry.afterApply); called in registration order. */
    onVisibleChange(listener: ExamResultListener): void;
    /** refreshFamilyVisibility(trx, examId) + listeners ('shown') for every row it turned visible. */
    refreshVisibility(trx: Transaction<DB>, tenantId: string, examId: string): Promise<void>;
  }
  // src/exams/family-visibility.ts: refreshFamilyVisibility(trx, examId): Promise<{ shown: { id: string; studentId: string }[] }>
  ```
  - `recompute` calls the listeners after its UPDATE, with `visible && !row.family_visible` → `shown`, and `visible && row.family_visible && grade changed` → `grade_changed`.
    - "Grade changed" is the same rank-free comparison that `auditGradeChange` uses. This is exactly when `exam_result.grade_changed` carries `familyVisible: true` (R6, and the 2c "Phase 2d" deferred item).
    - A hidden, or newly hidden, result never calls a listener.
  - `exam.set_status` (the non-draft branch) switches from `refreshFamilyVisibility` to `this.results.refreshVisibility`, so `running → finished` notifies (R11).
  - The `entity.delete` exam path keeps calling `refreshFamilyVisibility` directly. A deleted exam is never `finished`, so it only hides.
  - All the recompute callers (`exam_result.submit`/`record_paper`, `essay.grade`, `exam_result.approve`/`set_bonus`, `exam.patch`/`set_questions`/`set_status` (draft crossing)/`regrade`) are covered through `recompute` with no other change.
- `ExamResultNotifier implements OnModuleInit` registers one listener through `ExamResults.onVisibleChange`.
  - The listener body runs in a nested savepoint `notify_exam` with the same guard as the hooks: an error is logged and swallowed.
  - It skips a soft-deleted student.
  - It loads the exam `title`, the student name, the voice, and the result's latest `exam_result` notification (`dedupe_key LIKE 'exam_result|<resultId>|%'`, newest first).
  - When `after.effectiveScore/totalMarks` equals that notification's `data.score/total`, it returns. Otherwise it enqueues `exam_result` with:
    - audience `both` (marks are not money);
    - `copy.examResult(..., {score: effectiveScore, total: totalMarks, change})`;
    - data `{studentId, examId, resultId, score, total}`;
    - dedupe key `exam_result|<resultId>|<n>` (Global Constraints).
  - `now` comes from `CLOCK`.
- Registration: after the `pending_registrations` insert, in the same `writer.run`, enqueue `pending_registration` with dedupe `pending_registration|<id>` and data `{registrationId}`. A failure here does propagate, so the registration rolls back and the caller gets 500 (or 400 for a `23514`, through the existing catch). It is a public route with nothing queued client-side.

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 1** as stated, using a test-only hook through `createTestApp({providers})`.
  - **Review Focus 3**, sources part:
    - parent and student devices, `payment.record` → one delivery, to the parent device;
    - the notification body contains `250.00 ج.م`;
    - `contains_money` is true.
  - A payment stored but not counted (older than the latest reopen, the 2b Review Focus 2 setup) → no notification.
  - `attendance.mark absent` → one `attendance_absent`. The same status with a new command id → still one. Then `present` → one `attendance_present`.
  - A date 3 days back → none. A soft-deleted student → none.
  - `homework.mark done` → body `… تم التسليم`.
  - A failing notification (a test override makes `enqueue` throw `Error`) → the command is still `applied`, the attendance row exists, and no notification exists.
  - Registration submit → one staff alert with a delivery to the owner device. A duplicate submit (`duplicate` path) → no second alert.
  - Exam results (real 2c commands; helpers in `test/support/exams.ts`):
    - An online submit while the exam is `running` → no notification (R11).
    - `exam.set_status finished` → exactly one `exam_result` (`shown`) per visible result, with parent and student deliveries.
    - Replaying the same batch → still one.
    - `finished → running → finished` with no grade change → still one (re-shown silently).
    - `exam.regrade` changing a visible grade → one more (`grade_changed`, title `تعديل نتيجة امتحان`, `n` = 2). An identical regrade → none.
    - A regrade back to the first grade → one more (`n` = 3).
    - An essay result: `essay.grade` while approval is pending → none. Then `exam_result.approve` on a finished exam → one `shown`.
    - A blocked or in-progress result → none.
    - A listener that throws → the command is still `applied`, and `family_visible` is still set.
    - A rejected exam command → no notification.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run `pnpm -C apps/api test:e2e -- notifications/sources exams protocol-doc` → PASS. The existing exams suites stay green. Commit `feat(notifications): payment/attendance/homework/registration sources, exam-result notifications on family visibility`.

### Task 7: Device registration, preferences, in-app lists and seen marks

**Files:**
- Create:
  - `apps/api/src/notifications/{staff-alerts.controller,devices.controller,inbox.service}.ts`;
  - `apps/api/src/family/family-notifications.controller.ts`: the family **write** routes;
  - `apps/api/src/family/family-write.throttle.ts`: 30/min per device.
- Modify:
  - `apps/api/src/family/family.controller.ts`: the two family **GET** routes.
  - `apps/api/src/family/family.module.ts`: import `NotificationsModule`, and register the new controller and guard.
  - `apps/api/src/notifications/notifications.module.ts`: export `InboxService`.
  - `apps/api/src/staff/staff.service.ts`: disable → delete the user's `staff_devices`.
  - `apps/api/src/auth/auth.service.ts` and `apps/api/src/auth/auth.controller.ts`:
    - `changePassword` deletes the user's `staff_devices`;
    - `logout` gains an optional `pushToken` (a `logoutSchema` that extends `tokenSchema`) and deletes that device of the user.
  - `docs/FAMILY_API.md`: sections for the new family routes; the intro text "Family devices **only read**" becomes "only read data, plus their own push token, mute preferences and seen mark"; the error table; the rate-limit section.
  - `apps/api/test/family/family-api-doc.e2e-spec.ts`: the drift test, extended as below.
- Test: `apps/api/test/notifications/inbox.e2e-spec.ts`

**Routes:**

| Route | Guard | Body / query | Response |
|---|---|---|---|
| `PUT /family/push-token` | `@FamilyAuthenticated` | `{token: string 1..4096}` | `204` |
| `DELETE /family/push-token` | family | — | `204` |
| `GET /family/notification-preferences` | family | — | `200 {mutedKinds: FamilyKind[], available: FamilyKind[]}` (`available` excludes `payment_recorded` for student scope) |
| `PUT /family/notification-preferences` | family | `{mutedKinds: FamilyKind[] (unique, ≤ 6)}` | `200` same shape |
| `GET /family/notifications` | family | `?before=<id>&limit=1..50 (default 30)` | `200 {items:[{id, kind, title, body, data, createdAt, seen}], unseen: number, next: string \| null}` |
| `POST /family/notifications/seen` | family | `{upTo: <notification id>}` | `204` |
| `PUT /devices/push-token` | `@AuthenticatedOnly` | `{token, platform:'android', deviceName?: string ≤ 100}` | `204` (upsert on `(tenant_id, push_token)` and re-points `user_id`) |
| `DELETE /devices/push-token` | `@AuthenticatedOnly` | `{token}` | `204` (own rows only; unknown → `204`) |
| `GET /alerts` | `@AuthenticatedOnly` | `?before=&limit=` | as `/family/notifications`, filtered: owner sees all; others see `permission = ANY(perms)` |
| `POST /alerts/seen` | `@AuthenticatedOnly` | `{upTo}` | `204` (sets `memberships.alerts_seen_at`) |

- Family list:
  - `student_id = family.studentId`, the audience filter by `family.scope` (Global Constraints), ordered `created_at DESC, id DESC`.
  - `seen` = `created_at <= notifications_seen_at`.
  - The `before` id must belong to a visible row, else `400 validation_failed`.
- Seen:
  - `upTo` must be a visible row, else `404 not_found`.
  - `notifications_seen_at = greatest(existing, row.created_at)`. Monotonic: an older `upTo` never un-sees.
- **Fit with the Phase 2e family module:**
  - `GET /family/notifications` and `GET /family/notification-preferences` are methods of `FamilyController`. They inherit `@FamilyAuthenticated()`, `FamilyReadThrottleGuard`, `@SkipThrottle()` and `FamilyEtagInterceptor`. Their query is parsed strictly, so an unknown key → `400`. The ETag changes when `seen`/`unseen` or the preferences change.
  - The `PUT`/`DELETE`/`POST` family routes live in `FamilyNotificationsController` (`@Controller('family')`, in `FamilyModule`). It uses the same `@FamilyAuthenticated()`, `@SkipThrottle()` and `FamilyReadThrottleGuard` (the shared 120/min device budget) and adds `FamilyWriteThrottleGuard` (`family:write:<deviceId>`, 30/min). It has **no** ETag interceptor, because 204 bodies are never ETagged.
  - Writes to `family_devices` use `withTenant(family.tenantId)`. The table is not synced, so `SyncWriter` is not needed.
- **Drift test (`family-api-doc.e2e-spec.ts`):**
  - The heading regex accepts `GET|POST|PUT|DELETE`.
  - The expected heading set = every routed method (any HTTP method) of `FamilyController` and `FamilyNotificationsController`, plus `POST /family/redeem`.
  - The live-response checks stay GET-only.
  - Each new section has `Scope:` and `Nullable:` lines.
  - `items[].data` documents the union of all family-kind data keys, each as `"<optional>"`: `studentId`, `month`, `invoiceId`, `date`, `examId`, `resultId`, `score`, `total`. No data key is in `AMOUNT_KEYS`. `remaining` and `amount` appear only in the body text, never in `data`.
  - The shared fixture gains a notification visible to both scopes (an `attendance.mark` command at the fixture `CLOCK`), so the student example's `items[]` keys exist live.
- `PUT /family/push-token` never clears the same token from other family devices. Several codes on one phone (the keyring) legitimately share one FCM token. Only `prune_push_token` clears a token, and only when FCM reports it `dead`.
- Rate limit `30/min` per family device (`FamilyWriteThrottleGuard`) and per staff user on the `PUT`/`POST`/`DELETE` routes, through `RateLimiter`. A student scope muting `payment_recorded` (not in its `available`) → `400 validation_failed`.

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 3**, read part:
    - The student token never lists `payment_recorded`, and a parent-only daily summary row is absent for it.
    - A student token calling `seen` with a parent-only id → `404`.
    - Another tenant's or another student's notification id → `404`.
  - Pagination: 35 rows → 30 + `next`, then 5 + `next: null`.
  - `unseen` drops after `seen`. An older `upTo` does not raise it back.
  - `PUT /family/notification-preferences {mutedKinds:['homework']}` → the next `homework` notification has no delivery for that device, but is still listed. An unknown kind → `400`.
  - Staff:
    - A cashier whose custom permissions exclude `view_students` (the preset includes it) sees no `pending_registration` alert; the owner does.
    - `PUT /devices/push-token` twice by two users with the same token → one row, owned by the second user.
    - `POST /auth/logout {refreshToken, pushToken}` → that device row is deleted. Without `pushToken`, logout behaves as before.
    - `staff disable` → the user's rows are deleted.
  - A staff JWT on `/family/*` → `401`. A family token on `/alerts` → `401`.
  - Phase 2e rules on the new routes:
    - `GET /family/notifications` returns an `ETag`, and a 304 on a match.
    - A revoked device with a matching `If-None-Match` → `401`, not `304`.
    - `PUT /family/push-token` has no `ETag` header.
    - The 31st write in a minute → `429 rate_limited`.
    - The family drift test passes.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run `pnpm -C apps/api test:e2e -- notifications/inbox family` → PASS. Commit `feat(notifications): push-token registration, mute preferences, family and staff inboxes`.

### Task 8: Daily summary job

**Files:**
- Create: `apps/api/src/notifications/{daily-summary.job,daily-summary.scheduler}.ts`, `apps/api/src/notifications/exam-results.source.ts`
- Modify:
  - `apps/api/src/exams/exam-family-reads.service.ts`: add `visibleOnDay`. `ExamFamilyReads` stays the single family gate (2c R1).
  - `apps/api/src/notifications/notifications.module.ts`: bind `EXAM_RESULTS_SOURCE`, and register the job and the scheduler.
- Test: `apps/api/test/notifications/daily-summary.e2e-spec.ts`

**Interfaces:**
```ts
/** Bound to ExamFamilyResultsSource (this file), an adapter over ExamFamilyReads.visibleOnDay; tests may override it. */
export const EXAM_RESULTS_SOURCE = Symbol('EXAM_RESULTS_SOURCE');
export interface ExamResultsSource { forDay(trx: Transaction<DB>, studentIds: string[], date: string, tz: string): Promise<Map<string, { examTitle: string; score: string; total: string }[]>> }
// src/exams/exam-family-reads.service.ts (new method). Rows with family_visible = true (same gate as the family routes)
// whose first-visible time, family_visible_at AT TIME ZONE tz, falls on `date`. score = effective_score, total = total_marks, examTitle = exams.title.
visibleOnDay(trx: Transaction<DB>, studentIds: string[], date: string, tz: string): Promise<Map<string, { examTitle: string; score: string; total: string }[]>>;
export class DailySummaryJob {
  runOnce(now: Date, hooks?: { onStudent?: (tenantId: string, n: number) => void }): Promise<{ tenants: number; sent: number; failed: string[] }>;
}
```
**Algorithm (implement exactly):**
```
for tenant in (select id from tenants order by id):              -- every status; one withTenant tx per tenant; failures listed, run continues
  p = teacher_profiles; skip if missing or !daily_summary_enabled
  local = (now at time zone p.timezone); today = local::date; skip if extract(hour from local) < p.daily_summary_hour
  students with deleted_at null and status 'active' that have attendance or homework on `today`, or a result from EXAM_RESULTS_SOURCE
  per student:
    dues = invoices of the student with status in ('pending','partial') and month <= monthOf(today): [{month, remaining = net - collected}]
    for audience in ('parent','student'):
      enqueue(family, 'daily_summary', audience, copy.dailySummary(..., dues: audience=='parent' ? dues : []),
              dedupeKey 'daily_summary|<audience>|<studentId>|<today>', data {studentId, date: today})
```
- `DailySummaryScheduler`: an `IntervalRunner` (`SUMMARY_JOB_ENABLED`, `SUMMARY_JOB_INTERVAL_MS`, boot delay 60 s).
- Several processes are safe because the dedupe key is unique.

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 4** as stated.
  - The content of a student with `present`, homework `done` and a `250.00` partial invoice with `100.00` collected:
    - the parent body contains `الحضور: حاضر`, `الواجب: تم التسليم` and `المتبقي 150.00 ج.م`;
    - the student body has the first two lines and no `ج.م`.
  - A student with no activity today → nothing, even with dues.
  - `daily_summary_enabled=false` → nothing.
  - A suspended tenant → still sent.
  - A failure injected at tenant B's 2nd student → B has 0 summary rows (the tx is rolled back), A is complete, and `failed [B]`. A rerun completes B.
  - A test-bound `ExamResultsSource` returning one result → the line `الامتحانات: …` is in both rows.
  - With the real source:
    - A result made visible (`exam.set_status finished`), whose `family_visible_at` is then set by the owner to the injected test day (it is stamped with DB `now()`, not `CLOCK`) → a `الامتحانات` line, and the student counts as active even with no attendance or homework.
    - A result still hidden (exam `running`) → no line.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(notifications): daily summary per tenant time zone, once per day`.

### Task 9: Staff password reset by email

**Files:**
- Create: `apps/api/migrations/0029_password_reset.sql`, `apps/api/src/auth/{password-reset.service,password-reset.controller,password-reset-throttle.guard}.ts`, `apps/api/src/email/{email.module,email-sender,resend-sender,log-sender}.ts`, `apps/api/src/email/resend-sender.spec.ts`
- Modify: `apps/api/src/auth/auth.module.ts`, `apps/api/src/app.module.ts` (`EmailModule`), `apps/api/src/audit/audit.service.ts` (`AUDIT_ACTIONS`), `apps/api/src/db/schema.ts`, `apps/api/test/db/migrate.e2e-spec.ts` (`APP_GRANTS`: `password_reset_tokens` is global, with no `tenant_id`, so it is not in `NOT_SYNCED`), `apps/api/test/support/app.ts` (bind `FakeEmailSender` to `EMAIL_SENDER` by default)
- Test: `apps/api/test/auth/password-reset.e2e-spec.ts`

**Interfaces:**
```sql
CREATE TABLE password_reset_tokens (           -- global like refresh_tokens: staff_users has no tenant
  id uuid PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES staff_users(id),
  token_hash bytea NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  used_at timestamptz
);
CREATE INDEX password_reset_tokens_user_idx ON password_reset_tokens (user_id) WHERE used_at IS NULL;
GRANT SELECT, INSERT, UPDATE, DELETE ON password_reset_tokens TO mudarris_app;
```
```ts
export const EMAIL_SENDER = Symbol('EMAIL_SENDER');
export interface EmailMessage { to: string; subject: string; text: string; html: string }
export interface EmailSender { send(m: EmailMessage): Promise<void> }   // throws on failure
export class ResendEmailSender implements EmailSender { constructor(apiKey: string, from: string, fetchFn?: typeof fetch) }
// POST https://api.resend.com/emails  {from, to:[to], subject, text, html}  Authorization: Bearer <key>, timeout 10 s
```
- Routes (`@Public`):
  - `POST /auth/password-reset/request {email}`. A malformed body → still `202` (no validation oracle beyond "body is JSON").
  - `POST /auth/password-reset/confirm {token, newPassword}`:
    - `newPassword` uses the same zod rule as change-password.
    - → `204`, or `400 invalid_token` with the message `Invalid or expired reset link`.
- **Request algorithm:**
  ```
  throttle (guard) -> look up user by email (citext) and membershipForUser (src/auth/tokens.ts)
  if user && membership.status == 'active':
    in one transaction: UPDATE password_reset_tokens SET used_at = now WHERE user_id = u AND used_at IS NULL
                        INSERT {id, user_id, token_hash = sha256(token), expires_at = now + 30 min}
                        audit auth.password_reset_requested (tenant = membership.tenant_id)
    after the response: void emailSender.send(arabic reset email with link).catch(log warn without token)
  return 202 {"status":"sent"}
  ```
- **Confirm algorithm:**
  ```
  UPDATE password_reset_tokens SET used_at = now WHERE token_hash = sha256(token) AND used_at IS NULL AND expires_at > now RETURNING user_id
  none -> 400 invalid_token
  same transaction: hash new password; staff_users SET password_hash, must_change_password = false;
                    revoke every refresh token of the user; delete staff_devices of the user (withTenant of their membership);
                    audit auth.password_reset
  ```
- The email (Arabic, RTL html plus plain text):
  - Subject: `إعادة تعيين كلمة المرور — مدرّس`.
  - Body: says the link is valid for 30 minutes and that, if you did not request it, you can ignore the email.
- `now` comes from `CLOCK` (expiry is tested with an injected clock). SQL uses `${now}::timestamptz`, not `now()`.

- [ ] **Step 1: Write the failing tests:**
  - **Review Focus 5** as stated.
  - `resend-sender.spec.ts`: the exact request (URL, headers, body) with a fake `fetch`. A non-2xx → throws without echoing the API key.
  - The `log` email sender in `NODE_ENV=production` does not log the link (spy on the logger).
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(auth): staff password reset by email (single-use hashed token, 30 min, no enumeration)`.

### Task 10: Retention job

**Files:**
- Create: `apps/api/migrations/0030_retention.sql`, `apps/api/src/jobs/{retention.job,retention.scheduler,jobs.module}.ts`
- Modify: `apps/api/src/app.module.ts` (`JobsModule`), `apps/api/src/audit/audit.service.ts` (add `retention.pruned` to `AUDIT_ACTIONS`), `apps/api/test/db/migrate.e2e-spec.ts` (definer-function and owner-policy assertions; grants unchanged)
- Test: `apps/api/test/jobs/retention.e2e-spec.ts`

**Interfaces:**
```sql
-- owner-created SECURITY DEFINER, EXECUTE to mudarris_app only; floors enforced inside.
-- FORCE RLS applies to the owner too: 0030 adds owner-only policies (0004 pattern) FOR SELECT, DELETE ON sync_commands
-- and FOR DELETE ON notifications (SELECT from 0028); the delivery cascade is an RI action and bypasses RLS.
prune_sync_commands(p_before timestamptz, p_limit int) RETURNS int
  -- DELETE … WHERE ctid IN (SELECT ctid FROM sync_commands WHERE received_at < least(p_before, now() - interval '90 days') LIMIT least(p_limit, 10000))
prune_notifications(p_before timestamptz, p_limit int) RETURNS int
  -- same shape on notifications.created_at with floor now() - interval '180 days' (deliveries cascade)
```
```ts
export class RetentionJob { runOnce(now: Date): Promise<{ syncCommands: number; notifications: number; resetTokens: number }> }
```
- `runOnce`:
  - Loops each prune in batches of 5000 until a batch returns less than 5000.
  - Deletes `password_reset_tokens` with `expires_at < now − 1 day` (plain DELETE; the table is global).
  - Writes one `retention.pruned` audit row when any count > 0.
- `RetentionScheduler`: an `IntervalRunner` (`RETENTION_JOB_ENABLED`, `RETENTION_JOB_INTERVAL_MS`, boot delay 10 min).
- `mudarris_app` keeps **no** DELETE grant on `sync_commands` or `notifications` (the catalog test stays as it is).

- [ ] **Step 1: Write the failing tests:**
  - Rows backdated by the owner: `sync_commands` at 91 days and at 89 days in two tenants → only the 91-day rows are deleted.
  - Notifications at 181 and 179 days → only the 181-day ones go, and their deliveries cascade.
  - `prune_sync_commands(now() + interval '1 year', 10000)` called directly still deletes nothing newer than 90 days (the floor).
  - Rerun → zeros, and no audit row.
  - **Replay after pruning:** a `payment.record` applied 91 days ago (backdated `received_at`), pruned, then resent with the same command id → no second `payment_events` row. The result is `rejected` with the 23505 mapping (`already_exists`), and the invoice is unchanged.
  - An `attendance.mark` resent after pruning converges on the same row (natural key).
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(jobs): retention for sync_commands (90 d), notifications (180 d), reset tokens`.

### Task 11: Protocol docs, runbook, smoke, drift guard

**Files:**
- Create: `docs/NOTIFICATIONS.md`
- Modify: `docs/SYNC_PROTOCOL.md`, `docs/FAMILY_API.md` (the "Freshness" item 3 points to `NOTIFICATIONS.md`; the route sections themselves landed in Task 7), `docs/RUNBOOK.md`, `deploy/smoke.sh`, `apps/api/test/sync/protocol-doc.e2e-spec.ts` (+ a notifications-doc drift check)

**Content:**
- `docs/NOTIFICATIONS.md` (the contract for Phases 3 and 4):
  - the kinds table, audiences and the money rule;
  - when an exam result notifies: on becoming family-visible (exam `finished`, R11) and on a visible grade change; re-showing an unchanged grade is silent;
  - the push payload (`data` keys, channel ids, `tag`/`collapse_key` = notificationId: **apps must dedupe by `notificationId`**);
  - every route in the Task 7 table with its request and response;
  - seen semantics (a monotonic watermark per device or user);
  - mute semantics (mutes push only; the in-app list is unaffected);
  - quiet hours, and the daily summary schedule;
  - retry, expiry and at-least-once delivery;
  - device-token lifecycle: register after redeem/login and on every FCM token refresh; delete on logout; the server prunes dead tokens.
- `SYNC_PROTOCOL.md`:
  - the `profile.patch` fields from Task 4 (written there; verify), and the `Side effect:` lines from Task 6;
  - under `exam.set_status` / the results section: a result becoming family-visible, or a visible grade changing, writes an `exam_result` notification in the same transaction;
  - a "Command result retention" section: results are kept 90 days. A client must drop an outbox entry once it holds a stored result. A resend after 90 days is idempotent only for money (event id = command id) and natural-key commands. `*.patch`/`create` resends may reapply.
  - Notifications are **not** feed entities; they are read over REST.
- `RUNBOOK.md`:
  - the env table rows;
  - FCM setup (Firebase project → service account → `base64 -w0 sa.json`);
  - Resend setup (verify the domain `mudarris.online`, SPF/DKIM);
  - how to read worker logs;
  - "push stuck" triage: `select status, count(*) from notification_deliveries group by 1` as owner.
- `smoke.sh`: `POST /auth/password-reset/request` with a random email → `202`.
- Drift test:
  - every `FAMILY_KINDS`/`STAFF_KINDS` value appears in `NOTIFICATIONS.md`;
  - every new route appears in it;
  - the existing protocol drift test passes with the `profile.patch` fields.

- [ ] **Step 1:** Write the drift test → FAIL.
- [ ] **Step 2:** Write the docs. Run full `pnpm -C apps/api lint typecheck test test:e2e` → PASS.
- [ ] **Step 3:** Commit `docs: notifications contract, command retention, runbook env and FCM/email setup`.

---

## Phase 2d exit criteria
- CI green.
- The Review Focus tests pass three runs in a row.
- Catalog tests:
  - `notifications` has no UPDATE/DELETE grant.
  - `payment_recorded`/`contains_money` CHECKs exist.
  - Every new tenant table is RLS-forced and in `APP_GRANTS`.
- `grep -rn "fcm.googleapis\|api.resend.com" apps/api/test` returns nothing (no network in tests; reviewer check).
- `docs/NOTIFICATIONS.md`, `SYNC_PROTOCOL.md` and `FAMILY_API.md` match the code (drift tests).
- Staging smoke passes.
- A manual staging check, with the real Firebase project, of one push to a test Android device. It is recorded as pending if the owner has not provided the Firebase project yet (Phase 1 R9 precedent).

## Decisions made in this plan
- **Postgres outbox plus an in-process worker, not BullMQ.**
  - The notification must commit atomically with its cause, so its source of truth is a Postgres row in the same transaction. BullMQ would need either a second write after commit (lost on a crash between the two) or a relay that polls Postgres anyway.
  - `FOR UPDATE SKIP LOCKED` plus leases plus a fenced ack makes several API processes safe.
  - This matches 2b's in-process `InvoiceJob`, and Redis stays a cache and rate limiter only.
  - Revisit when one worker cannot drain the backlog: `PushWorker.runOnce` is a pure entry point a queue can wrap.
- **One notification row per student plus delivery rows per device, fanned out at enqueue.** Fan-out happens in the same transaction, so there is no separate fan-out step to lose. Devices that redeem later still see the history in-app.
- **The push token is re-resolved at claim time.** A device revoked or a code rotated after fan-out gets nothing (anti-goal: data of a revoked enrollment).
- **Audience on the row, a DB CHECK for money, and filtering at both fan-out and read.** The money-to-student leak is prevented in three independent places, and the strongest one is in the database.
- **At-least-once delivery with collapse by notification id.** Exactly-once push is impossible across a crash after send. A duplicate replaces the same banner and the app dedupes.
- **Notification failures never reject or retry the triggering command.** They sit in a nested savepoint and are logged. Losing a payment or attendance write to a notification bug is far worse than a missing push. A rejection of the command itself still removes the notification.
- **Hooks never run on replay, and dedupe keys back that up.** A device resending a batch never re-notifies.
- **Attendance and homework notify once per (row, status).** Re-marks with the same status are silent. A flip back to an earlier status is not re-sent (it was already announced).
- **No notification for backfills older than 2 days, clears, soft-deleted students, or uncounted payments.** Parents get timely, true messages. An uncounted payment is a conflict for staff first.
- **The daily summary covers tenant-local today, from `daily_summary_hour` (default 21:00) until local midnight, and is never sent late.**
  - An evening summary is useful; a stale one the next day is noise.
  - The per-day dedupe key makes it once-only across reruns and processes.
  - IANA time zones in SQL handle Egypt's DST.
- **Summary only for students with activity that day; dues appear only in the parent row.** Dues alone would turn it into daily dunning. Students never see money.
- **Separate parent and student summary rows.** This avoids filtering inside one body, and each row's `contains_money` is truthful.
- **Quiet hours defer the push, not the in-app row.** Nothing is lost; the family just isn't woken.
- **Mute preferences are per family device and apply to push only.** The mother and father may want different alerts. The in-app history stays complete.
- **Staff alerts are notification rows with a permission, read over REST with a per-membership seen watermark.** They are not feed entities: alerts only matter online, and this keeps the sync feed free of per-user state.
- **Seen marks are a monotonic timestamp watermark, not per-item flags.** One write per open. A row whose transaction commits after a later-stamped row may appear already seen (a rare race, accepted).
- **FCM HTTP v1 with the OAuth JWT signed by the existing `jsonwebtoken`.** No `firebase-admin` dependency; Badawy's proven classification of UNREGISTERED/404 as dead is kept.
- **Resend as the email provider behind `EmailSender`.** It has a free tier (3,000/month) and a single HTTP call, and is swappable. `log` is the dev default.
- **The reset email is sent after the response, the request always returns 202, and the token lives only in the URL fragment.** This closes timing and response enumeration and keeps tokens out of logs.
- **Password reset revokes all sessions and push devices of the user.** A reset usually means the account may be compromised.
- **`sync_commands` retention is 90 days with no cut-off on old `clientTs`.**
  - Refusing old commands could lose offline payments (anti-goal).
  - After pruning, money stays idempotent (event id = command id) and natural keys converge. Only old patch resends can reapply, which the protocol doc forbids.
- **Prune functions are `SECURITY DEFINER` with floors inside, and the app role has no DELETE.** An injection or bug cannot erase recent idempotency records or notifications.
- **Notifications are kept 180 days.** That covers a school term for the family history.
- **Exam-result notifications hook the 2c visibility transition, not audits.**
  - `ExamResults` calls registered listeners inside the command transaction when `family_visible` turns true, or when a visible grade changes. The registration pattern keeps `ExamsModule` free of a `NotificationsModule` import, so there is no module cycle.
  - Announcement dedupe compares against the last announced grade, because `exam_results` has no version column.
  - The summary's exam lines come from `ExamFamilyReads.visibleOnDay`, so 2c R1's single family gate holds.
- **Migrations are numbered 0028–0030**, following `0027_exam_lan_secrets.sql`.
