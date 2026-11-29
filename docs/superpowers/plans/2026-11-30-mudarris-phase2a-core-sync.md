# Mudarris Phase 2a — Core Schema + Command Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The non-money core domain on the API — teacher profile and billing rules, teacher links, groups, extended students, attendance, homework, lessons, pending registrations (with a public abuse-guarded submit) — written only through an idempotent `POST /sync/commands` batch endpoint and read through a gap-free per-tenant change feed with a WebSocket "pull now" nudge.

**Architecture:** Builds on Phase 1 (`apps/api`, branch `main` at `be04f4a`). Every synced table gets an `AFTER` row trigger (`record_sync_change`) that, in the writing transaction, bumps the tenant's counter row in `tenant_sync_state` and upserts one compacted entry per entity in `sync_changes`. Because the counter row stays locked until commit, per-tenant sequence numbers become visible strictly in order, so the cursor can never skip a row written by a concurrent transaction. Commands run sequentially inside one transaction per batch, one `SAVEPOINT` per command, after the tenant counter row is locked first (no deadlocks). Results are stored in `sync_commands` keyed by `(tenant_id, command_id)`, so a replay is a no-op that returns the stored result. Command handlers and feed serializers are small per-module providers collected by `SyncModule`.

**Tech Stack:** Phase 1 stack (Node 22, pnpm 10, NestJS 11, Kysely + `pg`, Postgres 17, Redis 7, zod 4, Jest + supertest on real Postgres) plus `@nestjs/websockets` + `@nestjs/platform-ws` (`ws`), Redis pub/sub (second ioredis connection), `uuid` v5 for natural-key ids.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md` (§3.2 data model, §3.4 registration, §4.3 tenancy, §4.4 permissions, §5 sync, §6, §7 configuration). Roadmap Phase 2 row: `docs/superpowers/plans/2026-11-29-mudarris-roadmap.md`. Phase 1 rulings R1–R21: `docs/decisions/phase1-rulings.md`. Port reference (read-only): `~/Projects/DM` branch `feat/exam-integrity` — `docs/SYNC_ARCHITECTURE.md`, `packages/shared_models/lib/src/enums/`, `apps/tutoring_app/lib/core/database/migrations/`, `supabase/migrations/2026041700*_pending_registrations.sql`, `*_spam_guard.sql`, `*_teacher_links.sql`.

## Global Constraints

Inherited from Phase 1 (unchanged): no secret reaches a client; every tenant-owned table has `tenant_id uuid NOT NULL`, RLS `ENABLE` + `FORCE`, policy `tenant_isolation` on `nullif(current_setting('app.tenant_id', true), '')::uuid` (USING and WITH CHECK, R2/R12); API connects as `mudarris_app` (NOSUPERUSER NOBYPASSRLS, startup assertion R14); migrations run as the migrating owner role; all API-generated ids uuid v7 (`newId()`); error shape `{error:{code,message}}`; cross-tenant or missing entity → `404 not_found` (never 403); English snake_case codes; guards global and fail closed (R17); permissions read from the DB per request (R18); audit in the same transaction as the change (R6).

Added in 2a:
- **New tenant tables** each: `tenant_id uuid NOT NULL REFERENCES tenants(id)`; `UNIQUE (tenant_id, id)`; every FK to another tenant table is composite `(tenant_id, x_id) → parent(tenant_id, id)` (R13); `SELECT public.enable_tenant_rls('<table>')` instead of hand-written policy SQL; explicit grants added to `APP_GRANTS` in `test/db/migrate.e2e-spec.ts`; synced tables also `SELECT public.enable_change_feed('<table>', '<id column>')`. The catalog tests (RLS, composite FKs, grant allow-list, change-feed trigger presence) must pass unchanged in spirit.
- Migrations continue the sequence: `0006_tenant_helpers.sql` … `0013_pending_registrations.sql`. Never edit 0001–0005.
- **Server time only:** `updated_at timestamptz NOT NULL DEFAULT now()` on every synced table, stamped by the `touch_updated_at` trigger only when the row actually changed. No client timestamp is ever compared with a server timestamp. `client_ts` is stored, not used for ordering in 2a (2b uses it for money).
- **Sequence:** `bigint`, per tenant, gapless and commit-ordered (Task 2 algorithm). JSON number (safe below 2^53). Cursor = server seq, never a device clock.
- **Money:** `numeric(12,2)`, JSON as decimal strings matching `^\d{1,10}(\.\d{1,2})?$` (e.g. `"250.00"`); never JS floats in arithmetic.
- **Dates:** session dates are Postgres `date`, JSON `YYYY-MM-DD`, meaning the calendar day in the tenant timezone (default `Africa/Cairo`). Timestamps ISO-8601 UTC.
- **Egypt defaults (from Badawy shared_models):** stages `primary | preparatory | secondary`; grade keys `1st_primary … 6th_primary`, `1st_preparatory … 3rd_preparatory`, `1st_secondary … 3rd_secondary` (12 keys; a grade key must end in `_<stage>`); terms `term1 | term2`; attendance `present | absent | late`; homework `not_submitted | done | not_done | late`; group status `active | archived | deleted`; student status `active | inactive | suspended`; discount type `none | sibling | free | custom`; currency `EGP` only.
- **Phones:** stored canonical `^01[0125][0-9]{8}$`; input accepts spaces/dashes, Arabic-Indic and Persian digits, `+20`/`0020`/`20` prefixes; anything else → `validation_failed`.
- **Commands:** `POST /sync/commands`, 1–100 commands per batch, body ≤ 512 KB; processed in array order; per-command status `applied | rejected | retry`; replay of a stored `command_id` returns the stored result with `replayed: true` and writes nothing; same `command_id` with a different `{type,payload}` hash → `rejected` `command_id_reused`. Rejection codes: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`, `already_exists`, `unknown_command`, `command_id_reused`. Rejections are stored (replay returns them); `retry` results are never stored.
- **Feed:** `GET /sync/changes?after=<seq>&limit=<n>`, default limit 500, max 1000; entity names are table names; tombstones are `op:'delete'` with `data:null`; one compacted entry per entity (latest seq); tombstones kept indefinitely in 2a.
- **WebSocket:** path `/sync/ws`, first client frame must be `{"type":"auth","token":"<staff access token>"}` within 5 s; server frames `{"type":"hello","seq":N}` and `{"type":"changes","seq":N}`; close code `4401` on bad/missing/expired token (closed at token `exp`). Data never travels over the socket.
- **Public registration limits:** 5 submissions / 10 min per IP (all tenants), 60 / hour per tenant, ≤ 5 waiting registrations per parent phone per tenant, form token minimum fill time 4 s and maximum age 2 h, honeypot field `website` must be empty. Rejected-as-bot submissions get the same `202 {status:'received'}` as real ones. Turnstile only when `TURNSTILE_ENABLED=true` (then `TURNSTILE_SECRET` required).
- New env vars (in `apps/api/.env.example` and `deploy/.env.example`): `FORM_TOKEN_SECRET` (≥ 32 chars, required), `TURNSTILE_ENABLED` (default `false`), `TURNSTILE_SECRET` (required iff enabled).

