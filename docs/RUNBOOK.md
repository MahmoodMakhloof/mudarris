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
| Restore drill on the VPS | PENDING (same procedure as `restore.md` section 2, record result here) |
