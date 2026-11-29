# Badawy codebase inventory (input to the Mudarris SaaS design)

Source: `/Users/mahmoodmakhloof/Projects/DM`, branch `feat/exam-integrity`, working tree on 2026-11-29 (read-only survey).
Purpose: decide what ports to the multi-tenant SaaS (NestJS + Postgres backend, solo teacher + assistants), what becomes per-teacher config, what is dropped.

## Blockers / security (all fixed by design in the new backend)
- Teacher app ships the Supabase **service_role key** (`apps/tutoring_app/makefile:15-49`, `core/network/supabase_client_provider.dart`). Nearly all cloud I/O + realtime uses it. No server identity for teacher/assistants.
- No tenant column anywhere (app or DB).
- Teacher login = local PIN in SharedPreferences, default **1111** (`main.dart:99-104`). Assistant PIN = `sha256('emp_salt_'+4 digits)` synced to cloud (brute-forceable). All permissions enforced client-side only; `exam_permissions.dart` fails open.
- SQLCipher declared but DB not encrypted (`AppConstants.dbPassword` unused).
- Exam-app HMAC secret hard-coded in both apps (`exam_app_proof.dart`), LAN exam traffic is cleartext.
- `students.app_pin` plaintext; `parents.plain_password` legacy column; fake-email auth `<phone>@tutoring.local`.
- "Load demo data" in release wipes the local DB (`settings_page.dart:410-416`).
- Anonymous insert into `pending_registrations`; global brake (40/10min) is a DoS lever.
- service_role keys in local untracked env files (`apps/landing/.env.local`, `apps/parent_dashboard/.env`).

## Teacher app (`apps/tutoring_app`, Flutter, ~180k LOC, SQLite dbVersion 41)
G = generic, NC = needs per-teacher config, B = Badawy-only.

| Module | What | Class |
|---|---|---|
| auth / current_user / employees | PIN login, lockout, assistant roles (supervisor/cashier/assistant) as presets + per-permission ticks | G (replace with server accounts) |
| students | CRUD, Egyptian stage/grade, discounts, siblings (`family_id`), private students w/ custom fee, app PIN, Excel I/O | NC |
| groups | subject, stage/grade, schedule, monthly/per-session price, colour, order, QR sticker PDF | NC |
| attendance | QR at door + roll call, "not taken" reminders | G |
| homework | done / not_done / not_submitted per session | G |
| invoices | monthly auto-invoicing, partial payments, family dues, revenue, billing calendar (percent per month) | NC (rules: bill day 25, half month if joined ≥15th, 5 grace days, EGP, sibling 50%, father-deceased free) |
| question_bank | subject/stage/grade/term/lesson, MCQ w/ extra correct answers, options-in-image, essay, numeric, AR/EN, images, Excel | G |
| exams | random per student, smart students, bonus, participant subset, live control, results, essay grading split among assistants, printed paper exams + manual grading, results to parents | G |
| exam_server | phone as LAN/hotspot exam server (shelf :8080), locked student exam app, certificates | G (branding NC; 6.6k-line file) |
| card_designer | drag-and-drop printable student cards | G |
| dashboard | stats, insights | G |
| settings | teacher profile, stages, subject, links, billing calendar | NC |
| whatsapp | manual wa.me sends, templates with variables, automation rules (auto-WhatsApp got a number banned → manual queue) | G |
| messaging | Telegram bot (single shared bot) | NC |
| parents | create/reset parent accounts, credentials message | NC (redesigned) |
| pending_registrations | public sign-ups → convert to student, bulk delete | NC |
| backup | local SQLite backup/restore, Excel export | G |
| sync | offline outbox, field-level changes, tombstones, realtime, integrity checks, LAN multi-peer mesh (mDNS, HMAC) | G core, must be redesigned against the API |

Hard-coded Badawy values: `l10n/app_*.arb:3` appTitle; `core/constants/app_constants.dart` (name :168, phone 01124409013 :175, slogan :176, ahmed-badawy.online URLs :180/:198, Supabase URL :81); `com.mr.badawy` package (`build.gradle.kts`, MainActivity, whatsapp channel); `AhmedBadawiLogoAsset`; brand images; emerald palette (`app_colors.dart:6`); gendered "المستر" copy (exam_server ~10, arb 5); seed subject الرياضيات; retired vercel hosts (`settings_service.dart:310-317`). Egypt-wide (keep as defaults): grade keys, term1/term2, ج.م, Africa/Cairo.

## Database (74 migrations) — business logic that must move into the backend
- Tables: groups, students, employees, invoices, invoice_payment_events (append-only ledger), billing_calendar, attendance, homework, exams, exam_results, essay_grade_events, question_bank, lessons, pending_registrations, parents, parent_notifications, parent_push_subscriptions, parent_devices, student_notifications, student_devices, teacher_devices, teacher_alerts, student_portal_failures/locks, telegram_link, telegram_sent_events, teacher_settings, teacher_links, app_settings, sync_queue, sync_tombstones, whatsapp_log, private.*_dispatch_config. Buckets: exam-essays, exam-questions (private).
- Payment integrity: `record_invoice_payment` (dedupe events, partial deltas, never revert unless explicit reopen, stamps paid_at) + `guard_invoice_payment_columns`. Contract in `docs/SYNC_ARCHITECTURE.md`.
- Sync: server-stamped `updated_at` cursor, tombstone triggers, `parents.student_ids` compat trigger (perf hazard).
- Notification fan-out in plpgsql (Arabic text in SQL): parent + student notifications on invoice paid, attendance, homework, exam result, grade change; essay-approval gating.
- Essays: `record_essay_grade`, `approve_essay_result`, guard trigger.
- Push dispatch via pg_net → edge functions; retry cron every 2 min; daily parent summary cron (Cairo midnight).
- Student sign-in with sliding-window lockouts; `claim_parent_device`; Egyptian phone canonicalisation; registration guard.

## Edge functions
upsert-parent-account, reset-parent-password, send-parent-notification (teacher-only); dispatch-parent-web-push (Web Push + FCM), dispatch-teacher-push, dispatch-student-push (FCM); daily-parent-summary (Telegram + in-app); student-portal (code+PIN, never returns amounts); telegram-bot. No WhatsApp provider server-side.

## Web / mobile apps
- `apps/parent_app` (Flutter, `com.mr.badawy.parent`): login + forced password change, payments, exams w/ trend + graded essay paper, attendance, homework calendar, notifications, child switcher, teacher links. Direct PostgREST + realtime.
- `apps/student_exam_app` (Flutter, `com.mr.badawy.exam`): code+PIN, portal via edge fn, LAN exam mode with kiosk/lock-task guards.
- `apps/landing` (Next 16): public page, /register, live parent web portal /parent/*.
- Legacy, retire: `apps/parent_dashboard`, `apps/parent_app_android` (TWA), `apps/whatsapp_service`.
- Merge implication: parent and student become one app; student = single-child scope with amounts hidden; one device registry + one push service; runtime per-tenant branding; neutral package ids + SaaS-owned Firebase project. LAN exam tab carries the hardest native code (kiosk mode).

## Tests / CI
192 `*_test.dart` in teacher app (status on this branch unknown). Migrations only tested via manual local runner. No CI for parent_app, student_exam_app, landing.
