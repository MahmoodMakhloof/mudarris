# Phase 2a — controller rulings and deferred items

Autonomous SDD execution of docs/superpowers/plans/2026-11-30-mudarris-phase2a-core-sync.md, 2026-11-30. Owner to review.

## Rulings
Rulings:
- R1: plan references to the Phase 1 ledger now point to docs/decisions/phase1-rulings.md; base branch is main. — none.
- R2: every new route must be @Public/@AuthenticatedOnly/@RequirePermission (Phase 1 R17 fail-closed); public registration routes use @Public plus their own throttle. — none.
- R3: students e2e spec lacks Redis prefix cleanup (Phase 1 deferred minor) — T7 must add beforeEach cleanup if it adds signups to that spec. — low.
Ruling R4: synced tables must use jsonb (never json) because touch_updated_at/record_sync_change compare whole rows with IS DISTINCT FROM. — low.
Ruling R6: rule becomes "EVERY transaction that writes a synced table goes through SyncWriter.run (or calls lockTenantSeq first)"; all later tasks must follow it (T7 moves POST /students to SyncWriter as planned). Notifier call wrapped in try/catch+log (reviewer minor 4, load-bearing for T10). — plan wording wrong — low cost.
Ruling R8: command engine maps HttpException 4xx (apiError) thrown by handlers to a stored rejection with its code (reviewer minor 5 — otherwise reused service code yields permanent `retry` and blocks device queues); and canonical-json must not drop `__proto__` keys (minor 1). Both done in T5 as small extras. — low.
Ruling R9: later tasks' seq-based tests must read the head before acting (relative seqs) rather than hard-coding absolute seqs — signup now produces seq 1. — low.
Ruling R10: engine-level defense — any exception thrown while parsing a payload schema (zod refine/transform) becomes a stored `validation_failed` rejection, never `retry`; plus fix the date refine. — one bad payload must never block a queue — low.
Ruling R11: entity.delete student also deactivates the student's access codes and revokes their family devices in the same transaction (a deleted student's family must lose access); codes can be re-issued by rotation if restored later. — spec anti-goal on access — low.
Ruling R12: all command payload uuids are lowercased by a shared zod uuid schema (src/common); sessionRowId lowercases its inputs too; clear deletes by natural key (tenant, student, group, date), not by derived id; empty notes → null; missing teacher_profiles row fails closed on the date bound. — convergence guarantee — low.
Ruling R13: per-tenant counter counts ONLY created rows (checked/incremented inside the write path after token+Turnstile+honeypot+validation pass); per-IP limit keeps counting all attempts; IPv6 per-IP key bucketed by /64; zod name/areaName length counts code points ([...s].length) to match char_length, and 23514 on the public route → 400 validation_failed (no 500s for anonymous callers). — spec binding over plan's literal limit placement — low.
Ruling R14: socket path refuses must_change_password users (consistency with JwtGuard); auth timer keeps running until hello is sent. — cheap, consistent — low.
Ruling R15 (I3): lessons keep natural-key dedup but add server-side aliases — lesson_aliases(tenant_id, alias_id, lesson_id); a deduped lesson.create records the client id as an alias; lesson.patch and entity.delete lesson resolve through aliases; feed/doc explain the client re-keys on data.canonicalId. — offline clients can't edit sent payloads (outbox rule) — cost: one small table.
Ruling R16: final fix wave = I1–I4 + RUNBOOK env vars + before-Phase-3 items (408/429 → retry; id-immutability trigger on synced tables; WS ping/pong heartbeat; per-command envelope validation so a bad clientTs/type is a per-command rejection not a whole-batch 400; ws test auth timeout raised to ≥2 s; Cairo-midnight-safe join-date test; feed permission tests for groups/lessons; one non-default-timezone date test; GET→POST form-token round-trip test). Everything else stays deferred. — these block merge or Phase 3 per final reviewer — one larger wave.

