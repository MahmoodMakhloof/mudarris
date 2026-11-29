# Mudarris Phase 1 — Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new `mudarris` repo with a NestJS API that has staff accounts, tenants, assistants with server-enforced permissions, Postgres RLS tenant isolation, minimal students, family access codes with revocable device tokens, an audit log, CI, and a deployable Docker setup.

**Architecture:** pnpm monorepo; `apps/api` is NestJS 11 on Node 22 with Kysely over Postgres 17. Every tenant-scoped query runs inside `withTenant()`, which opens a transaction and sets `app.tenant_id`; RLS policies on every tenant table check it, and the API connects as a non-superuser role. Staff use JWT access tokens + rotating opaque refresh tokens; families use opaque device tokens redeemed from per-student access codes.

**Tech Stack:** Node 22 LTS, pnpm 9, NestJS 11, TypeScript strict, Kysely + `pg`, Postgres 17, Redis 7 (rate limiting), `argon2`, `@nestjs/jwt`, `@nestjs/throttler` with Redis storage, Jest + supertest against a real Postgres, Docker Compose, Caddy, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md` (§3.1 identities, §3.2 data model, §4 architecture, §4.3 tenancy, §4.4 permissions). Roadmap: `docs/superpowers/plans/2026-11-29-mudarris-roadmap.md`.

## Global Constraints

- New repo at `~/Projects/mudarris`, fresh git history. Nothing copied from Badawy in this phase except the permission list (Task 6).
- No secret ever reaches a client. All secrets come from env vars; `.env` files are gitignored; `.env.example` lists every var.
- Every tenant-owned table has `tenant_id uuid NOT NULL` and an RLS policy `tenant_id = current_setting('app.tenant_id')::uuid`; tables use `FORCE ROW LEVEL SECURITY`.
- API DB role `mudarris_app`: `NOSUPERUSER NOBYPASSRLS`. Migrations run as a separate owner role `mudarris_owner`.
- Passwords: argon2id (library defaults). Staff password min length 8.
- Access token: JWT HS256, 15 minutes, claims `{sub: userId, tid: tenantId, role, perms: string[]}`.
- Refresh token: 32 random bytes base64url, stored as sha256, 60-day expiry, rotated on every use; reuse of a rotated token revokes the whole token family.
- Family access codes: 12 chars Crockford base32 (60 bits), displayed `XXXX-XXXX-XXXX`, input normalised (uppercase, strip `-`/spaces, `I/L→1`, `O→0`). Stored as `HMAC-SHA256(CODE_PEPPER, code)` for lookup plus AES-256-GCM ciphertext (key `CODE_ENC_KEY`) so the teacher can re-display it.
- Family device token: 32 random bytes base64url, stored as sha256, no expiry, revoked by code rotation or explicit device revoke.
- Emails normalised: trim + lowercase, unique.
- All IDs uuid v7 generated in the API.
- Error shape: `{ error: { code: string, message: string } }`; cross-tenant or missing entity → 404 `not_found` (never 403, so existence doesn't leak).
- Arabic is the product language, but API error `code`s are English snake_case; clients translate.

## Review Focus

1. **Guessed ids across tenants:** teacher A calling `GET /students/<B's id>` gets 404, and A's list never contains B's rows, even if a repository forgets its `where tenant_id`. Test in Task 3 and Task 7.
2. **Refresh-token replay:** using a refresh token a second time after rotation revokes every token of that family, so the stolen and the legitimate session both end. Test in Task 4.
3. **Rotated access code:** after the teacher rotates a student's parent code, devices that redeemed the old one get 401 on their next call, and the old code no longer redeems. Test in Task 7.
4. **Code brute force:** more than 10 redeem attempts per IP per minute → 429, and failed attempts don't reveal whether a code exists in another tenant. Test in Task 7.
5. **Email variants:** signing up `Ahmed@Mail.com ` after `ahmed@mail.com` returns 409 `email_taken`; logging in with either form works. Test in Task 4.

---

### Task 1: Repo, API skeleton, local infra, CI

