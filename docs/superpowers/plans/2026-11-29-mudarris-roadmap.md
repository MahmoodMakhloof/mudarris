# Mudarris roadmap

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md`
**Inventory:** `docs/research/2026-11-29-badawy-inventory.md`

Each phase gets its own detailed implementation plan (written when the phase starts, against the code as it is then). A phase is done when its exit criteria pass on the staging server.

| # | Phase | Depends on | Exit criteria |
|---|---|---|---|
| 0 | Brand kit + design system | — (parallel with 1) | Outlined SVG logo set (icon, adaptive Play icon, favicon, wordmark light/dark/mono/print); tokens package exported to Flutter + Tailwind; component sheet (buttons, inputs, cards, list rows, pills, bottom nav, dialogs, empty states) in both modes; key screens designed: teacher home, student list/detail, collect payment, attendance scan, exam control, family home, teacher page `/<slug>` |
| 1 | Foundation (plan: `2026-11-29-mudarris-phase1-foundation.md`) | — | New repo; API with staff auth, tenants, assistants, permissions guard, RLS isolation, minimal students, family access codes + device tokens, audit log; CI green; staging VPS with backups and a restore drill |
| 2 | Core domain + sync | 1 | Full schema (groups, students, attendance, homework, invoices + payment events, billing rules/calendar, question bank, lessons, exams, results, essays, teacher profile/links, pending registrations); command endpoint with idempotency; change feed + WebSocket nudge; server invoice job; money rules (client_ts ordering, credit on overpayment, adjustments); notification outbox + FCM worker; daily summary job; staff password reset by email; isolation + money test suites |
| 3 | Teacher app | 0, 2 | `apps/teacher` from Badawy `tutoring_app`: Supabase removed, API client + outbox, staff login, all hard-codes → teacher config, new design system on every screen, LAN exam server with per-tenant secret, encrypted SQLite, neutral package id, Play internal testing track |
| 4 | Family app | 0, 2 | `apps/family` merging parent + student apps: QR/code keyring, local child grouping, per-teacher branding, parent and student modes, LAN exam kiosk, FCM, Play internal track |
| 5 | Web | 0, 2 | `mudarris.online`: marketing, pricing, teacher sign-up, `/<slug>` page + editor, registration with Turnstile + server rate limits, platform admin |
| 6 | Billing + launch | 3, 4, 5 | Paymob subscriptions (from 2026-05-31 design), plan limits + feature flags, monitoring/alerts, load test, Play production listings, closed beta with 3–5 teachers, then public launch |

## Order and parallelism
- 0 and 1 start together. 2 starts when 1 is done.
- 3, 4, 5 can run in parallel once 2's API contract is stable.
- 6 last.

## Owner actions outside engineering
- Buy/confirm the `mudarris.online` domain and DNS access.
- Rent the VPS (e.g. Hetzner CX32 or similar) and object storage bucket.
- Google Play developer account under the Mudarris name; new Firebase project.
- Paymob merchant account for subscription billing.
- Pricing and plans (separate brainstorm before Phase 6).
- 3–5 beta teachers lined up for Phase 6.

## Badawy assessment (what to keep, what to drop) — summary for the owner
Keep (valuable to every teacher): exams (random/smart/bonus, LAN hotspot exam, paper exams, essay grading split among assistants), question bank (images, image options, essay/numeric, lessons), QR attendance, homework, monthly invoices with partial payments and billing calendar, card designer, WhatsApp templates (manual sending), registration requests, Excel import/export, backup.
Turn into settings: teacher name/honorific/gender of copy, subject(s), grades taught, logo/colours, phone and links, billing rules (bill day 25, half month after the 15th, 5 grace days, sibling 50%, exemption reasons instead of "father deceased").
Rebuild differently: login (server accounts for staff, access codes for families), sync (commands instead of row uploads), notifications (backend jobs instead of SQL triggers), parent/student apps (one app).
Drop: Badawy branding assets, retired hosts, parent web portal + TWA, legacy `parent_dashboard`, `whatsapp_service`, demo-data button in release builds, device-to-device LAN data sync (v1).
Fix on the way (security): service_role key in the APK, default PIN 1111, client-only permissions, unencrypted local DB, hard-coded exam secret, plaintext PINs/passwords.