## Review Focus

1. **Two devices mark the same attendance offline:** two `attendance.mark` commands with different `command_id`s for the same (student, group, date), statuses `present` then `late`, converge on one row whose id is the natural-key id, status `late` (last arrival), and the feed has exactly one `attendance` entry for it. Test in Task 8.
2. **Replayed batch after a client timeout:** resending the identical batch returns identical results with `replayed:true`, adds no rows, no `sync_changes` entries and no seq; two identical batches sent concurrently produce one application. Test in Task 4.
3. **Command naming another tenant's entity:** tenant A's `student.patch` / `attendance.mark` with B's student id → per-command `rejected` `not_found`, byte-identical to the result for a random uuid; B's row and B's seq are unchanged. Test in Task 7 (patch) and Task 8 (attendance).
4. **Feed never skips a concurrently committing row (the "seq allocated before commit" gap):** while transaction T1 holds seq 1 uncommitted, T2's write blocks instead of taking seq 2 and committing first; a feed read during that window returns nothing and `next:0`; after both commit the feed returns seqs `[1,2]`; an aborted T1 leaves no gap (T2 gets seq 1). Test in Task 2 (DB level) and Task 3 (through the endpoint).
5. **Field patches from two devices on different fields both survive:** device A `student.patch {phone}` and device B (stale, sent later) `student.patch {discountType, discountValue}` → final row has A's phone and B's discount; a patch that changes nothing bumps no seq. Test in Task 7.

---

### Task 1: Tenant table helpers and catalog-driven test support

**Files:**
- Create: `apps/api/migrations/0006_tenant_helpers.sql`
- Modify: `apps/api/test/support/db.ts` (catalog-driven `truncate()`), `apps/api/src/tenancy/with-tenant.ts` (isolation option)
- Create: `apps/api/test/support/sync.ts` (shared helpers: `signupTeacher`, `cmd`, `postCommands` — filled in as tasks need them)
- Test: `apps/api/test/db/tenant-helpers.e2e-spec.ts`

**Interfaces:**
- SQL `public.enable_tenant_rls(p_table regclass) RETURNS void` — plpgsql, `ENABLE` + `FORCE ROW LEVEL SECURITY`, `CREATE POLICY tenant_isolation` with the exact Phase 1 USING/WITH CHECK expression. `REVOKE ALL … FROM PUBLIC`; never granted to `mudarris_app`.
- SQL `public.touch_updated_at() RETURNS trigger` — `IF NEW IS DISTINCT FROM OLD THEN NEW.updated_at := now(); END IF; RETURN NEW;` (BEFORE UPDATE).
- `withTenant<T>(db: Kysely<DB>, tenantId: string, fn: (trx: Transaction<DB>) => Promise<T>, opts?: { isolation?: 'read committed' | 'repeatable read' }): Promise<T>` (backward compatible).
- `TestDb.truncate()` truncates every `public` table except `schema_migrations` (`restart identity cascade`), read from `pg_tables`.
- `test/support/sync.ts`: `signupTeacher(app: INestApplication, email: string): Promise<{ accessToken: string; tenantId: string; userId: string }>`.

- [ ] **Step 1: Write the failing tests** (`tenant-helpers.e2e-spec.ts`): as owner, `create table scratch_t(id uuid primary key, tenant_id uuid not null)`, `select enable_tenant_rls('scratch_t')` → `pg_class.relrowsecurity = relforcerowsecurity = true` and `pg_policies` has `policyname='tenant_isolation'` whose `qual` and `with_check` both contain `app.tenant_id`; `has_function_privilege('mudarris_app','enable_tenant_rls(regclass)','EXECUTE') = false`; `touch_updated_at` leaves `updated_at` unchanged on `update scratch2 set v = v` and changes it on `set v = v + 1` (separate statements in separate transactions); `withTenant(db, A, fn, {isolation:'repeatable read'})` → `show transaction_isolation` inside returns `repeatable read`; `truncate()` empties a table not in the old hard-coded list.
- [ ] **Step 2:** Run `pnpm -C apps/api test:e2e -- tenant-helpers` → FAIL.
- [ ] **Step 3:** Implement the migration, the `withTenant` option (Kysely `.transaction().setIsolationLevel()`), catalog truncate, and `signupTeacher`.
- [ ] **Step 4:** Run the full e2e suite → PASS (Phase 1 suites still green). Commit `feat(db): enable_tenant_rls + touch_updated_at helpers, catalog truncate`.

### Task 2: Change-feed core (sequence, compacted log, trigger, write lock)

**Files:**
- Create: `apps/api/migrations/0007_change_feed.sql`
- Create: `apps/api/src/sync/sync-writer.ts`, `apps/api/src/sync/sync.module.ts`, `apps/api/src/sync/sync-notifier.ts`
- Modify: `apps/api/src/db/schema.ts`, `apps/api/test/db/migrate.e2e-spec.ts` (grants + new catalog test)
- Test: `apps/api/test/sync/change-feed-core.e2e-spec.ts`

**Interfaces:**
- DDL: `tenant_sync_state(tenant_id uuid PRIMARY KEY REFERENCES tenants(id), last_seq bigint NOT NULL DEFAULT 0)`; `sync_changes(tenant_id uuid NOT NULL REFERENCES tenants(id), seq bigint NOT NULL, entity text NOT NULL, entity_id uuid NOT NULL, op text NOT NULL CHECK (op IN ('upsert','delete')), PRIMARY KEY (tenant_id, seq), UNIQUE (tenant_id, entity, entity_id))`. Both through `enable_tenant_rls`. Grants: `tenant_sync_state` SELECT, INSERT, UPDATE; `sync_changes` SELECT, INSERT, UPDATE.
- SQL `public.record_sync_change() RETURNS trigger` (AFTER INSERT OR UPDATE OR DELETE, FOR EACH ROW, `TG_ARGV[0]` = id column), and `public.enable_change_feed(p_table regclass, p_id_column text DEFAULT 'id') RETURNS void` which creates trigger `sync_change_feed` plus `touch_updated_at` trigger `sync_touch_updated_at` when the table has `updated_at`. Owner-only like `enable_tenant_rls`.
- 0007 also: `ALTER TABLE students ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now()`; `SELECT enable_change_feed('students')`.
- `lockTenantSeq(trx: Transaction<DB>, tenantId: string): Promise<number>` and `SyncWriter.run<T>(tenantId: string, fn: (trx: Transaction<DB>) => Promise<T>): Promise<{ result: T; seq: number }>` — `withTenant` + `lockTenantSeq` as the first statement; after commit, if `seq` advanced, calls `SyncNotifier.changed(tenantId, seq)`.
- `SYNC_NOTIFIER` token, `interface SyncNotifier { changed(tenantId: string, seq: number): void }` — `NoopSyncNotifier` bound here; Task 10 binds Redis.
- Rule (write it in `sync-writer.ts` doc comment): any transaction that may write two or more synced rows must go through `SyncWriter.run`.