**Files:**
- Create: `package.json`, `pnpm-workspace.yaml`, `.gitignore`, `.editorconfig`, `.nvmrc` (`22`)
- Create: `apps/api/` via Nest CLI (`nest new api --package-manager pnpm --strict --skip-git`), then `apps/api/src/health/health.controller.ts`
- Create: `docker-compose.dev.yml` (postgres:17, redis:7), `apps/api/.env.example`
- Create: `apps/api/src/config/env.ts` (validated env, fails fast)
- Create: `.github/workflows/api.yml`
- Test: `apps/api/test/health.e2e-spec.ts`

**Interfaces:**
- Produces: `GET /health` → `200 {status:"ok", db:"ok"}`; `loadEnv(): Env` with keys `DATABASE_URL`, `DATABASE_OWNER_URL`, `REDIS_URL`, `JWT_SECRET`, `CODE_PEPPER`, `CODE_ENC_KEY`, `PORT`.

- [ ] **Step 1:** `git init ~/Projects/mudarris`, write root workspace files, generate `apps/api`.
- [ ] **Step 2: Write the failing test** `health.e2e-spec.ts`: `GET /health` expects status 200 and body `{status:'ok', db:'ok'}`.
- [ ] **Step 3:** Run `pnpm -C apps/api test:e2e` → FAIL (404).
- [ ] **Step 4:** Implement `loadEnv()` (zod schema; `CODE_ENC_KEY` must decode to 32 bytes) and `HealthController` (runs `select 1`).
- [ ] **Step 5:** `docker compose -f docker-compose.dev.yml up -d && pnpm -C apps/api test:e2e` → PASS.
- [ ] **Step 6:** CI workflow: services postgres:17 + redis:7, `pnpm install --frozen-lockfile`, `pnpm -C apps/api lint`, `pnpm -C apps/api test`, `pnpm -C apps/api test:e2e`.
- [ ] **Step 7:** Commit `chore: monorepo + api skeleton + CI`.

### Task 2: Database layer, roles, migrations

**Files:**
- Create: `apps/api/src/db/db.module.ts`, `apps/api/src/db/kysely.ts`, `apps/api/src/db/schema.ts` (Kysely `DB` interface)
- Create: `apps/api/migrations/0001_roles_and_core.sql`, `apps/api/src/db/migrate.ts` (applies `migrations/*.sql` in order as owner, records in `schema_migrations`)
- Create: `apps/api/test/support/db.ts` (create fresh test database per Jest worker, run migrations, truncate between tests)
- Test: `apps/api/test/db/migrate.e2e-spec.ts`

**Interfaces:**
- Produces: `DB` type; `Kysely<DB>` provider token `KYSELY` (connects as `mudarris_app`); `pnpm -C apps/api db:migrate`.
- Migration 0001 creates: roles `mudarris_owner`/`mudarris_app` (if not exist); tables
  - `tenants(id, slug citext unique null, display_name text, status text check in ('trial','active','past_due','suspended') default 'trial', created_at)`
  - `staff_users(id, email citext unique, password_hash, display_name, must_change_password bool default false, created_at)`
  - `memberships(id, tenant_id, user_id, role text check in ('owner','supervisor','cashier','assistant'), permissions text[] not null default '{}', status text default 'active', unique(tenant_id,user_id))`
  - `refresh_tokens(id, user_id, family_id uuid, token_hash bytea unique, expires_at, rotated_at null, revoked_at null, device_name text)`
  - `students(id, tenant_id, name text, card_code text, created_at, unique(tenant_id, card_code))`
  - `access_codes(id, tenant_id, student_id, scope text check in ('parent','student'), code_hmac bytea unique, code_enc bytea, active bool default true, created_at, rotated_at null)` with partial unique `(student_id, scope) where active`
  - `family_devices(id, tenant_id, access_code_id, token_hash bytea unique, device_name text, last_seen_at, revoked_at null)`
  - `audit_log(id, tenant_id null, actor_type text, actor_id uuid null, action text, entity text, entity_id uuid null, data jsonb, at timestamptz default now())`
- RLS enabled + forced with the tenant policy on `memberships`, `students`, `access_codes`, `family_devices`, `audit_log` (audit allows `tenant_id is null` rows only via owner role). `tenants`, `staff_users`, `refresh_tokens` are not tenant-scoped; the app role gets only the grants it needs.

