# Mudarris API runbook

Stack (`deploy/docker-compose.yml`): postgres:17, redis:7, a one-shot `migrate` service, `api`, and `caddy`
(automatic TLS for `api.mudarris.online`). Image: `apps/api/Dockerfile` (node:22-alpine, non-root, `/health` healthcheck).

## First deploy
1. Server with Docker + compose plugin, DNS `api.mudarris.online` pointing at it, ports 80/443 open.
2. `cp deploy/.env.example deploy/.env`, fill every `change-me` value (`openssl rand -hex 32`; `CODE_ENC_KEY` = `openssl rand -base64 32`).
   `MUDARRIS_APP_PASSWORD` must equal the password inside `DATABASE_URL`. Keep `TRUST_PROXY=1`.
3. `docker compose -f deploy/docker-compose.yml up -d --build` (postgres -> migrate -> api -> caddy; api starts only if migrate succeeded).
4. `deploy/smoke.sh https://api.mudarris.online` must end with `SMOKE PASSED`.
5. Add the nightly backup (below).

### API environment (public registration)
The `api` service needs these in `deploy/.env` (passed through by `deploy/docker-compose.yml`; the API refuses to boot
if a required one is missing or invalid):

| Variable | Required | Meaning |
|---|---|---|
| `FORM_TOKEN_SECRET` | yes, at least 32 chars (`openssl rand -hex 32`) | HMAC key for the public registration form tokens (`GET /public/t/:slug/registration-form`). Compose fails fast (`:?`) if unset. |
| `TURNSTILE_ENABLED` | no, default `false` | `true` makes `POST /public/t/:slug/registrations` require a Cloudflare Turnstile token. |
| `TURNSTILE_SECRET` | only when `TURNSTILE_ENABLED=true` | Turnstile secret key (from the Cloudflare dashboard) used to verify that token server-side. |
| `INVOICE_JOB_ENABLED` | no, default `true` | Runs the monthly invoice job inside the API process (first run 30 s after boot, then every interval). |
| `INVOICE_JOB_INTERVAL_MS` | no, default `3600000` (hourly), at least `60000` | How often the invoice job runs. |
| `PUSH_WORKER_ENABLED` | no, default `true` | Runs the push delivery worker inside the API process. |
| `PUSH_WORKER_INTERVAL_MS` | no, default `2000`, at least `500` | How often the worker claims due deliveries. |
| `PUSH_PROVIDER` | no, default `log` | `fcm` sends through Firebase Cloud Messaging; `log` only logs (a warning at boot in production). |
| `FCM_SERVICE_ACCOUNT_B64` | only when `PUSH_PROVIDER=fcm` | base64 of the service-account JSON (must contain `project_id`, `client_email`, `private_key`). |
| `SUMMARY_JOB_ENABLED` | no, default `true` | Runs the daily summary job. |
| `SUMMARY_JOB_INTERVAL_MS` | no, default `300000`, at least `60000` | How often the summary job runs. |
| `RETENTION_JOB_ENABLED` | no, default `true` | Runs the retention prune job. |
| `RETENTION_JOB_INTERVAL_MS` | no, default `21600000`, at least `60000` | How often the retention job runs. |
| `EMAIL_PROVIDER` | no, default `log` | `resend` sends through Resend; `log` only logs the masked recipient and subject (never the body, link or token, in any environment; a warning at boot in production). |
| `RESEND_API_KEY` | only when `EMAIL_PROVIDER=resend` | Resend API key. |
| `EMAIL_FROM` | no, default `مدرّس <no-reply@mudarris.online>` | From header of outgoing email. |
| `APP_WEB_URL` | no, default `https://mudarris.online` | Base of the password-reset link; https, no trailing slash. |

**Invoice job.** Each run walks every tenant (any status, suspended included), one transaction per tenant, and
creates the missing invoices of active, non-deleted students for the previous month and, from the tenant-local
`bill_day` (teacher time zone, DST-aware) on, the current month. It never touches an existing invoice (a cancelled one
stays cancelled), so reruns write nothing. Running several API replicas is safe (tenant seq lock + `ON CONFLICT DO
NOTHING`), only redundant; one process never overlaps itself. A failing tenant is rolled back and logged
(`invoice job failed for tenant ...` in `docker compose logs api`), the others continue, and the next hourly run
retries it. To stop it, set `INVOICE_JOB_ENABLED=false` and restart the api.