**Algorithm (not determined by the tests — implement exactly):**
```sql
-- record_sync_change(), body:
IF TG_OP = 'UPDATE' AND NEW IS NOT DISTINCT FROM OLD THEN RETURN NULL; END IF;
IF TG_OP = 'DELETE' THEN v_row := to_jsonb(OLD); ELSE v_row := to_jsonb(NEW); END IF;
v_tenant := (v_row->>'tenant_id')::uuid;
INSERT INTO public.tenant_sync_state AS s (tenant_id, last_seq) VALUES (v_tenant, 1)
  ON CONFLICT (tenant_id) DO UPDATE SET last_seq = s.last_seq + 1
  RETURNING last_seq INTO v_seq;              -- row lock held until COMMIT/ROLLBACK
INSERT INTO public.sync_changes AS c (tenant_id, seq, entity, entity_id, op)
  VALUES (v_tenant, v_seq, TG_TABLE_NAME, (v_row->>TG_ARGV[0])::uuid,
          CASE WHEN TG_OP = 'DELETE' THEN 'delete' ELSE 'upsert' END)
  ON CONFLICT (tenant_id, entity, entity_id) DO UPDATE SET seq = EXCLUDED.seq, op = EXCLUDED.op;
RETURN NULL;
```
```sql
-- lockTenantSeq: take the counter lock before touching any entity row (prevents
-- deadlocks between transactions that update the same rows in different orders)
INSERT INTO tenant_sync_state AS s (tenant_id, last_seq) VALUES ($1, 0)
ON CONFLICT (tenant_id) DO UPDATE SET last_seq = s.last_seq RETURNING last_seq;
```
Why no gaps: a second writer of the same tenant blocks on the counter row until the first commits (then reads its incremented value) or rolls back (then reuses the number). So a snapshot that reads `last_seq = N` contains every change with seq ≤ N and none above. That is what Task 3 relies on for `next`.

- [ ] **Step 1: Write the failing tests** (`change-feed-core.e2e-spec.ts`, app-role connections with `set_config`):
  - insert student → `sync_changes` = `[{seq:1, entity:'students', op:'upsert'}]`, `tenant_sync_state.last_seq = 1`; update name → same single row now `seq:2`; `update students set name = name` → still `seq:2`, `last_seq = 2`; delete → `{seq:3, op:'delete'}`.
  - tenant B's first write gets seq 1 (per-tenant counters); A's app connection cannot see B's `sync_changes` rows.
  - **Review Focus 4:** client1 `begin`, insert student (holds seq 1); client2 `begin`, insert student → promise still pending after 300 ms and `pg_locks` shows client2 waiting (`granted = false`); a third connection reading `sync_changes` for A sees `[]` and `last_seq` absent/0; client1 `commit`; client2 completes and commits → seqs `[1,2]`, contiguous. Variant: client1 `rollback` → client2's row has seq 1.
  - `SyncWriter.run` with two transactions updating students s1,s2 and s2,s1 concurrently → both resolve (no `40P01`), final `last_seq` = initial + 4.
  - catalog test added to `migrate.e2e-spec.ts`: every table with `tenant_id` that is not in `NOT_SYNCED = ['memberships','access_codes','family_devices','audit_log','tenant_sync_state','sync_changes','sync_commands']` has a trigger named `sync_change_feed`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement migration 0007, `schema.ts` types (`seq` read as `string` from pg → convert with `Number()` at the service edge), `SyncWriter`, `SyncModule` (exports `SyncWriter`, `SYNC_NOTIFIER`).
- [ ] **Step 4:** Run → PASS. Commit `feat(sync): per-tenant commit-ordered change log with feed triggers`.

### Task 3: Change feed endpoint

**Files:**
- Create: `apps/api/src/sync/feed.registry.ts`, `apps/api/src/sync/changes.controller.ts`, `apps/api/src/sync/changes.service.ts`
- Modify: `apps/api/src/students/students.module.ts` (register the `students` feed entity), `apps/api/src/app.module.ts` (import `SyncModule`)
- Test: `apps/api/test/sync/changes.e2e-spec.ts`

**Interfaces:**
- `FEED_ENTITIES` multi-provider token; `interface FeedEntity { entity: string; permission: Permission | null; load(trx: Transaction<DB>, ids: string[]): Promise<Map<string, object>> }` (`load` returns the same camelCase view the REST read returns).
- `GET /sync/changes?after=<int ≥ 0>&limit=<1..1000, default 500>` (`@AuthenticatedOnly`) → `200 { changes: Array<{ seq: number; entity: string; id: string; op: 'upsert' | 'delete'; data: object | null }>; next: number; hasMore: boolean; permsKey: string }`. Bad query → `400 validation_failed`; `after > head` → `409 cursor_ahead` (client resets to 0).
- `permsKey` = first 16 hex chars of `sha256(role + ':' + sorted perms joined by ',')`; client resets its cursor to 0 when it changes (permission grants reveal entity types it skipped).
- Algorithm (inside `withTenant(…, {isolation:'repeatable read'})`): `head` = `last_seq` (0 if no row); rows = `sync_changes where seq > after and entity = any(<entities the caller may view>) order by seq limit limit+1`; `hasMore = rows.length > limit`; `next = hasMore ? last returned seq : head`; hydrate upserts per entity via `FeedEntity.load`; an upsert that does not hydrate is a bug → throw (500).

- [ ] **Step 1: Write the failing tests:** create 3 students via `POST /students` → `GET /sync/changes?after=0` returns 3 `students` upserts with `data.name` and seqs ascending, `next = 3`, `hasMore:false`; `limit=2` → 2 changes, `hasMore:true`, `next=2`, then `after=2` → 1 change, `next=3`; updating the first student moves it to the end (compaction: still 3 entries); tenant B's feed is empty with `next:0`; `after=99` → 409 `cursor_ahead`; `after=-1` and `limit=1001` → 400; a staff member without `view_students` gets `changes:[]` but `next=3` and a different `permsKey` than the owner; **Review Focus 4 (endpoint):** hold a raw app-role transaction that inserted a student uncommitted → `GET /sync/changes?after=3` returns `[]` with `next:3`, commit, then returns the new row with `next:4`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(sync): GET /sync/changes with permission-filtered hydration`.

### Task 4: Command endpoint engine

**Files:**
- Create: `apps/api/migrations/0008_sync_commands.sql`
- Create: `apps/api/src/sync/commands/command.types.ts`, `apps/api/src/sync/commands/commands.controller.ts`, `apps/api/src/sync/commands/commands.service.ts`, `apps/api/src/sync/commands/pg-errors.ts`
- Modify: `apps/api/src/students/students.service.ts` + new `apps/api/src/students/student.commands.ts` (first handler: `student.patch` limited to `name`; Task 7 extends), `apps/api/src/audit/audit.service.ts` (2a actions)
- Test: `apps/api/test/sync/commands.e2e-spec.ts`