- [ ] **Step 1: Write the failing test** `migrate.e2e-spec.ts`: after migrate, `select rolbypassrls, rolsuper from pg_roles where rolname='mudarris_app'` → `{false,false}`; every table in the RLS list has `relrowsecurity and relforcerowsecurity = true`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Write `0001_roles_and_core.sql`, `migrate.ts`, `kysely.ts`, `schema.ts`, `test/support/db.ts`.
- [ ] **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `feat(db): roles, core schema, RLS, migrator`.

### Task 3: Tenant context and isolation

**Files:**
- Create: `apps/api/src/tenancy/with-tenant.ts`, `apps/api/src/tenancy/tenant.decorator.ts`
- Test: `apps/api/test/tenancy/isolation.e2e-spec.ts`

**Interfaces:**
- Produces: `withTenant<T>(db: Kysely<DB>, tenantId: string, fn: (trx: Transaction<DB>) => Promise<T>): Promise<T>` — opens a transaction and runs `select set_config('app.tenant_id', $1, true)` first. `@TenantId()` param decorator reading `req.user.tid`.

- [ ] **Step 1: Write the failing tests:**
  - `rows of tenant B are invisible inside withTenant(A)`: insert one student in A and one in B (via owner connection); `withTenant(db, A, trx => trx.selectFrom('students').selectAll().execute())` returns exactly A's row — the query has **no** `where tenant_id`.
  - `query outside withTenant sees nothing`: `db.selectFrom('students')` (app role, no setting) → throws or returns `[]` (assert `[]`; policy uses `current_setting('app.tenant_id', true)`).
  - `insert with foreign tenant_id is rejected`: inside `withTenant(A)` inserting a student with `tenant_id=B` → rejects with RLS violation.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement `withTenant` and the decorator; adjust policy to `current_setting('app.tenant_id', true)` with `WITH CHECK` identical.
- [ ] **Step 4:** Run → PASS. Commit `feat(tenancy): withTenant + RLS isolation tests`.

### Task 4: Staff auth (sign-up, login, refresh, logout, change password)

**Files:**
- Create: `apps/api/src/auth/{auth.module,auth.controller,auth.service,passwords,tokens,jwt.guard}.ts`
- Test: `apps/api/test/auth/auth.e2e-spec.ts`

**Interfaces:**
- Produces:
  - `POST /auth/signup {email, password, displayName, teacherName}` → `201 {accessToken, refreshToken, user:{id,email,displayName}, tenant:{id,displayName}}`; creates tenant (status `trial`), user, owner membership with all permissions.
  - `POST /auth/login {email, password, deviceName}` → `200` same shape (+ `mustChangePassword`); wrong email or password → `401 invalid_credentials` (same response for both).
  - `POST /auth/refresh {refreshToken}` → `200 {accessToken, refreshToken}`; replayed rotated token → `401 token_reused` and whole family revoked.
  - `POST /auth/logout {refreshToken}` → `204`, revokes that family.
  - `POST /auth/change-password {currentPassword, newPassword}` (JWT) → `204`, clears `must_change_password`, revokes all the user's other refresh families.
  - `JwtGuard` sets `req.user = {sub, tid, role, perms}`. Requests from a user whose `must_change_password` is true get `403 must_change_password` on every route except change-password and logout.
  - `hashPassword(p): Promise<string>`, `verifyPassword(hash, p): Promise<boolean>`, `issueTokens(userId, tenantId, deviceName, familyId?)`.
- Login rate limit: 10/min per IP and 5/min per email (Redis throttler) → `429 rate_limited`.

- [ ] **Step 1: Write the failing tests:** signup happy path returns tokens and the owner membership has every permission of Task 6's list; `email variants` (Review Focus 5) → 409 `email_taken` and login with `AHMED@mail.com` works; wrong password and unknown email both → identical 401 body; refresh rotates (old token then fails); **refresh replay** (Review Focus 2): use R1 → get R2; use R1 again → 401 `token_reused`; then R2 → 401; 6th login attempt for the same email within a minute → 429.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement module. A user belongs to exactly one tenant in v1 (spec: solo teachers); login picks that membership.
- [ ] **Step 4:** Run → PASS. Commit `feat(auth): staff signup/login/refresh with rotation and reuse detection`.

### Task 5: Audit log

**Files:**
- Create: `apps/api/src/audit/{audit.module,audit.service}.ts`
- Test: `apps/api/test/audit/audit.e2e-spec.ts`