Local run without TLS: set `API_DOMAIN=http://localhost`, `HTTP_PORT=8080` in `deploy/.env`, then `deploy/smoke.sh http://localhost:8080`.

## Push and email setup (Phase 2d)

Contract: `docs/NOTIFICATIONS.md`. Tests never touch the network; the providers below only run in a real deploy.

### Push (FCM)
1. Create a Firebase project; Project settings > Service accounts > Generate new private key (a JSON file, call it `sa.json`).
2. Encode it on one line: `base64 -w0 sa.json` (macOS: `base64 -i sa.json | tr -d '\n'`). Put the output in
   `FCM_SERVICE_ACCOUNT_B64`; the decoded JSON must contain `project_id`, `client_email` and `private_key`. Set `PUSH_PROVIDER=fcm`
   and `up -d api`. Delete `sa.json` afterwards.
3. **Until a Firebase project exists keep `PUSH_PROVIDER=log`**: deliveries are only logged (the API warns at boot in production)
   and nothing leaves the server. In-app notifications work either way.
4. **Dead tokens** are pruned automatically: only FCM errorCode `UNREGISTERED` (or an `INVALID_ARGUMENT` naming the
   registration token) marks the delivery `dead` and removes that token from every device row. Nothing to do by hand; an
   app registers a new token on its next launch. A `SENDER_ID_MISMATCH` or a bare 404 is a **config error**, not a dead
   token: it is logged (`FCM auth/config error`, at most once a minute) and the delivery retries. Check that
   `FCM_SERVICE_ACCOUNT_B64` belongs to the same Firebase project the apps are built with. **Breaker:** if one worker run
   sees at least 10 outcomes and more than half are dead, it stops pruning for the rest of that run (the remaining rows
   retry) and logs `push breaker tripped: ...` (no tokens). Treat that line as a misconfigured deploy until proven
   otherwise; if tokens really are dead, later runs prune them normally.
5. **Quiet hours** are per tenant (`profile.patch` `quietHoursStart`/`quietHoursEnd`, tenant-local). A push created inside the
   window waits in `notification_deliveries` (`pending`, future `next_attempt_at`) until the window ends. That is expected,
   not stuck.
6. Rotating the key: create a new key in Firebase, update `FCM_SERVICE_ACCOUNT_B64`, `up -d api`, then delete the old key.

### Email (Resend, password reset)
1. In Resend, add and verify the domain `mudarris.online`: publish the SPF and DKIM DNS records it gives you (and a DMARC record).
2. Create an API key; set `EMAIL_PROVIDER=resend`, `RESEND_API_KEY`, optionally `EMAIL_FROM`, and `up -d api`.
3. **Turn click tracking OFF for the sending domain** (Resend dashboard > Domains > `mudarris.online` > Click Tracking off;
   open tracking is not needed either). With it on, reset links are rewritten through Resend's redirector and the reset
   token leaves our domain. Re-check after any domain change.
4. The web `/reset-password` page (Phase 5) must read the token from the URL fragment, clear it with `history.replaceState`,
   send `Referrer-Policy: no-referrer` and load no third-party scripts.

### Reading worker logs
`docker compose -f deploy/docker-compose.yml logs --since 1h api | grep -E "push:|summary|retention|email"`.
The push worker logs one line per non-empty run: `push: N claimed, N sent, N retried, N dead, N failed, N expired, N skipped`.
Unexpected per-delivery errors are logged as `push delivery <id> (tenant <id>) failed unexpectedly`; tokens and keys are scrubbed.

### Push stuck: triage
As the database owner (the app role is subject to RLS and sees one tenant at most):

    select status, count(*) from notification_deliveries group by 1;

- Many `pending` with a future `next_attempt_at`: quiet hours or retry backoff (30 s doubling to 1 h, 8 attempts). Check
  `last_error` on those rows (`select last_error, count(*) from notification_deliveries where status = 'pending' group by 1`).
- `pending` with past `next_attempt_at` and not draining: is `PUSH_WORKER_ENABLED=true`, is the api running, is there a
  `push:` line in the logs? A row under a live lease (`claimed_until` in the future) is being sent.