**Interfaces:**
- DDL: `sync_commands(tenant_id uuid NOT NULL REFERENCES tenants(id), command_id uuid NOT NULL, type text NOT NULL, payload_hash bytea NOT NULL, actor_id uuid NOT NULL, client_ts timestamptz NOT NULL, received_at timestamptz NOT NULL DEFAULT now(), status text NOT NULL CHECK (status IN ('applied','rejected')), result jsonb NOT NULL, PRIMARY KEY (tenant_id, command_id))`; `enable_tenant_rls`; grants SELECT, INSERT. Not synced.
- `POST /sync/commands` (`@AuthenticatedOnly`; per-command permission inside) body `{ commands: Array<{ commandId: string (uuid); type: string; payload: unknown; clientTs: string (ISO) }> }` (1..100) → `200 { results: CommandResult[]; seq: number }`; malformed envelope → `400 validation_failed`.
- `type CommandResult = { commandId: string; status: 'applied' | 'rejected' | 'retry'; code?: string; message?: string; entityId?: string; data?: object; replayed?: true }`.
- `interface CommandHandler<P> { type: string; permission: Permission | null /* null = handler checks per payload, only entity.delete */; schema: z.ZodType<P>; apply(ctx: CommandContext, payload: P): Promise<{ entityId?: string; data?: object }> }`; `interface CommandContext { trx: Transaction<DB>; tenantId: string; actor: AccessClaims; commandId: string; clientTs: Date; audit: AuditService }`; `class CommandRejection extends Error { constructor(code: string, message?: string) }`; `COMMAND_HANDLERS` multi-provider token.
- Apply loop (`SyncWriter.run`, so the tenant lock comes first and serialises batches of one tenant): for each command — look up `(tenant_id, command_id)`: found + same `payload_hash` (sha256 of canonical JSON `{type,payload}`, keys sorted) → stored result + `replayed:true`; found + different hash → `rejected command_id_reused` (not stored). Else `SAVEPOINT c`; unknown type → `unknown_command`; zod fail → `validation_failed`; caller not owner and lacks a non-null `handler.permission` → `forbidden`; `apply`; `CommandRejection` or mapped pg error (`23503` → `not_found`, `23514`/`22P02` → `validation_failed`, `23505` → `already_exists`) → `ROLLBACK TO SAVEPOINT c`, store rejection; any other error → `ROLLBACK TO SAVEPOINT c`, this and every later command get `retry` (not stored), loop stops, earlier work commits.
- Audit actions added to `AUDIT_ACTIONS`: `student.deleted`, `group.deleted`, `lesson.deleted`, `settings.billing_rules_changed`, `settings.slug_changed`, `pending_registration.converted`, `pending_registration.dismissed`.
- `test/support/sync.ts`: `cmd(type: string, payload: object, opts?: { commandId?: string; clientTs?: string }): CommandInput`; `postCommands(app, token, commands: CommandInput[]): Promise<{ status: number; body: { results: CommandResult[]; seq: number } }>`.

- [ ] **Step 1: Write the failing tests:** `student.patch {id, fields:{name:'Omar Ali'}}` → `applied`, `entityId` = id, `GET /students/:id` name `Omar Ali`, response `seq` = feed head; unknown type `foo.bar` → `rejected unknown_command`; `fields:{}` → `validation_failed`; a cashier (preset lacks `edit_students`) → `forbidden`, row unchanged; batch `[bad, good]` → `[rejected, applied]` (savepoint isolation); a handler that throws a plain `Error` (test-only handler registered through `createTestApp(tdb, { providers: [...] })`) in position 2 of 3 → results `[applied, retry, retry]`, command 1 persisted, `sync_commands` has 1 row; 101 commands → 400; **Review Focus 2:** send batch X (2 commands), resend X → same `status`/`entityId` per command with `replayed:true`, `sync_changes`/`last_seq`/`sync_commands` counts unchanged; send X' = X's first command id with a different payload → `command_id_reused`; two identical new batches fired concurrently → exactly one has non-replayed results, final `last_seq` advanced once per command.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement (extend `createTestApp` opts with `providers?: Provider[]`). **Step 4:** Run → PASS. Commit `feat(sync): idempotent POST /sync/commands with per-command results`.

### Task 5: Teacher profile, billing rules, slug, teacher links

**Files:**
- Create: `apps/api/migrations/0009_teacher_profile.sql`
- Create: `apps/api/src/settings/{settings.module,profile.controller,profile.service,profile.commands,links.commands}.ts`, `apps/api/src/common/egypt.ts` (stage/grade/term enums + `canonicalEgyptPhone`)
- Modify: `apps/api/src/auth/auth.service.ts` (signup inserts the default profile in its existing `withTenant` block)
- Test: `apps/api/test/settings/profile.e2e-spec.ts`, `apps/api/src/common/egypt.spec.ts`

**Interfaces:**
- DDL `teacher_profiles` (feed id column `tenant_id`): `tenant_id uuid PRIMARY KEY REFERENCES tenants(id)`, `display_name text NOT NULL`, `honorific text NOT NULL DEFAULT 'ustaz' CHECK (honorific IN ('mister','ustaz','miss','ustaza'))`, `gender text NOT NULL DEFAULT 'male' CHECK (gender IN ('male','female'))` with `CHECK ((honorific IN ('mister','ustaz')) = (gender = 'male'))`, `subjects text[] NOT NULL DEFAULT '{}'`, `grades_taught text[] NOT NULL DEFAULT '{}' CHECK (grades_taught <@ ARRAY[<12 keys>])`, `timezone text NOT NULL DEFAULT 'Africa/Cairo'`, `currency text NOT NULL DEFAULT 'EGP' CHECK (currency = 'EGP')`, `contact_phone text`, `slogan text`, `bio text`, `registration_open boolean NOT NULL DEFAULT true`, `billing_mode text NOT NULL DEFAULT 'monthly' CHECK (billing_mode IN ('monthly','per_session'))`, `bill_day smallint NOT NULL DEFAULT 25 CHECK (bill_day BETWEEN 1 AND 28)`, `half_month_threshold smallint NOT NULL DEFAULT 15 CHECK (half_month_threshold BETWEEN 1 AND 28)`, `grace_days smallint NOT NULL DEFAULT 5 CHECK (grace_days BETWEEN 0 AND 27)`, `sibling_discount_percent numeric(5,2) NOT NULL DEFAULT 50 CHECK (sibling_discount_percent BETWEEN 0 AND 100)`, `exemption_reasons jsonb NOT NULL DEFAULT '[{"key":"father_deceased","label":"الأب متوفى"}]' CHECK (jsonb_typeof(exemption_reasons) = 'array')`, `updated_at`. Backfill one row per existing tenant (`display_name` from `tenants`). Grants SELECT, INSERT, UPDATE.
- DDL `teacher_links`: `id uuid`, `tenant_id`, `platform text NOT NULL CHECK (platform IN ('website','youtube','facebook','tiktok','instagram','telegram','x','whatsapp'))`, `url text NOT NULL CHECK (url ~* '^https://')`, `sort_order int NOT NULL DEFAULT 0`, `updated_at`, `PRIMARY KEY (id)`, `UNIQUE (tenant_id, id)`, `UNIQUE (tenant_id, platform)`. Grants CRUD.
- `GET /profile` (`@AuthenticatedOnly`) → `{displayName, honorific, gender, subjects, gradesTaught, timezone, currency, contactPhone, slogan, bio, registrationOpen, slug, billing:{mode, billDay, halfMonthThreshold, graceDays, siblingDiscountPercent:"50.00", exemptionReasons:[{key,label}]}, links:[{id, platform, url, sortOrder}]}`.
- `PUT /profile/slug {slug}` (`manage_settings`) → `200 {slug}`; slug `^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$`, not in `RESERVED_SLUGS` (`admin, api, app, www, login, signup, pricing, register, help, support, static, assets, _next, mudarris`), taken → `409 slug_taken`; audit `settings.slug_changed`. (Old-slug redirects: Phase 5.)
- Commands: `profile.patch {fields: Partial<profile fields incl. billing ones, camelCase>}` (`manage_settings`; timezone validated with `Intl.supportedValuesOf('timeZone')`; exemption keys `^[a-z0-9_]{1,32}$` unique; billing field change → audit `settings.billing_rules_changed` with before/after); `teacher_link.set {platform, url, sortOrder?}` (upsert on `(tenant_id, platform)`, keeps the id); `teacher_link.delete {platform}` (hard delete → tombstone). Both links commands `manage_settings`.
- Feed entities `teacher_profiles` (permission null) and `teacher_links` (null).
- `canonicalEgyptPhone(input: string): string | null`.

