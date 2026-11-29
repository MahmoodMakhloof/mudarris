# Phase 1 — controller rulings and deferred items

Rulings made during autonomous execution of the Phase 1 plan (owner to review). Source: SDD ledger, 2026-11-29.

## Rulings
Rulings:
- R1: migrator uses DATABASE_OWNER_URL; in dev/CI that's the postgres superuser, so 0001 creates `mudarris_app` (LOGIN NOSUPERUSER NOBYPASSRLS) guarded by IF NOT EXISTS; tables are owned by the migrating role. Production bootstrap of roles documented in T8 runbook. — matches spec "app role cannot bypass RLS" — cost if wrong: small migration rework.
- R2: T2 writes policies with `current_setting('app.tenant_id', true)` from the start (USING and WITH CHECK); T3 adds no migration. — avoids editing an applied migration — low cost.
- R3: audit_log policies: INSERT WITH CHECK (tenant_id IS NULL OR tenant_id = setting); SELECT USING tenant_id = setting. — spec wants failed logins audited — low cost.
- R4: T4 adds `migrations/0002_auth_lookup.sql` with SECURITY DEFINER `auth_membership_for_user(p_user uuid)` returning (tenant_id, role, permissions, status), owned by migrating role, EXECUTE granted to mudarris_app. T7 uses `0003_family_lookup.sql`. — keeps RLS on memberships — low cost.
- R5: T4 creates `apps/api/src/permissions/permission.enum.ts` (copied from Badawy shared_models + manage_access_codes); T6 adds presets/decorator/guard. — ordering — none.
- R6: T6 records staff.created / staff.permissions_changed / staff.disabled; T7 records access_code.rotated / family_device.redeemed / family_device.revoked, all via AuditService in the same transaction. — spec §4.4 audit — low.
- R7: T7's 0003 also adds SECURITY DEFINER `family_device_lookup(p_token_hash bytea)` returning (device_id, tenant_id, student_id, scope, access_code_id) only for non-revoked devices on active codes. — needed for FamilyAuthGuard under RLS — low.
- R8: tests flush Redis (or use a per-test throttler key prefix) in beforeEach. — test isolation — none.
- R9: T8 implementer does local compose + smoke + local restore drill only; staging deploy step left for when the owner provides VPS/DNS (recorded as pending, not failure). — security/side-effect outside repo — none.
- R10: use installed pnpm 10.x; `packageManager` field pins it. — none.
Ruling R11: T2 introduces an injectable ENV provider (loadEnv once) and replaces PG_POOL with KYSELY; T4 adds the global exception filter producing {error:{code,message}} — global constraint, first task with error responses — cost low.
Ruling R13: Composite tenant FKs (reviewer minor 2) are load-bearing for the spec anti-goal "no cross-tenant links" and Review Focus 1 → T3 adds migrations/0002_tenant_scoped_fks.sql: UNIQUE(tenant_id,id) on students and access_codes; replace FKs with (tenant_id, student_id)→students(tenant_id,id) and (tenant_id, access_code_id)→access_codes(tenant_id,id); test that inserting an access_code for another tenant's student fails. — cost if wrong: one migration.
Ruling R14: Startup role assertion (reviewer minor 1) → T3: on API boot, query current_user's rolsuper/rolbypassrls and refuse to start if either is true (skip only when NODE_ENV=test AND an explicit env ALLOW_PRIVILEGED_DB=1 — not set anywhere by default); plus a grant-surface regression test (app role: no SELECT on schema_migrations, no TRUNCATE on tenant tables, owns no tables) (minor 7). — cost low.
Ruling R15: migration numbering shifts: T4 auth lookup = 0003_auth_lookup.sql, T7 family lookup = 0004_family_lookup.sql (supersedes R4/R7 numbering).
Ruling R16: change-password `refreshToken` becomes REQUIRED (reviewer minor 1 conflicts with plan text "revokes all the user's OTHER refresh families"); the caller's family (identified by that token, must belong to the user) is kept, all others revoked. — plan text is the authority — low cost.
Ruling R18: subset rule — for non-owner callers, POST/PATCH resulting permissions must be ⊆ caller's current DB permissions, and the target's current permissions must be ⊆ caller's; else 403 forbidden. JwtGuard puts DB role+permissions (same single query) on req.user so PermissionGuard is never stale (reviewer minor 1 folded in as the mechanism for "read caller perms from DB"). — spec §4.4 owner-controlled, fail closed — low cost.
Ruling R21: one fix wave covers Important 1–4 plus the reviewer's "before Phase 2" items (timestamp types, wrong-password 400 wrong_password, PATCH same role keeps perms, concurrent rotate → 409, common uuid/Scope + ParseUuidOr404, cross-tenant DELETE device test) and cheap hardening (CI build step, memberships.status CHECK, audit auth.password_changed/staff.enabled/auth.logout, login-throttle email key hashed + skip when IP blocked). Everything else stays deferred. — these block Phase 2 or merge per final reviewer — cost: one larger fix wave.