- Many `failed`: read `last_error` (a 401/403 config error means a wrong or revoked `FCM_SERVICE_ACCOUNT_B64`).
- Many `skipped`: the device has no token (never registered, or pruned).
- `expired`: older than 24 h when it came up; never sent by design.
- All `sent` but nothing arrives: `PUSH_PROVIDER` may still be `log`.

### Go-live checklist (notifications and email)
- [ ] `PUSH_PROVIDER=fcm` and `FCM_SERVICE_ACCOUNT_B64` set; one manual push to a test Android device recorded below.
- [ ] `EMAIL_PROVIDER=resend`, domain `mudarris.online` verified (SPF, DKIM), **Resend click tracking OFF**.
- [ ] `APP_WEB_URL` is the https web origin; the `/reset-password` page meets the requirements above.
- [ ] `smoke.sh` ends with `SMOKE PASSED` (includes the password-reset request check).
- [ ] No `*_ENABLED=false` left over from debugging (`PUSH_WORKER_ENABLED`, `SUMMARY_JOB_ENABLED`, `RETENTION_JOB_ENABLED`).

## Deploy an update / migrate
`git pull && docker compose -f deploy/docker-compose.yml up -d --build`. The `migrate` service re-runs on every `up`
(idempotent, advisory-locked, applies only pending `apps/api/migrations/*.sql`, runs as `DATABASE_OWNER_URL`) and
re-sets the `mudarris_app` password from `MUDARRIS_APP_PASSWORD`. Run alone: `docker compose -f deploy/docker-compose.yml run --rm migrate`.
The API refuses to boot if `mudarris_app` is superuser/BYPASSRLS; check `docker compose logs api` if it exits.

## Release notes
- **Phase 2c (exams): deploy now requires the `S3_*` variables.** `deploy/docker-compose.yml` fails fast (`:?`) when
  `S3_BUCKET`, `S3_ACCESS_KEY_ID` or `S3_SECRET_ACCESS_KEY` is unset, so `docker compose ... up` refuses to start
  before the api is even created. Before the first deploy of this release, create the private bucket and key pair and
  add `S3_ENDPOINT`, `S3_REGION`, `S3_BUCKET`, `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` and `S3_FORCE_PATH_STYLE`
  to `deploy/.env` (see `deploy/.env.example` and "Object storage" below).

## Object storage (exams)
Exam images and files live in an S3-compatible bucket (`S3_*` in `deploy/.env`); objects are keyed `t/<tenantId>/...` and only
reachable through short-lived signed URLs (GET 5 min, PUT 10 min). The API refuses to boot with `STORAGE_DRIVER=memory` in
production. Keep the bucket private, with no public ACL. Back it up with the provider's versioning/replication.

## Billing (Phase 6)
Subscriptions, Paymob payments, dunning, referrals and the admin API. Design: `docs/superpowers/specs/2026-12-04-mudarris-growth-design.md`. Env keys: `apps/api/.env.example`.

### Jobs and flags
`BillingScheduler` runs inside the API: first run 2 minutes after boot, then every `BILLING_JOB_INTERVAL_MS` (default hourly, minimum 60000). `BILLING_JOBS_ENABLED=false` turns it off (set it on all but one API instance if you ever run several). Each tick:
1. reconcile pending payments older than 30 minutes through the gateway; fail checkouts that never got a URL after 2 minutes (`checkout_abandoned`); unknown answers are re-checked at most hourly and abandoned after 3 days (`charge:` payments past the window raise a daily `charge_unresolved` alert in `billing_events`, `admin_alert`);
2. retry unfinished referral rewards;
3. per tenant: expire trials, send the renewal reminder 3 days before expiry, charge on day 0 with the saved card, retry on day 3 and day 5, suspend on day 6 (5-day `past_due` grace with full functionality). Day counts use Africa/Cairo calendar days; the "daily 04:00" job is this hourly tick plus a per-Cairo-day dedupe in `billing_events` (`dunning_action`), so extra ticks never double-act;
4. then the lifecycle nudges pass (onboarding and trial emails), which cannot hide a billing error.
Logs: lines starting `billing:` and `lifecycle:` (only when something happened or failed).