- [ ] **Step 1: Write the failing tests:** unit — `canonicalEgyptPhone('+20 101 234 5678') === '01012345678'`, `('٠١٠١٢٣٤٥٦٧٨') === '01012345678'`, `('0020-1012345678') === '01012345678'`, `('0131234567') === null`, `('01312345678') === null`. e2e — fresh signup `GET /profile` → `billing.billDay 25, halfMonthThreshold 15, graceDays 5, siblingDiscountPercent "50.00"`, `timezone 'Africa/Cairo'`, `currency 'EGP'`, `exemptionReasons[0].key 'father_deceased'`; `profile.patch {honorific:'miss', gender:'female', billDay:1}` applied and audited; `{billDay:29}` → `validation_failed`; `{honorific:'miss'}` alone (gender still male) → `validation_failed`; `{timezone:'Mars/Base'}` → `validation_failed`; `teacher_link.set` twice for `youtube` → one row, same id, url updated; `http://` url → `validation_failed`; `teacher_link.delete` → feed `op:'delete'` for that id; slug: `PUT /profile/slug {slug:'mr-ahmed'}` 200, second tenant same slug → 409 `slug_taken`, `'admin'` → 400 `validation_failed`; cashier `profile.patch` → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(settings): teacher profile, billing rules, slug, links`.

### Task 6: Groups and lessons

**Files:**
- Create: `apps/api/migrations/0010_groups_lessons.sql`
- Create: `apps/api/src/groups/{groups.module,groups.controller,groups.service,group.commands}.ts`, `apps/api/src/lessons/{lessons.module,lesson.commands}.ts`, `apps/api/src/sync/commands/entity-delete.command.ts`
- Test: `apps/api/test/groups/groups.e2e-spec.ts`, `apps/api/test/lessons/lessons.e2e-spec.ts`

**Interfaces:**
- DDL `groups`: `id, tenant_id, name text NOT NULL, subject text NOT NULL, stage text NOT NULL CHECK (stage IN (…)), grade_year text NOT NULL CHECK (grade_year IN (<12 keys>) AND grade_year LIKE '%\_' || stage), schedule jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(schedule)='array'), max_students int NOT NULL DEFAULT 30 CHECK (max_students > 0), billing_mode text NOT NULL DEFAULT 'monthly' CHECK (… 'monthly','per_session'), price_per_month numeric(12,2) NOT NULL DEFAULT 0 CHECK (>= 0), price_per_session numeric(12,2) NOT NULL DEFAULT 0 CHECK (>= 0), is_online boolean NOT NULL DEFAULT false, color text CHECK (color ~ '^#[0-9A-F]{6}$'), sort_order int NOT NULL DEFAULT 0, status text NOT NULL DEFAULT 'active' CHECK (… 'active','archived','deleted'), created_at, updated_at, UNIQUE (tenant_id, id)`. Schedule item (zod): `{day: 'saturday'|'sunday'|'monday'|'tuesday'|'wednesday'|'thursday'|'friday', time: 'HH:MM' 24h, durationMinutes: 15..480, location?: string ≤ 100}`, ≤ 14 items.
- DDL `lessons`: `id, tenant_id, subject text NOT NULL, stage text NOT NULL, grade_year text, term text CHECK (term IN ('term1','term2')), name text NOT NULL, sort_order int NOT NULL DEFAULT 0, created_at, updated_at, UNIQUE (tenant_id, id)`, unique index `lessons_natural_key ON lessons (tenant_id, lower(subject), stage, coalesce(grade_year,''), coalesce(term,''), lower(name))`.
- Commands: `group.create {id (uuid from client), name, subject, stage, gradeYear, schedule?, maxStudents?, billingMode?, pricePerMonth?, pricePerSession?, isOnline?, color?, sortOrder?}` and `group.patch {id, fields}` (`edit_groups`); `lesson.create {id, subject, stage, gradeYear?, term?, name, sortOrder?}` — if the natural key already exists the result is `applied` with `entityId` = the existing id (client re-keys), `lesson.patch {id, fields}` (`create_exams`); `entity.delete {entity: 'group'|'lesson'|'student', id}` — group → `status='deleted'` (`edit_groups`, audit `group.deleted`), lesson → hard delete (`create_exams`, audit `lesson.deleted`), student handled in Task 7 (`delete_students`). The delete handler declares `permission: null` and checks the entity-specific permission itself (`CommandRejection('forbidden')`).
- `GET /groups` (`view_groups`) → array of group views excluding `status='deleted'`, ordered `sort_order, name`. Feed entities `groups` (`view_groups`), `lessons` (`view_exams`).
- Create with an id that already exists in this tenant → `already_exists`; patch on a `deleted` group → `entity_deleted`.

- [ ] **Step 1: Write the failing tests:** `group.create` with `pricePerMonth:"250"` → `GET /groups` shows `pricePerMonth:"250.00"`, `color:null`, `status:'active'`; `gradeYear:'1st_secondary'` with `stage:'primary'` → `validation_failed`; `pricePerMonth:250.5` (number) → `validation_failed`; schedule `{day:'monday', time:'25:00'}` → `validation_failed`; re-create same id → `already_exists`; `group.patch {color:'#C9A45C'}` applied; `entity.delete group` → absent from `GET /groups`, feed still `upsert` with `status:'deleted'`, audit row `group.deleted`; patch after delete → `entity_deleted`; cashier `group.create` → `forbidden`; tenant B `group.patch` on A's group id → `not_found`; two `lesson.create` with different ids and names `'Algebra'` / `'algebra'` same scope → both `applied`, same `entityId`, one row; `entity.delete lesson` → feed `delete`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(groups): groups and lessons via commands`.