## Deferred minor findings
Task 1: minor (deferred): enable_tenant_rls not idempotent (CREATE POLICY twice fails) — document or DROP IF EXISTS
Task 1: minor (deferred): helper test checks policy text contains app.tenant_id only
Task 1: minor (deferred): scratch tables not dropped (per-suite DB, harmless)
Task 2: minor (deferred): app role can UPDATE tenant_sync_state / sync_changes (SQLi could rewind); consider SECURITY DEFINER trigger
Task 2: minor (deferred): id-column UPDATE leaves no tombstone — ids immutable, enforce/document
Task 2: minor (deferred): catalog trigger test only checks name (not enabled/function/events)
Task 2: minor (deferred): crossing-update SyncWriter test not deterministic as a regression guard
Task 2: minor (deferred): non-superuser owner backfills on synced tables need app.tenant_id set
Task 2: minor (carried → T10): async notifier rejection not caught by sync try/catch — RedisSyncNotifier must catch its own promise
Task 3: minor (deferred): permsKey same-user before/after change not asserted; RF4 abort case only at DB level; app.module.ts not touched (SyncModule reached via StudentsModule)
Task 3: minor (deferred): staffSession test helper cosmetics, no status asserts on login/refresh
Task 4: minor (deferred): big ints / 1.0 vs 1 collide in payload hash (money is strings)
Task 4: minor (deferred): replay JSON-equal not byte-equal (jsonb key order)
Task 4: minor (deferred): filter maps 415 to code bad_request; add unsupported_media_type
Task 4: minor (deferred): /sync/commands body-limit mount is prefix match — comment
Task 4: minor (deferred): comment that express pin must equal platform-express pin
Task 5: minor (deferred): R8 mapping treats 408/429 as permanent rejections — map to retry
Task 5: minor (deferred): profile.display_name vs tenants.display_name can drift (by design per plan; revisit in admin)
Task 5: minor (deferred): generic honorific/gender message; contactPhone not trimmed (harmless)
Task 6: minor (deferred): test gaps — GET /groups 403 for role w/o view_groups; feed permission filtering for groups/lessons; lesson forbidden + cross-tenant; schedule/colour negative cases
Task 7: minor (deferred): optionalFields alias / createSchema construction; joinDate ?? undefined; join-date test not timezone-discriminating; cross-tenant duplicate-id already_exists test; privateSchedule reuses group scheduleItem
Task 7: minor (deferred): code deactivation writes rotated_at (overloaded column); no double-delete test; revoke count not audited
Task 8: minor (deferred): cross-tenant group case not byte-identical/seq-checked; soft-delete test doesn't assert delete applied; no non-default-timezone test; `status as never`
Task 8: minor (deferred): re-mark without notes overwrites existing notes with null (last-arrival semantics; document in protocol)
Task 9: minor (deferred): form token reusable for 2h (nonce later); convert lacks explicit already_exists; GET→POST token round trip untested; `now += 0`; RUNBOOK env vars; req.ip ?? 'unknown' shared bucket; duplicate import
Task 9: minor (deferred): hex-form IPv4-mapped IPv6 collapses to one bucket; 23514 mapping untested; tenant counter over-counts on rollback (conservative)
Task 10: minor (deferred): changes may precede hello (client must tolerate); disabled staff socket lives to exp (≤15 min, per brief); no heartbeats / per-tenant socket caps; ws could be devDependency; exp-close untested
Task 10: minor (deferred): post-auth transient failures close 1011 (clients must reconnect, not drop creds) — document in SYNC_PROTOCOL; possible adapter-level log on oversized frames (log-flood check); exp test second-granularity flake risk; staff POST not asserted in must-change test
Task 11: minor (deferred → final fix wave): doc fixes — teacher_profiles data has id; lesson.create already_exists on any existing id; rejection codes open set (treat unknown as permanent); transport 5xx/401 → refresh + resend identical batch; auth timer covers slow auth; phones "" rejected on student.*

## Carried into Phase 2b
- NUL ( ) in a command type makes store() fail → 500 → outbox wedge; reject as invalid envelope field and sanitise stored messages.
- Log pg-mapped rejections at warn with SQLSTATE so server bugs stay visible.