### Dry run
`BillingJob.runOnce(now, { dryRun: true })` returns the counts and writes no payments, events, emails or state. It is not exposed over HTTP; to preview, run it from a one-off script or REPL against the target DB (`ts-node`, resolve `BillingJob` from the Nest app context). Use it before the first live tick.

### Reading `billing_events`
Append-only log (`billing_events`: `tenant_id`, `type`, `provider_event_id`, `payload`, `created_at`). Newest for a tenant:

    select created_at, type, payload from billing_events where tenant_id = '<uuid>' order by created_at desc limit 50;

Types worth knowing: `webhook_received`, `webhook_unknown_order` (tenant NULL; callback named no known payment, check the order id), `card_token_pending` / `card_token_received` / `card_token_attached`, `dunning_action`, `reconcile_checked`, `referral_resolved`, `referral_side_skipped`, `plan_change_scheduled` / `plan_change_dropped`, `admin_alert` (needs a human: amount mismatch, unresolved charge, missing encryption key). Payloads never contain card tokens or PAN; if you ever find one, treat it as an incident.
Payments: `billing_payments` (status `pending|success|failed|refunded`, `raw` scrubbed).

### Reconcile a stuck payment
1. List: `GET /admin/billing/payments?...` (bearer, below) or `select * from billing_payments where status = 'pending' order by created_at`.
2. Wait for the job (30 minutes), or force: `POST /admin/billing/payments/:id/reconcile` with `{ "reason": "..." }`. It asks the gateway; for a `charge:` payment the gateway cannot answer, check the Paymob dashboard by merchant order id and send `{ "resolution": "success" | "failed", "reason": "..." }` (reason mandatory; `resolution` is optional and only for payments the gateway cannot answer). The settlement and its audit row are one transaction.
3. Never edit `billing_payments` or `subscriptions` by hand.

### Admin API
All under `/admin`, header `Authorization: Bearer <ADMIN_API_TOKEN>` (constant-time; every route is 401 while the token is unset; throttled per IP). Rotate by editing `deploy/.env` and `up -d api`. Routes: `GET /admin/tenants`, `GET /admin/tenants/:id`, `POST /admin/tenants/:id/{suspend,restore,extend-trial,grant-months}`, `GET /admin/metrics/{mrr,funnel}`, `GET /admin/referrals`, `POST /admin/referrals/:id/resolve`, `GET /admin/billing/payments`, `POST /admin/billing/payments/:id/reconcile`. Every mutation requires `reason` (1..500 chars) and is audited.

### Manual grant (beta teachers, goodwill)
    curl -X POST https://api.mudarris.online/admin/tenants/<tenant-id>/grant-months \
      -H "Authorization: Bearer $ADMIN_API_TOKEN" -H 'Content-Type: application/json' \
      -d '{"months": 3, "reason": "beta program"}'
A tenant in trial or suspended gets credit months instead of an immediate extension; read the response. `extend-trial` takes `{ "days", "reason" }`.

### `BILLING_ENC_KEY` rotation
Saved card tokens are AES-256-GCM encrypted with this key. There is no re-encrypt script. Rotating (or losing) the key makes every stored card undecryptable, so renewals cannot auto-charge: affected teachers must re-add a card by paying once through checkout (they get the normal reminders; subscriptions stay valid until their period ends). Only rotate after a suspected leak, announce it, and expect a wave of manual renewals. A missing key makes card-token callbacks fail with 500 `billing_not_configured` (Paymob retries) and logs at error level.

### Going live
1. Complete every section of `docs/PAYMOB_VERIFICATION.md` on staging with sandbox keys, and record the sign-off.
2. Generate `BILLING_ENC_KEY` (`openssl rand -base64 32`) and `ADMIN_API_TOKEN` (`openssl rand -hex 32`); put live Paymob values, `PUBLIC_BASE_URL` and the live callback URLs (dashboard) in place. Back up `deploy/.env`.
3. Take a backup (`deploy/backup/backup.sh`) and deploy; migrations 0031 (billing tables, RLS platform policy) and 0032 (admin read policies) run with `migrate`.
4. Only then set `BILLING_GATEWAY=paymob` and `up -d api`. The API refuses to boot if any Paymob key, integration id, `BILLING_ENC_KEY` or `PUBLIC_BASE_URL` is missing.
5. Make one real low-value payment per method, confirm `billing_events` shows the full chain and the subscription extends once.
6. Watch `billing:` log lines and `admin_alert` events for the first week.
Going back: set `BILLING_GATEWAY=fake` only on non-production; in production disable jobs (`BILLING_JOBS_ENABLED=false`) instead and handle payments manually via the admin API.