### Task 7: Students extended

**Files:**
- Create: `apps/api/migrations/0011_students_extended.sql`
- Modify: `apps/api/src/students/{students.service,students.controller,student.commands}.ts`
- Test: `apps/api/test/students/student-commands.e2e-spec.ts` (Phase 1 `students.e2e-spec.ts` stays green)

**Interfaces:**
- 0011 `ALTER TABLE students ADD`: `phone text CHECK (phone ~ '^01[0125][0-9]{8}$')`, `parent_name text`, `parent_phone text CHECK (same)`, `group_id uuid` + FK `(tenant_id, group_id) → groups(tenant_id, id)`, `discount_type text NOT NULL DEFAULT 'none' CHECK (… 'none','sibling','free','custom')`, `discount_value numeric(12,2) NOT NULL DEFAULT 0 CHECK (>= 0)`, `discount_is_percent boolean NOT NULL DEFAULT true` + `CHECK (NOT discount_is_percent OR discount_value <= 100)`, `exemption_reason text`, `family_id uuid`, `is_private boolean NOT NULL DEFAULT false`, `custom_monthly_fee numeric(12,2) CHECK (>= 0)`, `private_schedule jsonb`, `status text NOT NULL DEFAULT 'active' CHECK (… 'active','inactive','suspended')`, `notes text`, `join_date date`, `deleted_at timestamptz`; indexes `(tenant_id, group_id)`, `(tenant_id, family_id)`, `(tenant_id, parent_phone)`.
- `StudentsService.createInTrx(trx: Transaction<DB>, tenantId: string, input: StudentCreateInput): Promise<StudentView>` shared by `POST /students` (now via `SyncWriter.run`, server id + card code) and `student.create`.
- Commands (all through the Task 4 engine): `student.create {id, cardCode (8 Crockford chars, client-generated so the card works offline), name, phone?, parentName?, parentPhone?, groupId?, discountType?, discountValue?, discountIsPercent?, exemptionReason?, familyId?, isPrivate?, customMonthlyFee?, privateSchedule?, notes?, joinDate?, status?}` (`edit_students`) — creates both access codes; `cardCode` collision inside the tenant → server assigns a fresh code, result `applied` with `data:{cardCode}`; `joinDate` default = today in tenant timezone. `student.patch {id, fields}` (`edit_students`; any field above except `id`/`cardCode`); `entity.delete {entity:'student', id}` (`delete_students`) → `deleted_at = now()`, audit `student.deleted` with the before view.
- Validation rules: `discountType:'free'` requires `exemptionReason` ∈ profile `exemptionReasons[].key`; `groupId` must be a non-deleted group of the tenant (`not_found` otherwise); `isPrivate:false` clears nothing automatically; patch on a soft-deleted student → `entity_deleted`.
- Student view (REST and feed `students`, `view_students`): `{id, name, cardCode, phone, parentName, parentPhone, groupId, discountType, discountValue, discountIsPercent, exemptionReason, familyId, isPrivate, customMonthlyFee, privateSchedule, status, notes, joinDate, deletedAt, updatedAt}`. `GET /students` excludes deleted; the feed includes them (soft delete is an upsert with `deletedAt`).

- [ ] **Step 1: Write the failing tests:** `student.create` with `parentPhone:'+20 101 234 5678'` → view `parentPhone:'01012345678'`, `discountType:'none'`, `joinDate` = today (Cairo); `cardCode` already used by another student → `applied`, `data.cardCode` differs from the sent one and the access codes exist; `discountType:'free'` without reason → `validation_failed`, with `'father_deceased'` → applied; `groupId` of a deleted group → `not_found`; **Review Focus 5:** create, then device A `student.patch {phone:'01012345678'}`, then device B `student.patch {discountType:'custom', discountValue:'100.00', discountIsPercent:false}` → final view has both; repeating A's patch with a new command id → `applied` and `last_seq` unchanged; **Review Focus 3:** tenant A `student.patch {id: <B's student>, fields:{name:'x'}}` → `{status:'rejected', code:'not_found'}` and `JSON.stringify(result minus commandId)` equals the result for `randomUUID()`; B's name and B's `last_seq` unchanged; `entity.delete student` by an assistant without `delete_students` → `forbidden`; by owner → `GET /students` excludes it, feed upsert has `deletedAt` non-null, audit `student.deleted`; patch afterwards → `entity_deleted`; Phase 1 `POST /students` still returns `{id, name, cardCode}` and appears in the feed.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(students): full student record via commands, soft delete`.

### Task 8: Attendance and homework (natural keys)

**Files:**
- Create: `apps/api/migrations/0012_attendance_homework.sql`
- Create: `apps/api/src/sessions/{sessions.module,session-ids,attendance.commands,homework.commands}.ts`
- Test: `apps/api/test/sessions/sessions.e2e-spec.ts`, `apps/api/src/sessions/session-ids.spec.ts`

