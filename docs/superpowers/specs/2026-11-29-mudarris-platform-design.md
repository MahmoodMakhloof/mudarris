# Mudarris platform design (SaaS for solo teachers)

Status: approved by owner · 2026-11-29
Inputs: `docs/research/2026-11-29-badawy-inventory.md` (what exists in the Badawy codebase), `docs/superpowers/specs/2026-05-31-paymob-billing-design.md` (billing logic from the old SaaS branch), `/Users/mahmoodmakhloof/Projects/DM/docs/SYNC_ARCHITECTURE.md` (why sync lost payments).

## 1. Intent

Turn the system built for one teacher (Mr. Ahmed Badawy, branch `feat/exam-integrity` in `~/Projects/DM`) into a premium, expensive-subscription SaaS for **Egyptian solo teachers who work with 1–2 assistants**. The Badawy deployment is delivered and frozen: it stays on Supabase untouched; nothing in this design migrates or stays compatible with its data, apps or package ids.

The subscription is expensive, so the product must earn it on three things, in this order:
1. **Money:** no invoice or payment is ever lost or double counted; collection status is always right.
2. **Time:** the assistant gets the daily work (attendance, homework, payments, exams, grading) done fast.
3. **Image:** parents and students see a polished, branded experience (app, notifications, certificates, the teacher's public page).

Not live yet, no real users on the SaaS: we can change the schema, ids and sync protocol freely.

## 2. Goals, non-goals, anti-goals

Goals
- Own backend (NestJS + Postgres) on our server; no client ever talks to the database or holds a secret.
- Multi-tenant: tenant = one teacher's workspace; assistants are members of it.
- Two apps on Google Play: **Teacher app** (all teachers and assistants) and **Family app** (parents and students, all teachers).
- `mudarris.online/<slug>`: a public page per teacher, built and customised by the teacher, with registration form and contacts.
- Every Badawy hard-coded value becomes teacher configuration.
- Port the generic Badawy features (see inventory: students, groups, attendance, homework, invoices with partial payments, question bank, exams incl. LAN exam server and paper exams, essay grading, card designer, WhatsApp templates, pending registrations, backup/export).

Non-goals (v1)
- Learning centers / multi-teacher organisations (explicitly dropped by the owner).
- Per-teacher white-label APKs or custom domains.
- iOS apps (Play only for now). *(Builder note: my call; keep Flutter code iOS-clean.)*
- Device-to-device LAN data sync (the mDNS mesh). *(My call: it conflicts with server-assigned order; devices sync through the server when online.)* The LAN **exam** server stays.
- Online collection of parent fees through the platform (candidate for later, see roadmap).
- Migrating Badawy.

Anti-goals (failure even if it "works")
- Any lost, reverted or duplicated payment.
- Any data of teacher A visible to teacher B, including via a shared parent or student.
- Any credential a teacher issues or knows unlocking data of another teacher.
- Per-message running costs (SMS/OTP) for normal use.
- Secrets in APKs.

## 3. Product shape

### 3.1 Identities

| Who | Gets in with | Issued by | Scope |
|---|---|---|---|
| Teacher (tenant owner) | email + password | self sign-up on `mudarris.online` | own tenant |
| Assistant | email + password | invited by the teacher | one tenant, role + permissions |
| Parent | **parent access code** per student per teacher (QR on card / text sent by the teacher) | the teacher, per enrollment | that one student at that one teacher |
| Student | **student access code** per student per teacher | the teacher, per enrollment | that student at that teacher, amounts hidden |
| Platform admin | email + password + TOTP | us | everything |

**Family access model (owner-approved, replaces passwords):** there are no parent or student accounts and no passwords.
- Each enrollment has two access codes: a parent code and a student code. Long random (≥ 50 bits, shown grouped like `K7M2-QX9P-…`), printed as QR on the teacher's card and sendable by the teacher via wa.me from the teacher's own phone.
- The Family app is a **keyring**: the user scans/enters codes; each accepted code gives the device a scoped token for that one enrollment. The app shows all of them together, grouped by child, and the user switches child/teacher. Adding a second teacher = scanning that teacher's card.
- **Why this closes the hijack hole:** a code only ever unlocks data of the teacher who issued it, so a teacher who uses their own code sees nothing they don't already have. There is no platform-wide account to take over, no consent flow, and a teacher never learns which other teachers a child has.
- **Revocation:** the teacher can rotate a code (old code and every device token derived from it stop working). Server rate-limits code redemption per IP/device.
- **Lost/changed phone:** re-scan the cards or ask each teacher to resend the code. No recovery flow exists or is needed. *(Later option: in-app export/backup of the keyring.)*
- Several devices (mother, father, student) can redeem the same code; the teacher can see and revoke devices per enrollment.
- **Grouping by child in the app** is local: the app groups keys by child name and lets the user merge/rename groups on the device. *(My call: no server-side cross-tenant child identity at all.)*
- Zero running cost: no SMS, no WhatsApp Business, no Meta, no OTP.

Staff sessions: assistants each have their own account; device keeps a long-lived refresh token so the teacher app works offline; optional local PIN to reopen the app quickly. *(My call: replaces the device-only owner PIN and the 1111 default.)* Staff password reset by email link (teacher/assistant emails), sent via a transactional email provider's free tier. *(My call.)*

### 3.2 Data ownership model

```
tenant (teacher workspace)
  └─ student (enrollment)        ← everything lives inside the tenant
        group, fee, discount, family link, notes, status,
        attendance, homework, invoices, payments, exam results,
        card code (QR attendance + LAN exam login), parent_code, student_code,
        family_devices (device tokens redeemed from the codes)
```
- No cross-tenant entities. The same real child at two teachers is two unrelated rows in two tenants; only the parent's device knows they belong together.
- Card/QR code for attendance and LAN exam login is per student per tenant, available the moment the teacher creates the student (works offline). Parent and student access codes are separate from the card code so they can be rotated without reprinting attendance cards *(my call; both can be printed on the same card)*.
- A student can exist with no parent phone; the parent phone is contact info only, not identity.
- Siblings (`family_id`) stay a per-tenant concept (sibling discount is a teacher rule).

### 3.3 Apps and surfaces

- **Teacher app** (Flutter, from `apps/tutoring_app`): offline-first, SQLite, talks only to the API. Branding is the teacher's own profile (no Badawy assets). Package id neutral (e.g. `online.mudarris.teacher`).
- **Family app** (Flutter, merge of `apps/parent_app` + `apps/student_exam_app`): keyring of access codes (§3.1); parent-code entries show payments, attendance, homework, exams + graded essay paper, notifications, teacher links; student-code entries show the same minus amounts, plus LAN exam/kiosk. Runtime branding per teacher entry. Package id e.g. `online.mudarris.family`.
- **Web** (Next.js): starting point is the `saas` branch's `apps/landing` in `~/Projects/DM-saas-merge` (Mudarris brand assets in `public/brand/`, sign-up/pricing/admin pages where they exist), plus Badawy's registration form and public page ported in. Surfaces: `mudarris.online` marketing + teacher sign-up + pricing; `mudarris.online/<slug>` teacher pages; parent web portal is dropped in v1 (Family app covers it) *(my call — keeps one parent surface)*; `/admin` platform admin.
- One SaaS-owned Firebase project for FCM (both apps).

### 3.4 Teacher public page `mudarris.online/<slug>`
- Teacher picks slug (validated, reserved words list, changeable with redirect from old slug).
- Customisable: logo, cover, colours (from a curated palette), bio, subject(s), stages/grades taught, group schedules (optional, pulled from groups), contacts (WhatsApp, phone, Facebook, YouTube, TikTok…), registration form on/off.
- Registration form → `pending_registrations` of that tenant → teacher alert. Abuse protection server-side: per-IP and per-tenant rate limits, honeypot + fill time, Cloudflare Turnstile (free), duplicate guard. No global brake that lets an attacker block real sign-ups.
- Rendered server-side/ISR for speed and SEO (title, OG image per teacher).

## 4. Architecture

### 4.1 Repo and stack
New repository `mudarris` (fresh history; code copied from Badawy `feat/exam-integrity` snapshot so Badawy keys/Firebase files don't come along):
```
apps/api        NestJS (TypeScript), Postgres, Redis/BullMQ
apps/teacher    Flutter (from tutoring_app)
apps/family     Flutter (parent_app + student_exam_app)
apps/web        Next.js (from landing)
packages/shared_models  Dart models (from existing package)
packages/api-client     generated from the API's OpenAPI spec (Dart + TS)
```
- DB access: SQL-first query builder (Drizzle or Kysely, builder's pick) with plain SQL migrations.
- Auth: argon2id password hashes; short-lived JWT access tokens + rotating, revocable per-device refresh tokens.
- Realtime: WebSocket channel per tenant (and per family account) that only says "new changes, pull" — data always comes through the pull endpoint.
- Jobs: BullMQ (push dispatch + retries, daily summaries, invoice generation, Paymob renewals/dunning, cleanup).
- Files: S3-compatible object storage, keys prefixed by tenant, access only via short-lived signed URLs issued by the API.

### 4.2 Hosting
- API + Postgres + Redis on a VPS in Europe (e.g. Hetzner) with Docker Compose and Caddy (TLS). Postgres nightly full backup + continuous WAL archiving to object storage; restore drill before launch.
- Web on Vercel (already used) or the same VPS — builder's pick.
- Monitoring: error tracking (Sentry or similar), uptime check, structured logs.

### 4.3 Tenancy enforcement
- Every tenant-owned table has `tenant_id NOT NULL`.
- API resolves tenant from the token; repositories always filter by it.
- Defense in depth: Postgres RLS on tenant tables using a per-transaction `app.tenant_id` setting; the API's DB role is not a superuser and cannot bypass RLS.
- Automated isolation tests (teacher A cannot read/write B; shared parent sees only linked enrollments; teacher B cannot detect existing children).

### 4.4 Permissions
- Port the existing permission list (view/edit/delete students, groups, invoices, collect/view payments, exams create/run/view/grade, attendance, homework, send_whatsapp, reports, manage employees/settings/backup) and role presets (supervisor, cashier, assistant).
- **Enforced in the API** on every command; the app hides UI accordingly. Fail closed.
- Audit log: actor (from token), action, entity, before/after for money and deletes.

## 5. Sync (teacher app ↔ API)

Replaces Supabase row sync. Goal: kill every defect class in SYNC_ARCHITECTURE §1 by construction.

- **Writes are commands, not row snapshots.** The app stores each user action in a local outbox: `{command_id (uuid, idempotency key), type, payload, created_offline_at}`. Examples: `student.create`, `student.patch {fields}`, `attendance.mark`, `payment.record {invoice_key, amount}`, `payment.reopen`, `exam_result.submit`, `essay.grade`, `entity.delete`.
- **Server applies commands transactionally** and in arrival order; replaying a `command_id` is a no-op. Edits are field-level patches (last arrival wins per field, not per row).
- **Ids:** entities created offline use client UUIDv7. Rows with a natural identity are keyed by it server-side: invoice = (tenant, enrollment, month), attendance/homework = (enrollment, group, date), exam result = (exam, enrollment). Two devices marking the same thing converge on one row.
- **Money:** payments are append-only events with amounts; invoice paid/partial state is derived on the server; a payment can only be undone by an explicit `payment.reopen` command with permission. Monthly invoices are generated by a **server job**, not by devices; a payment command for a month whose invoice doesn't exist yet creates it from the tenant's billing rules.
  - **Ordering for money keeps Badawy's proven rule** (SYNC_ARCHITECTURE §3.3): paid/reopen are ordered by the device's `client_ts` of the action, not arrival, so a device offline for a day cannot wipe payments taken since by a late reopen. Arrival order applies to everything else. *(My call.)*
  - **Overpayment is never dropped:** collected cash above the invoice net (e.g. two assistants both collected offline) is kept as a **credit balance** on the student and raised as a conflict for the teacher (refund or apply to next month). *(My call.)*
  - **Fee/discount/group change after payment:** unpaid invoices are recomputed; paid or partial invoices keep their net, and the difference becomes an explicit adjustment line the teacher confirms. *(My call.)*
- **Suspended tenant or over plan limit:** money, attendance, homework and exam-result commands are always accepted (no lost work or cash); only creating new students/assistants/groups is blocked past limits, and a create done offline past a limit is accepted and flagged for the teacher/admin. *(My call.)*
- **Pull:** per-tenant monotonically increasing change sequence. `GET /sync/changes?after=<seq>` returns changed rows and tombstones in order. The cursor is the server sequence, never a device clock.
- **Conflicts the user must see** (e.g. command rejected: no permission, entity deleted) come back as per-command results and are shown in the sync status page.
- Exam questions stay off the general feed (current rule BL-14); they move via storage objects.
- Local SQLite encrypted with a key in Android secure storage. *(My call.)*

Family app is online-first (read endpoints + local cache), no outbox except device registration and "seen" marks.

## 6. Business logic moving out of SQL triggers into the API

From the inventory: payment integrity (`record_invoice_payment`, column guard), essay grading/approval and score recompute, notification fan-out (invoice paid, attendance, homework, exam result, grade change, essay gating) with Arabic texts as code templates, pending-registration alerts, student sign-in lockouts, Egyptian phone canonicalisation, daily parent summary (per tenant timezone, default Africa/Cairo), push dispatch with retries and dead-token pruning.

## 7. Configuration replacing Badawy hard-codes

Teacher profile: display name, honorific and gender for generated copy ("مستر/أستاذ/مس/أستاذة" instead of hard-coded "المستر"), subject(s), stages and grades taught (Egyptian defaults), terms, logo, colours, contact phone, links, slogan, certificate design.
Billing rules per tenant: monthly vs per-session defaults, bill day (default 25), half-month threshold (default 15), grace days (default 5), sibling discount (default 50%), exemption reasons list (generalises Badawy's "father deceased → free"), billing calendar months/percent, currency EGP.
Messaging: WhatsApp templates and automation rules (manual wa.me from the teacher's phone, as today — no automated WhatsApp sending from teacher numbers). Telegram: one platform bot with tenant routing — later, not v1 *(my call)*.
Exam LAN: per-tenant HMAC secret issued by the API (no shared hard-coded secret); branding from the tenant profile.

Dropped as Badawy-only: his logo/caricature/theme assets, retired hosts, parent web portal + TWA, `parent_dashboard`, `whatsapp_service`, "load demo data" in release builds (keep a separate demo tenant instead).

## 8. Platform & billing
- Tenant lifecycle: sign-up → trial → active → past_due (dunning) → suspended (read-only, data kept) → deleted on request.
- Paymob subscription billing: reuse the logic of the 2026-05-31 design (checkout, webhook HMAC, renewals, dunning, amount checks) reimplemented in the API. Plans and prices are decided later (separate brainstorm); the design must support plan limits (e.g. max assistants, students) and feature flags per plan.
- Admin: tenants, subscriptions, suspend/restore, usage stats, audit viewer.

## 8b. Brand and UI/UX (owner-approved 2026-11-29)

Full rebrand; nothing from the old saas-branch blue/teal "M" logo or from Badawy's emerald theme survives.
- **Name:** Arabic-first «مدرّس», Latin secondary "MUDARRIS".
- **Mark: "the golden shadda".** The shadda over the ر is the brand symbol (meaning "strengthening"). App icon = shadda stroke in metallic champagne-gold gradient on an onyx squircle with a faint gold hairline border. Wordmark = «مدرّس» with the shadda drawn in gold. Reference mockups: `docs/brand/logo-c-colors.html` (option 1, "onyx") and `docs/brand/ui-direction.html`. Final assets must be outlined vector paths (no font dependency) and include: Play icon (adaptive foreground/background), favicon, wordmark light/dark, mono, print versions for cards/certificates/invoices.
- **Palette "Onyx & Champagne":** onyx `#0A0A0B` / `#161618`, ivory `#FAF7F0`, paper `#FFFFFF`, hairline `#ECE6DA`, muted `#77716A`, champagne gold gradient `#F6E7C1 → #D9B46A → #A67C34` (solid fallback `#C9A45C`), status green `#2F7D5B`, status brick `#B5542F`. Gold is reserved for what matters (key numbers, primary action, active state).
- **Type:** El Messiri (headings, big numbers), IBM Plex Sans Arabic (UI/body).
- **Style:** calm ivory surfaces, rounded cards, thin hairlines, generous spacing, few colours; light and dark modes on every surface, following the device setting.
- **Per-teacher branding** sits on top of this frame: inside the Family app and on `/<slug>` the teacher's logo and accent colour lead; the platform frame stays onyx/champagne.
- One shared design-token set (colours, type, radii, spacing) generated for Flutter (both apps) and Tailwind (web), so the three surfaces never drift.
- UI/UX redesign covers every screen of both apps and the web, done as part of each app's phase, not as a separate re-skin afterwards. Badawy screens are the functional reference, not the visual one.

## 9. Delivery phases (each gets its own implementation plan)
0. **Brand kit + design system:** final logo assets, design tokens (Flutter + Tailwind), core component library and key screen designs. Runs first/in parallel with Phase 1.
1. **Foundation:** repo, CI, VPS + Postgres + backups, API skeleton, staff auth, family access codes + device tokens, tenancy + RLS + isolation tests.
2. **Core domain + sync:** schema, commands, change feed, payments/invoices, permissions, audit, jobs, push.
3. **Teacher app port:** replace Supabase layer with API client + outbox, remove hard-codes → config, staff login, profile/branding settings.
4. **Family app:** merge parent + student apps on the new API, code keyring + QR scan, local child grouping, runtime branding, LAN exam mode.
5. **Web:** marketing site, teacher sign-up, `/<slug>` pages + editor, registration, admin.
6. **Billing + launch hardening:** Paymob, plan limits, monitoring, restore drill, load test, Play Store listings, closed beta with a few teachers.

## 10. Left to the builder
ORM choice (Drizzle vs Kysely), exact DDL, API route naming, WebSocket library, job scheduling details, Next.js hosting choice, local DB encryption library, how the outbox UI surfaces errors, test framework choices, slug reserved-word list.

## 11. Calls I made (owner to confirm)
Fresh repo; no LAN data mesh in v1; no iOS in v1; no parent web portal in v1; local PIN as app lock only; Telegram later; encrypted local DB; no cross-tenant child identity (grouping is local on the parent's device); access codes separate from the attendance card code; staff password reset by email; money ordered by client_ts for paid/reopen; overpayment kept as credit + conflict; paid invoices keep net with adjustment lines; money/attendance commands always accepted when suspended or over limits; web starts from the saas-branch landing + Mudarris brand assets.