### Owner-run tests before merge
No Postgres in the build environment, so these DB-backed specs were written but never run. Run from `apps/api` with Postgres and Redis up (see "Running the tests"):

    pnpm test:e2e test/billing test/admin test/jobs/billing-job.e2e-spec.ts \
      test/sync/protocol-doc.e2e-spec.ts test/db/migrate.e2e-spec.ts

Files: `test/billing/billing-endpoints.e2e-spec.ts`, `limits.e2e-spec.ts`, `migration-0031.e2e-spec.ts`, `onboarding.e2e-spec.ts`, `referral.e2e-spec.ts`, `subscription.e2e-spec.ts`, `webhook.e2e-spec.ts`, `test/jobs/billing-job.e2e-spec.ts`, `test/admin/admin.e2e-spec.ts`, `test/sync/protocol-doc.e2e-spec.ts`, `test/db/migrate.e2e-spec.ts`. Also run the full `pnpm test:e2e` once.

## Rollback
Migrations are forward-only. Roll the code back by checking out the previous tag/commit and `up -d --build`
(only safe if no destructive migration shipped in between). For a bad migration, restore the pre-deploy backup
(see `deploy/backup/restore.md`, section 3). Take a manual backup (`deploy/backup/backup.sh`) before every deploy that adds migrations.

## Rotate secrets
- `JWT_SECRET`: edit `deploy/.env`, `up -d api`. All access tokens become invalid (users re-login via refresh/login).
- `CODE_PEPPER` / `CODE_ENC_KEY`: changing them invalidates existing access codes (hashes/ciphertext); do not rotate without a re-issue plan.
- `MUDARRIS_APP_PASSWORD` (+ the matching part of `DATABASE_URL`): edit both, run `run --rm migrate` (alters the role), then `up -d api`.
- Postgres superuser password: `ALTER ROLE` inside psql, then update `POSTGRES_PASSWORD` and `DATABASE_OWNER_URL`.
- `FORM_TOKEN_SECRET`: edit `deploy/.env`, `up -d api`. Forms opened before the change (tokens live at most 2 h) fail with
  `400 validation_failed`; visitors just reload the page.
- `TURNSTILE_SECRET`: rotate in the Cloudflare dashboard, update `deploy/.env`, `up -d api`. To switch Turnstile off in an
  emergency set `TURNSTILE_ENABLED=false` and `up -d api`.
- `S3_ACCESS_KEY_ID` / `S3_SECRET_ACCESS_KEY`: create the new key pair at the S3 provider, update `deploy/.env`, `up -d api`,
  then revoke the old pair. Signed URLs already handed out (5-10 minute lifetime) stop working when the old key is revoked.