**Interfaces:**
- DDL `attendance` and `homework` (same shape): `id uuid PRIMARY KEY, tenant_id, student_id uuid NOT NULL, group_id uuid NOT NULL, date date NOT NULL, status text NOT NULL CHECK (…), marked_by uuid NOT NULL REFERENCES staff_users(id), notes text, created_at, updated_at, UNIQUE (tenant_id, id), UNIQUE (tenant_id, student_id, group_id, date)`, FKs `(tenant_id, student_id) → students(tenant_id, id)`, `(tenant_id, group_id) → groups(tenant_id, id)`, index `(tenant_id, group_id, date)`. Grants CRUD; feed entities `attendance` (`view_attendance`), `homework` (`view_homework`).
- `sessionRowId(kind: 'attendance' | 'homework', studentId: string, groupId: string, date: string): string` = uuid v5 of `` `${kind}|${studentId}|${groupId}|${date}` `` in namespace `SESSION_ID_NAMESPACE = '6f1d7c1e-2a9b-4c55-9a51-3f0d6f2b8e10'` (Phase 3 ships the same function in Dart so the app knows the id offline).
- Commands: `attendance.mark {studentId, groupId, date, status, notes?}` (`mark_attendance`) → `INSERT … ON CONFLICT (tenant_id, student_id, group_id, date) DO UPDATE SET status, notes, marked_by`; `attendance.clear {studentId, groupId, date}` → delete (tombstone), clearing a non-existent mark is `applied` (idempotent); `homework.mark` / `homework.clear` same with `mark_homework`. `date` must be a real date ≤ tomorrow in tenant timezone. Accepted for soft-deleted students and inactive groups (offline work is never lost); unknown/cross-tenant student or group → `not_found` (checked with an RLS'd select first; composite FK is the backstop).

- [ ] **Step 1: Write the failing tests:** unit — `sessionRowId('attendance', s, g, '2026-12-01')` is stable across calls and differs for `'homework'`. e2e — **Review Focus 1:** two commands (different command ids, "two devices") `attendance.mark` same key `present` then `late` → one row, id = `sessionRowId(...)`, status `late`, feed has exactly one `attendance` entry; `attendance.clear` → feed `op:'delete'` for that id, second clear → `applied`; `date:'2026-02-30'` → `validation_failed`; date two days ahead → `validation_failed`; **Review Focus 3:** A marks attendance for B's student → `not_found`, no row in B, B's `last_seq` unchanged; mark for a soft-deleted student → `applied`; homework `not_submitted` accepted, `excused` → `validation_failed`; assistant with only `mark_homework` → `attendance.mark` `forbidden`, `homework.mark` applied.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(sessions): attendance and homework keyed by (student, group, date)`.

### Task 9: Pending registrations (public submit + abuse guards)

**Files:**
- Create: `apps/api/migrations/0013_pending_registrations.sql`
- Create: `apps/api/src/registrations/{registrations.module,public-registration.controller,registrations.service,registration.commands,form-token,turnstile}.ts`
- Modify: `apps/api/src/config/env.ts`, `apps/api/.env.example`, `deploy/.env.example`
- Test: `apps/api/test/registrations/registrations.e2e-spec.ts`, `apps/api/src/registrations/form-token.spec.ts`

**Interfaces:**
- DDL `pending_registrations`: `id, tenant_id, name text NOT NULL CHECK (char_length(name) BETWEEN 5 AND 80), name_norm text NOT NULL, grade_year text NOT NULL CHECK (IN <12 keys>), phone text CHECK (canonical), parent_phone text NOT NULL CHECK (canonical), area_name text NOT NULL CHECK (char_length(area_name) BETWEEN 2 AND 60), exemption_reason text, submitted_at timestamptz NOT NULL DEFAULT now(), updated_at, UNIQUE (tenant_id, id), UNIQUE (tenant_id, parent_phone, name_norm)`. Grants SELECT, INSERT, UPDATE, DELETE; feed entity `pending_registrations` (`view_students`).
- `GET /public/t/:slug/registration-form` (`@Public`) → `200 {formToken, gradeYears: string[] (profile gradesTaught, or all 12 when empty), exemptionReasons:[{key,label}], turnstileSiteKeyRequired: boolean}`; unknown slug or `registration_open=false` → `404 not_found`.
- `formToken` = `base64url(issuedAtMs + '.' + tenantId) + '.' + base64url(HMAC-SHA256(FORM_TOKEN_SECRET, payload))`; `verifyFormToken(token, tenantId, now): 'ok' | 'too_fast' | 'expired' | 'invalid'` (min 4 s, max 2 h).
- `POST /public/t/:slug/registrations` (`@Public`) body `{name, gradeYear, phone?, parentPhone, areaName, exemptionReason?, formToken, website?, turnstileToken?}` → `202 {status:'received'}` for: success, duplicate (same tenant + parent phone + normalised name), honeypot filled, `too_fast`. `400 validation_failed` for malformed fields or `invalid`/`expired` token; `429 rate_limited` past 5/10 min per IP or 60/h per tenant (counted in Redis via `RateLimiter.hit`, keys `reg:ip:<ip>` and `reg:t:<tenantId>`); `422 too_many_pending` when the parent phone already has 5 waiting rows in this tenant; `403 captcha_failed` when Turnstile is enabled and fails. Name normalised (trim, collapse spaces, lowercase for `name_norm`); `submitted_at` always server time. Insert via `SyncWriter.run` (feed + nudge).
- `interface TurnstileVerifier { verify(token: string, ip: string): Promise<boolean> }`, token `TURNSTILE_VERIFIER`; default implementation POSTs to `https://challenges.cloudflare.com/turnstile/v0/siteverify`; tests override the provider.
- Commands: `pending_registration.dismiss {id}` → delete (tombstone), audit; `pending_registration.convert {id, student: StudentCreateInput}` → `createInTrx` + delete the registration in the same savepoint, result `entityId` = new student id, audit `pending_registration.converted`. Both `edit_students`.

- [ ] **Step 1: Write the failing tests:** unit — form token verifies `ok` at +5 s, `too_fast` at +1 s, `expired` at +2 h 1 s, `invalid` for another tenant id or a flipped byte. e2e — happy path (token issued with a mocked clock 5 s earlier) → 202 and the row is visible in the teacher's feed with `parentPhone:'01012345678'`; same name with extra spaces/case → 202, still one row; honeypot `website:'x'` → 202, no row; token used after 1 s → 202, no row; 6th submission from one IP within 10 min (different names/phones, two tenants) → 429; 6th waiting child for one parent phone → 422 `too_many_pending`; unknown slug → 404; `registration_open=false` (via `profile.patch`) → 404 on both routes; with `TURNSTILE_ENABLED=true` and a verifier stub returning false → 403 `captcha_failed`, true → 202; no tenant B data is touched by A's slug; `pending_registration.convert` → new student exists with the registration's parent phone, the registration's feed entry becomes `delete`; `dismiss` by a cashier → `forbidden`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement (env: zod refine `TURNSTILE_SECRET` required when `TURNSTILE_ENABLED`). **Step 4:** Run → PASS. Commit `feat(registrations): public registration with rate limits, honeypot, fill time, Turnstile flag`.

### Task 10: WebSocket nudge

**Files:**
- Create: `apps/api/src/sync/ws/{sync.gateway,redis-sync-notifier}.ts`
- Modify: `apps/api/src/sync/sync.module.ts` (bind `SYNC_NOTIFIER` to `RedisSyncNotifier`), `apps/api/src/main.ts` + `apps/api/test/support/app.ts` (`app.useWebSocketAdapter(new WsAdapter(app))`), `apps/api/package.json` (`@nestjs/websockets`, `@nestjs/platform-ws`, `ws`, `@types/ws`)
- Test: `apps/api/test/sync/ws.e2e-spec.ts`

**Interfaces:**
- `RedisSyncNotifier implements SyncNotifier` — `changed(tenantId, seq)` → `PUBLISH sync:tenant:<tenantId> <seq>` (fire-and-forget, errors logged; the client also polls the feed on reconnect, so a lost nudge only delays).
- `SyncGateway` on path `/sync/ws`: per socket, a 5 s auth timer (`SYNC_WS_AUTH_TIMEOUT_MS` provider token, default 5000, overridable in tests); on `{"type":"auth","token"}` verify with `TokensService.verifyAccess` + the same membership/tenant check as `JwtGuard` (`auth_membership_for_user`, status active, tenant matches) → send `{"type":"hello","seq": <tenant last_seq>}`, subscribe the socket to its tenant channel (one Redis subscriber connection per process, in-memory fan-out map), schedule close `4401` at token `exp`. Any other first frame, bad token, or timeout → close `4401`. Inbound frames after auth are ignored.

- [ ] **Step 1: Write the failing tests** (`app.listen(0)`, `ws` client): auth with owner token → first frame `{type:'hello', seq:0}`; `student.create` via HTTP → socket receives `{type:'changes', seq:1}` within 2 s; tenant B's authenticated socket receives nothing within 500 ms; invalid token → close code 4401; no auth frame (timeout overridden to 200 ms) → 4401; a family device token as `token` → 4401; a disabled assistant's still-valid access token → 4401; a replayed batch (Review Focus 2) produces no `changes` frame.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(sync): per-tenant WebSocket nudge over Redis pub/sub`.

### Task 11: Sync protocol contract doc and drift guard

**Files:**
- Create: `docs/SYNC_PROTOCOL.md` (for Phase 3/4 implementers: command envelope, every command type with payload fields, permission and rejection codes; feed contract incl. `next`/`hasMore`/`cursor_ahead`/`permsKey` reset rules; natural-key ids incl. `sessionRowId` namespace; WebSocket frames and close codes; client outbox rules: send in order, stop at first `retry`, never regenerate a `command_id`)
- Test: `apps/api/test/sync/protocol-doc.e2e-spec.ts`

**Interfaces:**
- Consumes the `COMMAND_HANDLERS` and `FEED_ENTITIES` providers from the booted app.

- [ ] **Step 1: Write the failing test:** every registered command `type` appears in `docs/SYNC_PROTOCOL.md` as a heading `### \`<type>\``, and every feed entity name appears in its "Feed entities" table; the doc names no type that is not registered.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Write the doc. **Step 4:** Run full `pnpm -C apps/api lint typecheck test test:e2e` → PASS. Commit `docs(sync): command and change-feed protocol contract`.

---

## Phase 2a exit criteria
CI green; all Review Focus tests pass three runs in a row; catalog tests list every new table in `APP_GRANTS` and every synced table carries `sync_change_feed`; `docs/SYNC_PROTOCOL.md` matches the registered commands; staging smoke (`deploy/smoke.sh`) extended with one `student.create` command + `GET /sync/changes` returns `OK`.

## Later sub-plans (Phase 2)
- **2b Money:** invoices keyed (tenant, student, month), append-only payment events, `payment.record`/`payment.reopen` ordered by `client_ts`, overpayment credit + conflict, adjustment lines on fee/discount change, server monthly invoice job, billing calendar (months/percent).
- **2c Exams:** question bank, exams, results keyed (exam, student), essays + grading shares, object storage with tenant-prefixed signed URLs, LAN exam per-tenant HMAC secret.
- **2d Notifications & jobs:** notification outbox, FCM worker with retries/dead-token pruning, BullMQ, daily parent summary per tenant timezone, pending-registration alert, staff password reset email, `sync_commands` retention cleanup (90 days).
- **2e Family read endpoints:** what the Family app reads per access code (attendance, homework, payments for parent scope, exams, teacher profile/links/branding), amounts hidden for student scope.

## Decisions made in this plan
- Gap-free seq via a per-tenant counter row locked until commit — simplest provably ordered cursor; per-tenant serialisation is cheap for a solo teacher with ≤ 3 devices.
- Compacted `sync_changes` (one row per entity) instead of seq columns on every table — one indexed feed query, tombstones included, and a feed from 0 doubles as the initial load.
- Feed rows written by triggers, not service code — no write path (incl. Phase 1 `POST /students`) can forget to publish a change (Badawy lesson, SYNC_ARCHITECTURE §3.7).
- No-op updates bump no seq (`IS NOT DISTINCT FROM` guard + conditional `touch_updated_at`) — replays and repeated patches stay invisible to devices.
- Lock the tenant counter first in every multi-row write (`SyncWriter.run`) — removes the counter-vs-row deadlock.
- One transaction per batch with a savepoint per command; unexpected errors stop the batch with `retry` — keeps dependent commands (create → patch) from being rejected permanently by a transient fault.
- Rejections are stored and replay-stable; `retry` is not — a retried batch is deterministic, transient failures can be retried.
- `command_id` reuse with a different payload is rejected via a payload hash — catches client outbox bugs instead of silently returning the wrong result.
- Field patches are plain per-column `UPDATE`s in arrival order — gives last-arrival-wins per field without version vectors (spec §5).
- Attendance/homework ids are uuid v5 of (kind, student, group, date) plus a unique natural key — devices know the id offline and converge (Badawy §3.1).
- Lessons converge on their natural key and return the existing id — two devices typing the same lesson must not duplicate it.
- Card code generated by the client in `student.create`, server reassigns on collision — spec requires the card to work offline the moment the student is created.
- Feed filtered by view permission, with `permsKey` telling the client to resync from 0 — cashiers do not receive attendance/notes they cannot view.
- `after > head` → 409 `cursor_ahead` — a device restored from another server or a wiped DB resets instead of waiting forever.
- WebSocket auth by first frame, not query string — access tokens stay out of proxy logs; socket closed at token expiry so a disabled user cannot listen past 15 min.
- Redis pub/sub for nudges — works with more than one API process; a lost nudge only delays (feed is authoritative).
- Money as `numeric(12,2)` and JSON decimal strings — no float rounding before 2b builds invoices on it.
- Honorific limited to مستر/أستاذ/مس/أستاذة (`mister/ustaz/miss/ustaza`) with a gender consistency check — copy generation needs both and they must agree.
- Exemption reasons as `[{key,label}]` jsonb — students reference a stable key, the teacher can rename the label.
- `profile.display_name` separate from `tenants.display_name` (initialised equal) — public/copy name vs admin label.
- Teacher links https-only, platforms from Badawy's list — avoids mixed-content links on the public page.
- Group colour as `#RRGGBB` text, not Flutter ARGB int — readable by web and app alike.
- Phones Egypt-only canonical — Egyptian market, same rule as Badawy's registration guard.
- Students may have no group and no parent phone — private students and spec §3.2 ("parent phone is contact info only").
- Attendance/homework accepted for soft-deleted students — offline work is never lost (spec §5 spirit).
- Registration form token (HMAC, server-issued) for fill time — a client-sent timestamp is trivially forged.
- Bot-detected submissions answered 202 like real ones — doesn't teach bots which check they failed.
- Per-tenant registration limit 60/h, per-IP 5/10 min, ≤ 5 waiting per parent phone — spec asks for per-IP/per-tenant limits, no global brake.
- Plan limits and suspended-tenant command gating deferred to Phase 6 — plans don't exist yet; 2a accepts all commands.
- REST reads limited to `GET /profile`, `GET /groups`, `GET /students(/:id)` — the feed from 0 is the teacher app's initial load; these serve web/admin.
- Migrations renumbered 0006–0013 with one per task — keeps each reviewer gate's schema change self-contained.