**Interfaces:**
- Produces: `AuditService.record(trx: Transaction<DB> | Kysely<DB>, e: {tenantId: string|null, actorType: 'staff'|'family'|'system'|'admin', actorId: string|null, action: string, entity: string, entityId?: string, data?: object}): Promise<void>`. Called in the same transaction as the change it describes.
- Actions recorded in this phase: `auth.signup`, `auth.login`, `auth.login_failed` (no tenant, email in data), `auth.token_reused`, `staff.created`, `staff.permissions_changed`, `staff.disabled`, `access_code.rotated`, `family_device.redeemed`, `family_device.revoked`.

- [ ] **Step 1: Write the failing test:** after signup + one failed login + one login, `audit_log` (read as owner) has `auth.signup`, `auth.login_failed`, `auth.login` in order, with `actor_id` = user id for the two successful ones.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement and call from AuthService. **Step 4:** Run → PASS. Commit `feat(audit): audit log service`.

### Task 6: Assistants and server-side permissions

**Files:**
- Create: `apps/api/src/permissions/{permission.enum,role-presets,require-permission.decorator,permission.guard}.ts`
- Create: `apps/api/src/staff/{staff.module,staff.controller,staff.service}.ts`
- Test: `apps/api/test/staff/staff.e2e-spec.ts`

**Interfaces:**
- `Permission` string enum copied from Badawy `packages/shared_models/lib/src/enums/permission.dart` (view_students, edit_students, delete_students, view_groups, edit_groups, view_invoices, edit_invoices, collect_payments, view_payments, view_exams, create_exams, run_exams, view_results, grade_exams, mark_attendance, view_attendance, mark_homework, view_homework, send_whatsapp, view_reports, manage_employees, manage_settings, manage_backup) plus `manage_access_codes`. Verify the exact names against that file when copying.
- `ROLE_PRESETS: Record<'supervisor'|'cashier'|'assistant', Permission[]>` copied from Badawy `employee_form_page.dart:95-141`. Owner = all.
- `@RequirePermission(...perms: Permission[])` + `PermissionGuard`: allows when `req.user.role==='owner'` or every perm is in `req.user.perms`; otherwise `403 forbidden`. Missing metadata on a staff route = deny (fail closed); public routes use `@Public()`.
- Endpoints (all `manage_employees`): `POST /staff {email, displayName, role, permissions?}` → `201 {id, email, initialPassword}` (random 10-char password, `must_change_password=true`); `GET /staff`; `PATCH /staff/:id {role?, permissions?, status?}`; disabling revokes the user's refresh tokens. Owner membership cannot be edited or disabled.
- Permissions are re-read from `memberships` at refresh time, so changes apply within 15 minutes; disabling applies immediately via token revocation.