- LAN exam secret (`POST /exams/lan-secret/rotate`, or the teacher app's LAN settings): rotate it whenever a staff member who held `run_exams` is removed or loses the role, or a staff phone is lost. The app clears its stored copy on logout, PIN lockout and session expiry, but a removed member's phone may never get that chance.
- Restic repository password: `restic key add` / `restic key remove`, then update `.env`.

## Backups
`deploy/backup/backup.sh` streams `pg_dump -Fc` into a restic repository (`RESTIC_REPOSITORY`: S3-compatible URL in prod, plus `AWS_*` keys),
then `forget --keep-daily 14 --keep-weekly 8 --prune` and `restic check`. Schedule nightly on the host (`crontab -e`):

    15 3 * * * /srv/mudarris/deploy/backup/backup.sh >> /var/log/mudarris-backup.log 2>&1

Restore commands: `deploy/backup/restore.md`. Do a restore drill after any change to the backup setup and quarterly.

## Running the tests
Postgres and Redis from `deploy/docker-compose.yml` (or local ones) and `apps/api/.env` (copy `.env.example`):

    pnpm -C apps/api db:migrate          # dev database
    pnpm -C apps/api test                # unit
    pnpm -C apps/api test:e2e            # e2e, 4 workers (jest-e2e.json maxWorkers)
    pnpm -C apps/api test:e2e -w 3       # e2e with 3 workers (fewer on a small machine; CI uses 2)

The e2e `globalSetup` migrates one `mudarris_test_template` database (and sets the `mudarris_app`
password once); each spec file copies it with `CREATE DATABASE … TEMPLATE`. `globalTeardown` drops the
template and any `mudarris_test_%` database a crashed run left behind, so do not run two e2e runs against
the same Postgres at once. Test pools are capped at 4 connections (the API's pool via `DATABASE_POOL_MAX`;
unset in production = pg default 10).

## Android signing

Release builds of `apps/teacher` read `apps/teacher/android/key.properties`; without it a release build fails on purpose and never falls back to debug signing (`apps/teacher/android/app/build.gradle.kts`). One upload key signs both apps (teacher now, family in Phase 4).

Run once, on the owner's Mac:

    mkdir -p ~/mudarris-keys
    keytool -genkeypair -v -keystore ~/mudarris-keys/mudarris-upload.jks -alias mudarris -keyalg RSA -keysize 4096 -validity 10000

Then create `apps/teacher/android/key.properties` (gitignored):

    storeFile=/Users/<you>/mudarris-keys/mudarris-upload.jks
    storePassword=<store password>
    keyAlias=mudarris
    keyPassword=<key password>

Rules:
- **Back up the `.jks` and both passwords now**, in a password manager plus an offline copy (for example a USB stick). Losing them means the app can never be updated outside Play App Signing.
- Never commit `key.properties` or any `*.jks` (both are in `.gitignore`; check `git status` after every build).
- One upload key for both apps; the Family app uses the same upload keystore, through `apps/family/android/key.properties` (same four lines, same `storeFile`), which is gitignored.

Build: `apps/teacher/tool/build_release.sh [--dry-run]` (needs 3 GB free; `--dry-run` prints the commands and runs none). It defaults `API_BASE_URL` to `https://mudarris.online/api` and adds `--dart-define` for `WEB_BASE_URL` and each of `FCM_API_KEY`, `FCM_APP_ID`, `FCM_PROJECT_ID`, `FCM_SENDER_ID` that is set in the environment (all four are needed for push). Output: `dist/mudarris-teacher-<version>-arm64.apk` plus its sha256; the script ends with `flutter clean`. Script tests: `bash apps/teacher/tool/build_release_test.sh`.

Family app: `apps/family/tool/build_release.sh [--dry-run]` works the same way (no `WEB_BASE_URL`), output `dist/mudarris-family-<version>-arm64.apk`; script tests: `bash apps/family/tool/build_release_test.sh`.

Owner steps and the device checklists: [TEACHER_SMOKE.md](TEACHER_SMOKE.md) (teacher, Phase 3), [FAMILY_SMOKE.md](FAMILY_SMOKE.md) (family).

## Known hardening items (later)
- Migrations currently run as the postgres container superuser, which creates `mudarris_app`. Later: a dedicated non-superuser owner role
  owns the schema and the SECURITY DEFINER functions. Under FORCE ROW LEVEL SECURITY a non-superuser owner cannot read tenant-less
  audit rows without an explicit policy, so that change needs a policy review.
- `ALTER ROLE ... PASSWORD` can appear in Postgres server logs if `log_statement` is `ddl` or `all`; keep it at `none`/`mod` or use a pre-hashed password.
- WAL archiving / PITR (RPO is 24h with nightly dumps). Redis is persisted (AOF) but holds only rate-limit counters.

## Status
| Item | State |
|---|---|
| Image build, local compose, `smoke.sh` | Done 2026-11-29 (local) |
| Local restore drill | Done 2026-11-29: `tenants` 3/3, `staff_users` 3/3, `students` 2/2 (prod vs scratch DB), PASS |
| Staging VPS deploy + `smoke.sh https://api.mudarris.online` | PENDING: owner to provide server and DNS |
| Manual push to a test Android device (real Firebase project) | PENDING: owner to provide the Firebase project |
| Restore drill on the VPS | PENDING (same procedure as `restore.md` section 2, record result here) |