## Deferred minor findings (not fixed in Phase 1)
Task 2: minor (deferred): migrate.ts use client.escapeLiteral + unlock in finally + drop reflect-metadata import
Task 2: minor (deferred): test/support/db.ts should throw if MUDARRIS_APP_PASSWORD unset instead of resetting cluster role password
Task 2: minor (deferred): schema.ts timestamp types inconsistent (Date|string vs Timestamp)
Task 2: minor (deferred): runbook (T8) note — non-superuser prod owner can't read tenant-less audit rows under FORCE RLS; ALTER ROLE PASSWORD may hit server log
Task 3: minor (deferred): db.module.ts reformatted to double quotes (style noise) — normalise with prettier in T4
Task 3: minor (deferred): isolation leak test should use pool max:1 to force connection reuse
Task 3: minor (deferred): role-guard test cosmetics (long lines, two fixtures)
Task 4: minor (deferred): misnamed rotate test doesn't assert old token fails
Task 4: minor (deferred): any 23505 → email_taken; check constraint name staff_users_email_key
Task 4: minor (deferred): no tight rate limit on change-password and signup (argon2 CPU / guessing)
Task 4: minor (deferred): wrong current password → 401 may log clients out; prefer 400/403 distinct code
Task 4: minor (deferred): dummy argon2 hash computed lazily; precompute on init
Task 4: minor (deferred): throttle email key unbounded raw string; cap/hash
Task 4: minor (deferred): deep import @nestjs/throttler/dist/...
Task 4: minor (deferred → T6): JwtGuard doesn't re-check membership/tenant status (15 min window); T6 disable must revoke refresh families
Task 4: minor (deferred): 0003 owner policy bound to migrating role; schema-qualify public.memberships in definer fn
Task 4: minor (deferred): malformed JSON / oversized body error shape untested
Task 4: minor (deferred): change-password keep-lookup doesn't filter revoked_at (self-inflicted lockout)
Task 4: minor (deferred): login throttle counts successful attempts too
Task 5: minor (deferred): audit write failure on login_failed/token_reused turns 401 into 500 (decide: log+continue vs fail)
Task 5: minor (deferred): failed-login audit rows = unauthenticated write amplification; confirm login throttle tightness in final review
Task 5: minor (deferred): NULL-tenant token_reused branch + disabled-membership login_failed untested
Task 6: minor (deferred): re-enable writes no audit row (staff.enabled)
Task 6: minor (deferred): duplicate permissions accepted (dedupe in zod)
Task 6: minor (deferred): PATCH {role: same role} wipes custom permissions
Task 6: minor (deferred): handler @RequirePermission overrides class-level (getAllAndOverride)
Task 6: minor (deferred): `as never` casts in staff.controller
Task 6: minor (deferred): JwtGuard doesn't compare claims.tid to membership tenant
Task 6: minor (deferred): perms read in guard outside service tx (ms race on revocation)
Task 6: minor (deferred): role is only a label for non-owners — future code must key on permissions, not role==='supervisor'
Task 7: minor (deferred): concurrent rotate of same scope → 500 (23505 on access_codes_one_active_idx) — map to 409 or lock student row
Task 7: minor (deferred): redeem racing rotation returns 200 with already-dead token (harmless)
Task 7: minor (deferred): pin GCM authTagLength 16 on cipher/decipher
Task 7: minor (deferred → T8 runbook): SECURITY DEFINER fns owned by superuser in dev/CI; prod should use a dedicated owner role
Task 7: minor (deferred): class-level @Public on FamilyController — future routes w/o FamilyAuthGuard would be open; invert
Task 7: minor (deferred): test gaps (cross-tenant DELETE device, redeem throttle under TRUST_PROXY, token_hash=sha256 assertion, `void sa`)
Task 7: minor (deferred): UUID_RE + Scope type duplication; odd .passthrough() parse
Task 8: minor (deferred): password repeated 4x in deploy .env.example; smoke leaves data (document); bash<4.4 empty array; cron PATH + flock; restore dump in /tmp (umask/pipe); UDP 443; image digest pin / tini / healthcheck on migrate; migrate gets unneeded secrets
Task 8: minor (deferred): RUNBOOK/.env.example should note api no longer receives owner URL/app password; restore dump in /tmp

- Final re-review minor: students e2e spec lacks Redis prefix cleanup (will 429 if more signups are added)
- Final re-review minor: change-password returns 401 invalid_token for a bad keep-token — document in API contract
- RLS catalog test only checks a policy mentions app.tenant_id (a permissive OR true policy would pass)