- [ ] **Step 1: Write the failing tests:** owner creates a cashier → response has `initialPassword`, the membership permissions equal `ROLE_PRESETS.cashier`; cashier logs in → forced change → `GET /staff` 403 `forbidden`; owner disables cashier → cashier's refresh → 401; owner of tenant B `PATCH /staff/<A's cashier>` → 404; a route with no `@RequirePermission` and no `@Public` returns 403 for a non-owner (guard test controller in test module).
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS. Commit `feat(staff): assistants with server-enforced permissions`.

### Task 7: Minimal students, access codes, family devices

**Files:**
- Create: `apps/api/src/students/{students.module,students.controller,students.service}.ts`
- Create: `apps/api/src/access-codes/{codes,access-codes.service,access-codes.controller}.ts`
- Create: `apps/api/src/family/{family.module,family.controller,family-auth.guard}.ts`
- Test: `apps/api/test/family/access-codes.e2e-spec.ts`, `apps/api/test/students/students.e2e-spec.ts`

**Interfaces:**
- `generateCode(): string` (12 Crockford chars), `normalizeCode(input: string): string | null`, `formatCode(code): string` (`XXXX-XXXX-XXXX`), `hmacCode(code): Buffer`, `encryptCode/decryptCode`.
- Students (minimal, Phase 2 extends): `POST /students {name}` (`edit_students`) → `201 {id, name, cardCode}`; creating a student also creates active parent + student access codes. `GET /students` (`view_students`), `GET /students/:id` (`view_students`) → 404 across tenants.
- `GET /students/:id/access-codes` (`manage_access_codes`) → `{parent: "XXXX-XXXX-XXXX", student: "XXXX-XXXX-XXXX"}`.
- `POST /students/:id/access-codes/:scope/rotate` (`manage_access_codes`) → new code; old row `active=false, rotated_at=now()`; all `family_devices` of the old row get `revoked_at`.
- `GET /students/:id/devices`, `DELETE /students/:id/devices/:deviceId` (`manage_access_codes`).
- `POST /family/redeem {code, deviceName}` (`@Public`, throttled 10/min/IP) → `200 {deviceToken, scope, student:{id,name}, tenant:{id,displayName}}`; unknown/inactive code → `404 invalid_code`.
- `FamilyAuthGuard`: `Authorization: Family <deviceToken>` → loads device + code (active, not revoked) → `req.family = {tenantId, studentId, scope, deviceId}`; updates `last_seen_at` at most once per hour.
- `GET /family/me` (family) → `{scope, student:{id,name}, tenant:{id,displayName}}` — the only family read endpoint this phase; Phase 2 adds data.
- Redeem lookup runs as the app role through a `SECURITY DEFINER` SQL function `redeem_lookup(code_hmac bytea)` returning `(access_code_id, tenant_id, student_id, scope)` for active codes only, owned by `mudarris_owner` (the code lookup happens before a tenant is known). Add it in `apps/api/migrations/0002_redeem_lookup.sql`.

- [ ] **Step 1: Write the failing tests** (`access-codes.e2e-spec.ts`):
  - redeem with the formatted, lowercase, and `O/0`-confused input of the same code all succeed; `/family/me` with the token returns the student and `scope:'parent'`.
  - a student-scope token's `/family/me` returns `scope:'student'`.
  - **rotation** (Review Focus 3): redeem → rotate parent code → old token `/family/me` → 401; old code redeem → 404 `invalid_code`; new code redeems.
  - **brute force** (Review Focus 4): 11th redeem from the same IP within a minute → 429; a wrong code returns exactly `{error:{code:'invalid_code',...}}` whether or not it exists in another tenant (assert identical body for a random code and for a rotated code).
  - teacher A `GET /students/<B's student>/access-codes` → 404.
  - codes table never stores the plaintext: select `code_enc` and assert it does not contain the code bytes.
- [ ] **Step 2:** `students.e2e-spec.ts`: A creates student → appears in A's `GET /students`, absent from B's; B `GET /students/<A's id>` → 404 (Review Focus 1).
- [ ] **Step 3:** Run both → FAIL. **Step 4:** Implement. **Step 5:** Run → PASS. Commit `feat(family): students, access codes, revocable family devices`.

### Task 8: Production packaging, staging deploy, backups

**Files:**
- Create: `apps/api/Dockerfile` (multi-stage, non-root user, `node dist/main.js`)
- Create: `deploy/docker-compose.yml` (api, postgres:17 with volume, redis:7, caddy), `deploy/Caddyfile` (`api.mudarris.online` → api:3000), `deploy/.env.example`
- Create: `deploy/backup/` — nightly `pg_dump -Fc` to S3-compatible storage via `restic` or `wal-g` (builder's pick) with 14 daily / 8 weekly retention; `deploy/backup/restore.md` (exact restore commands)
- Create: `docs/RUNBOOK.md` (deploy, migrate, rollback, rotate secrets, restore)
- Test: `deploy/smoke.sh` (curl `/health` and signup→login→create student→redeem against a URL passed as `$1`)

- [ ] **Step 1:** Build image locally; `docker compose -f deploy/docker-compose.yml up` with a local `.env`; run `deploy/smoke.sh http://localhost` → all checks print `OK`.
- [ ] **Step 2:** On the staging VPS (owner provides host + DNS): deploy, run migrations, `deploy/smoke.sh https://api.mudarris.online` → `OK`.
- [ ] **Step 3: Restore drill:** run a backup, restore it into a scratch database on the VPS, row counts of `tenants`, `staff_users`, `students` match. Record the date and result in `docs/RUNBOOK.md`.
- [ ] **Step 4:** Commit `chore(deploy): docker, caddy, backups, runbook`.

---

## Phase 1 exit criteria
CI green; all Review Focus tests pass; staging smoke passes; restore drill recorded; no secret in the repo (`git grep -nE "(SECRET|KEY|PASSWORD)=" -- ':!*.example'` returns nothing).
