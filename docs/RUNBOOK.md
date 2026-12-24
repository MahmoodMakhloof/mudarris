# Mudarris API runbook

Stack (`deploy/docker-compose.yml`): postgres:17, redis:7, a one-shot `migrate` service, `api`, `web` (Next.js) and `caddy`
(automatic TLS for `mudarris.online`, `www` and `api.mudarris.online`). Image: `apps/api/Dockerfile` (node:22-alpine, non-root, `/health` healthcheck).

## First deploy
From an empty server to a running, tested site. An Ubuntu (22.04 or newer) or Debian (12 or newer) machine with 2 vCPU, 4 GB
of memory and 80 GB of disk carries the first couple of hundred teachers (measured, `docs/decisions/plans-rulings.md`
P-INDEX); 2 GB of memory is enough to start with, `setup` adds the swap the build needs.

1. **Where the data lives:** ask a lawyer before choosing the server and the backups. Most of the people in this database are
   children, and Egypt's personal data law (151/2020, fully in force since 1 November 2026) asks for a licence to keep such
   data, another to keep it outside Egypt, and a guardian's written consent under 15. The consent is ready and switched off:
   put the lawyer's text in `/admin/consent`, then turn it on ("Guardian's consent" below). `/privacy` and `/terms` are written and
   carry «مسودة»: in `apps/web/src/content/legal.ts` fill in `operator` (who runs the platform, his address, the server's
   country), put the lawyer's changes in, and set `draft: false` on both.
2. **DNS:** four A records pointing at the server: the apex `mudarris.online`, `www`, `api` and `files`. The apex and `www` point
   at the older site today: move whoever uses it first, then replace those records. The zone is on Cloudflare: keep all four
   on "DNS only" (grey cloud). Behind its proxy every visitor would reach Caddy from Cloudflare's addresses, and the limits
   per address would lock teachers out of their own sign-in.
3. **Set it up,** as root on the server:

       apt-get update && apt-get install -y git
       git clone https://github.com/MahmoodMakhloof/mudarris /srv/mudarris
       /srv/mudarris/deploy/mudarris setup

   It asks for the domain, an email and a password for the admin account, and does the rest: Docker, the firewall, security
   updates, every secret (`deploy/.env`), the check of the DNS records, the build, the start, the admin with its
   authenticator code, the nightly jobs, the smoke test and the first backup. Running it again changes nothing that is
   already there. The `deploy` workflow runs exactly this on an empty machine for every change.
4. **Keep away from the server** (a password manager plus an offline copy; losing these is not recoverable):
   - a copy of `deploy/.env`: without `CODE_ENC_KEY` and `CODE_PEPPER` a restored database cannot read its own access codes and
     admin authenticators, and without `RESTIC_PASSWORD` the backups are unreadable;
   - the Android keystore and its passwords ("Android signing": lost = no more updates of the installed apps).
5. **A second place for the backups** ("Backups" below). Until then they are on the same server: they save you from a mistake, not
   from losing the machine.
6. **Notifications:** a Firebase project, free ("Push"). The website tells parents that they hear of an absence at once, and without
   it they only see it when they open the app. Before «release», because the apps are built with its settings.
7. **The apps:** make the signing key, register both apps with Google before anybody installs them, then run «release» ("Android
   signing"). Google starts asking for it worldwide in January 2027, for apps from a website too.
8. **Your WhatsApp number:** `/admin/contact`. It is what a teacher or a parent who is stuck finds on `mudarris.online/contact`, and
   both apps open that page from their settings. Until then there is only the mail (`hello@mudarris.online`: make sure that somebody
   reads it, or put another one there).
9. **Be told when it is down:** in the GitHub repository, Settings > Secrets and variables > Actions > Variables, add
   `WATCH_DOMAIN` = `mudarris.online`. `.github/workflows/watch.yml` then looks at it from outside every 15 minutes and writes to
   you once when something is wrong and once when it is over.
10. **Later, when wanted:** email ("Push and email setup", with what happens until then), Turnstile, online payments ("Billing").

The commands (all as root; `mudarris help` lists them):

| Command | What it does |
|---|---|
| `mudarris status` | what runs, the disk, the last backup, what is switched on (notifications, mails, payments), anything wrong |
| `mudarris update` | the newest version of `main`: a backup, the build, the start, the smoke test. When it does not start, the version before it comes back by itself |
| `mudarris backup`, `mudarris restore`, `mudarris restore-test` | "Backups" |
| `mudarris apps` | the newest signed Android apps for the download page (every hour by itself) |
| `mudarris push`, `mudarris mail` | notifications and mails, once their accounts exist ("Push and email setup") |
| `mudarris admin <email>` | one more person with access to `/admin` |
| `mudarris erase-teacher [email]` | "Erasing and copies of the data" |
| `mudarris logs [service]` | the logs of `api`, `web`, `caddy`, `postgres`, `files` |

`setup` can be told everything beforehand, for a machine nobody sits at: `MUDARRIS_DOMAIN`, `MUDARRIS_ADMIN_EMAIL`,
`MUDARRIS_ADMIN_PASSWORD`, `MUDARRIS_YES=1` (no questions); `MUDARRIS_BACKUP_TO`, `MUDARRIS_BACKUP_KEY_ID`, `MUDARRIS_BACKUP_SECRET`
(backups in a bucket); `MUDARRIS_S3_ENDPOINT`, `_BUCKET`, `_ACCESS_KEY_ID`, `_SECRET_ACCESS_KEY`, `_REGION` (exam photos in a
bucket); `MUDARRIS_LISTEN` (the one address of the machine to serve the site on, where another address already has something on
port 443).

### API environment (public registration)
The `api` service needs these in `deploy/.env` (passed through by `deploy/docker-compose.yml`; the API refuses to boot
if a required one is missing or invalid):

| Variable | Required | Meaning |
|---|---|---|
| `ADMIN_JWT_SECRET` | yes, at least 32 chars (`openssl rand -hex 32`), different from `JWT_SECRET` | HS256 key of platform admin access tokens (see "Platform admin"). Never reuse `JWT_SECRET`: the API refuses to boot if they are equal. Compose fails fast (`:?`) if unset. |
| `FORM_TOKEN_SECRET` | yes, at least 32 chars (`openssl rand -hex 32`) | HMAC key for the public registration form tokens (`GET /public/t/:slug/registration-form`). Compose fails fast (`:?`) if unset. |
| `TURNSTILE_ENABLED` | no, default `false` | `true` makes `POST /public/t/:slug/registrations` and `POST /auth/web/signup` (the website) require a Cloudflare Turnstile token (`403 captcha_failed` when missing or rejected). The in-app `POST /auth/signup` never needs one (the teacher app cannot render Turnstile; Ruling P5-SIGNUP); it keeps `acceptTerms: true` and its 5 per 10 minutes per IP limit. |
| `TURNSTILE_SECRET` | only when `TURNSTILE_ENABLED=true` | Turnstile secret key (from the Cloudflare dashboard) used to verify that token server-side. |
| `STORAGE_DRIVER` | `s3` in production (`memory` is refused at boot) | Object storage backend for exam images and files. |
| `S3_ENDPOINT`, `S3_REGION` | endpoint of the provider; region default `us-east-1` | S3-compatible endpoint and region. |
| `S3_PUBLIC_ENDPOINT` | only with the photos on this server | The address signed links carry when phones reach the bucket by another one than the API does (`https://files.mudarris.online`, while the API uses `http://files:7070`). |
| `S3_BUCKET`, `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` | yes (compose fails fast with `:?`) | Bucket and key pair; objects are keyed `t/<tenantId>/...`. |
| `S3_FORCE_PATH_STYLE` | no, default `false` | `true` for providers that need path-style URLs (MinIO). |
| `INVOICE_JOB_ENABLED` | no, default `true` | Runs the monthly invoice job inside the API process (first run 30 s after boot, then every interval, and for one teacher two seconds after a student is added or moved). |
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
| `EMAIL_FROM` | no, default `مدرِس <no-reply@mudarris.online>` | From header of outgoing email. |
| `APP_WEB_URL` | no, default `https://mudarris.online` | Base of the password-reset link; https, no trailing slash. Its origin is also the only `Origin` the `/auth/web/*` CSRF check accepts in production. |
| `WEB_COOKIE_PATH_PREFIX` | no, default `/api` | The path the browser reaches the API under (Caddy strips it). The web refresh cookie `mdr_rt` is scoped to `${WEB_COOKIE_PATH_PREFIX}/auth/web`; empty or `/segment(/segment)*`. If it does not match the Caddy route, web refresh always fails (`401`, the teacher is logged out every 15 min). |
| `WEB_DEV_ORIGINS` | no, dev only | Comma list of extra origins (e.g. `http://localhost:3001`) the CSRF check accepts. The API refuses to boot with it set when `NODE_ENV=production` (the image), so never put it in `deploy/.env`. |

**Invoice job.** Each run walks every tenant (any status, suspended included), one transaction per tenant, and
creates the missing invoices of active, non-deleted students for the previous month and, from the tenant-local
`bill_day` (teacher time zone, DST-aware) on, the current month. It never touches an existing invoice (a cancelled one
stays cancelled), so reruns write nothing. Running several API replicas is safe (tenant seq lock + `ON CONFLICT DO
NOTHING`), only redundant; one process never overlaps itself. A failing tenant is rolled back and logged
(`invoice job failed for tenant ...` in `docker compose logs api`), the others continue, and the next hourly run
retries it. To stop it, set `INVOICE_JOB_ENABLED=false` and restart the api.

For a local run without TLS see the "Local stack" bullet under "Web (mudarris.online)".

### Production smoke tenant
Only the website sign-up (`POST /auth/web/signup`) needs Turnstile; the in-app `POST /auth/signup` (what `smoke.sh` calls) does
not, but each run would then create a fresh tenant in production. So the production smoke logs in as a dedicated, pre-created
smoke tenant instead of signing up:

1. Once, sign up through the web sign-up page (it solves Turnstile) with a dedicated address, e.g.
   `smoke@mudarris.online`, a long random password (`openssl rand -base64 24`) and teacher name `Smoke Test`.
   Leave its slug empty, so it has no public page. Keep the credentials in the password manager.
2. Each run: `SMOKE_EMAIL=smoke@mudarris.online SMOKE_PASSWORD='...' deploy/smoke.sh https://api.mudarris.online`.
   The script prints `SKIP signup`, logs in with those credentials and runs every other check; it must end with
   `SMOKE PASSED`. Money checks compare against the report read before the payment, so the tenant can be reused.
3. The smoke tenant collects a student, a group and an exam per run. That is expected; it is never a real teacher.

Without `SMOKE_EMAIL`/`SMOKE_PASSWORD` the script signs up a fresh tenant through `/auth/signup` (`acceptTerms:true`, no Turnstile
token), which is fine for local compose and staging.

## Web (mudarris.online)
- **DNS:** A records for `mudarris.online`, `www`, `api` and `files` pointing at the VPS (ports 80/443 open).
  Caddy gets the certificates automatically; `www` redirects (301) to the apex.
- **Env** (`deploy/.env`, see `.env.example`): `WEB_DOMAIN`, `WWW_DOMAIN`, `WEB_ORIGIN`, `API_DOMAIN`, `HTTP_PORT`/`HTTPS_PORT`,
  `APP_WEB_URL` (must equal the site origin exactly, it drives CSRF and the cookie; `WEB_DOMAIN`, `WEB_ORIGIN` and `APP_WEB_URL`
  must agree), `TURNSTILE_SITE_KEY`, `DEMO_SLUG`, `ADMIN_JWT_SECRET`, `WEB_COOKIE_PATH_PREFIX=/api`, and the `S3_*` variables
  (API, see its table).
  `TURNSTILE_SITE_KEY` and `DEMO_SLUG` are read by the web container at request time (restart `web` to change them, no rebuild):
  the home page stays static and its demo button asks `/web-api/demo` after load. `SITE_URL` (from `APP_WEB_URL`) feeds the
  sitemap, robots and the canonical/OG URLs; the statically rendered marketing pages bake it at build time and the default is
  `https://mudarris.online`, so a staging host that is not that origin needs a rebuild with `SITE_URL` set. The browser reaches the API at
  `https://mudarris.online/api` (Caddy strips `/api`); the web container reaches it internally via `API_INTERNAL_URL=http://api:3000`.
- **Image:** `apps/web/Dockerfile` (context = repo root, `Dockerfile.dockerignore` beside it). It does not rebuild Phase 0
  packages (their outputs are committed), runs `pnpm -C apps/web build` (prebuild copies brand assets), and the runtime
  stage ships standalone output, `.next/static`, `public` and the font folder the OG route reads. It runs as `node` on port 3000
  with `HOSTNAME=0.0.0.0` and a `/healthz` healthcheck.
- **Build and deploy:** `mudarris update`. Images are built on the VPS so native modules (`@resvg/resvg-js`) match its arch.
- **Caddy:** do not add HSTS or CSP to the web and www hosts (Next sets them). The api host does get HSTS from Caddy, because
  the API itself sets none. There is no `trusted_proxies`, on purpose, so Caddy overwrites a
  client-supplied `X-Forwarded-For` (the `/web-api/revalidate` limiter keys on its first entry). If a CDN is added later, trust only
  its ranges. `/api/profile/media` is capped at 1572864 bytes in Caddy, equal to the API's `MEDIA_BODY_LIMIT`.
  **Never publish the API port:** `GET /public/t/:slug` skips its per-IP limit for requests without `X-Forwarded-For` (the web
  tier's internal calls; Caddy always sets it), so a published API port would turn that exemption into a limiter bypass.
- **ISR cache:** the page cache is container-local (`.next` inside the `web` container) and rebuilt on every deploy; the
  editor's save calls `/web-api/revalidate`. After launch, check cache growth caused by unknown slugs (every distinct
  `/<random>` can store a cached 404): compare `docker compose exec web du -sh /app/apps/web/.next/server/app` after a day and
  after a crawl; if it grows without bound, restart `web` (it is stateless) and add a rate limit or `revalidate = 0` for 404s.
- **Local stack:** the same compose file, on `*.localhost` names. The API only accepts an https `APP_WEB_URL`, so it runs
  with TLS: Caddy signs these names with its own local CA. In `deploy/.env` set `API_DOMAIN=api.mudarris.localhost`,
  `WEB_DOMAIN=mudarris.localhost`, `WWW_DOMAIN=www.mudarris.localhost`, `WEB_ORIGIN`, `APP_WEB_URL` and `PUBLIC_BASE_URL` to
  `https://mudarris.localhost`, and point `S3_*` at a bucket or a MinIO. Then
  `docker compose -f deploy/docker-compose.yml cp caddy:/data/caddy/pki/authorities/local/root.crt ca.crt` and
  `CURL_CA_BUNDLE=ca.crt WEB_BASE=https://mudarris.localhost deploy/smoke.sh https://api.mudarris.localhost`.
  The `deploy` workflow does exactly this on every change (`.github/workflows/deploy.yml`).

### Publishing APKs
Nothing to do on the server: `mudarris apps` looks every hour for a newer GitHub release of the repository ("Android signing",
"A new version of the apps"), checks both files against their checksums and puts them in `deploy/downloads/`, which Caddy serves at
`/downloads/*`. The download page reads `/downloads/manifest.json`. Check with
`curl -sI https://mudarris.online/downloads/manifest.json` (200, `cache-control: no-cache`).

### Turnstile
Create the widget in the Cloudflare dashboard for the hostnames `mudarris.online` and `localhost`. Set `TURNSTILE_SITE_KEY`
(web), `TURNSTILE_SECRET` and `TURNSTILE_ENABLED=true` (API) in `deploy/.env`, then `docker compose -f deploy/docker-compose.yml up -d api web`.
With Turnstile on, run the smoke as the pre-created smoke tenant (see above), and add Cloudflare to `/privacy`, which says that the only
cookie is the sign-in one.

### After the first start
`mudarris setup` and the `deploy` workflow cover the images, the smoke test, sign-up to public page, the photos, the backup and
the update. By hand, once, on the real domain:

1. `curl -sI https://mudarris.online/ | grep -ci strict-transport-security` prints 1 (no duplicate HSTS/CSP from Caddy).
2. Sign up at `/signup`; set slug, logo and accent in `/dashboard`; open `/<slug>` and register a student at `/<slug>/register`; see it
   in the teacher app.
3. Sign in at `/admin`; suspend that teacher, see that `/<slug>/register` shows closed, and restore them.
4. Record the date in "Status".

## Web sessions (Phase 5)

The web app keeps staff sessions in cookies; the mobile/desktop apps keep using the body-based `/auth/*` routes.
Both share `AuthService` (same rotation, reuse detection, revocation, login throttle and `must_change_password` 403).

| Route | Body | Answer |
|---|---|---|
| `POST /auth/web/signup` | the `/auth/signup` body (`acceptTerms`, `slug`, `honorific`, and `phone`: the teacher's own number, optional, seen by the platform admin only) plus `turnstileToken` | `201 {accessToken, user, tenant}` + cookie |
| `POST /auth/web/login` | `{email, password}` (device name `web`, login throttle 10/min/IP, 5/min/email) | `200 {accessToken, user, tenant, mustChangePassword}` + cookie |
| `POST /auth/web/refresh` | none; reads the cookie | `200 {accessToken}` + rotated cookie; missing/invalid/reused cookie: `401 unauthorized` + cleared cookie |
| `POST /auth/web/logout` | none; reads the cookie | `204` + cleared cookie; revokes the refresh family; idempotent |

- **Cookie:** `mdr_rt=<refresh token>; Max-Age=5184000; Path=/api/auth/web; HttpOnly; Secure; SameSite=Strict` (path from
  `WEB_COOKIE_PATH_PREFIX`). Page scripts never see the refresh token; no response body carries it. Cleared with `Max-Age=0`.
  `Secure` is left off only under `NODE_ENV=test`, and outside production for a request whose `Origin` is `http://localhost[:port]`.
- **CSRF:** every route needs the header `x-mudarris-csrf: 1`, and a present `Origin` must equal the `APP_WEB_URL` origin
  (or, outside production, one of `WEB_DEV_ORIGINS`); otherwise `403 csrf_failed` (checked before the throttle, so forged
  requests cost no login budget). The API sends no CORS headers, so a cross-origin page cannot send the header.
- **Two tabs refreshing:** the web client serialises refresh across tabs (`navigator.locks`, `BroadcastChannel` fallback). The
  API also coalesces refreshes of the same cookie that are in flight at the same time in one process: they share one
  rotation and all get the same new cookie. A cookie presented after its rotation has finished is reuse (family revoked).
  With several API replicas the coalescing is per process, so keep one `api` replica (the client lock still applies).
- **Logged out every 15 minutes on the web:** the cookie path does not match what the browser requests. Check in the
  browser devtools that `mdr_rt` has `Path=/api/auth/web` and the web calls `/api/auth/web/refresh`; fix
  `WEB_COOKIE_PATH_PREFIX` or the Caddy route. `403 csrf_failed` on every web login: `APP_WEB_URL` differs from the
  site origin (scheme, host and port must match exactly).
- Tokens are never logged; audit rows (`auth.login`, `auth.token_reused`, `auth.logout`) carry no tokens.

## Platform admin

Platform admins run the whole platform (Phase 5 admin pages). They are not staff and not members of any tenant: own
tables (`platform_admins`, `platform_admin_sessions`, global, no RLS), own token secret (`ADMIN_JWT_SECRET`), own cookie.

### Create the first admin
There is no sign-up for admins; create each one with the CLI inside the api image (it reads `DATABASE_URL` and
`CODE_ENC_KEY` from the api environment and the password from `ADMIN_PASSWORD`, at least 14 chars). Read the password
without echo and pass it by name, so it never lands in shell history, `ps` or the terminal:

    read -s ADMIN_PASSWORD; export ADMIN_PASSWORD
    docker compose -f deploy/docker-compose.yml run --rm -e ADMIN_PASSWORD api node dist/admin/create-admin.js you@example.com
    unset ADMIN_PASSWORD

(`-e ADMIN_PASSWORD` with no `=` copies the value from your shell. The brief's one-liner
`run --rm -e ADMIN_PASSWORD=… api …` also works but puts the password in history; avoid it.)

It prints exactly two lines, `created you@example.com` and an `otpauth://totp/Mudarris:you@example.com?secret=…&issuer=Mudarris&algorithm=SHA1&digits=6&period=30`
URI. Scan that URI (or type the `secret`) into an authenticator app now: it is shown once and cannot be read back (the secret
is stored encrypted, AES-256-GCM under a key derived from `CODE_ENC_KEY`). Do not paste the URI into chat, tickets or logs.
The password is never printed. Exit code 1 if the email already exists (case-insensitive) or the input is invalid.
Local dev: `ADMIN_PASSWORD=… pnpm -C apps/api exec ts-node src/admin/create-admin.ts you@example.com`.

### Routes
All are `@Public()` for the staff guard and go through the CSRF guard (`x-mudarris-csrf: 1`, `Origin` as for web sessions).

| Route | Body | Answer |
|---|---|---|
| `POST /admin/auth/login` | `{email, password, totp}` | `200 {accessToken, admin:{id,email}}` + cookie; any failure `401 invalid_credentials` (one message for unknown email, wrong password, wrong/replayed code, disabled admin); 5 attempts / 10 min per IP and per email: `429 rate_limited` |
| `POST /admin/auth/refresh` | none; reads the cookie | `200 {accessToken}` + rotated cookie, only before the session's absolute expiry (login + 12 h) and while it is not revoked and the admin is active; otherwise `401 unauthorized` + cleared cookie. Presenting the cookie that the last rotation replaced (stolen or stale) revokes the whole session and audits `admin.token_reused` |
| `POST /admin/auth/logout` | none; reads the cookie | `204` + cleared cookie; revokes the session, which also kills its access tokens at once (`sid`); idempotent |

- **Cookie:** `mdr_admin_rt=<token>; Max-Age=43200; Path=/api/admin/auth; HttpOnly; Secure; SameSite=Strict` (path from
  `WEB_COOKIE_PATH_PREFIX`; on refresh Max-Age counts down to the absolute expiry). The session never outlives 12 h: log in again.
- **Access token:** HS256 under `ADMIN_JWT_SECRET`, claims `{sub, sid, typ:"admin"}`, 10 minutes. Admin routes use
  `@AdminAuthenticated()` (AdminJwtGuard: `typ === "admin"`, an active admin and its session `sid` unrevoked and unexpired,
  one DB read per request). The staff guard rejects
  any token carrying `typ`, and the secrets differ, so neither token works on the other side.
- **TOTP:** RFC 6238 (SHA-1, 6 digits, 30 s), one step of clock drift either way. A code (and any older step) is accepted
  once: `totp_last_step` is advanced atomically at login. If an admin's codes are always rejected, check the phone's clock.
- **Audit:** `admin.login` (actor `admin`, tenant null) on success; `admin.login_failed` (the email, cut to 64 characters, never the password or code) on any failure,
  including a lost same-code race and an undecryptable TOTP secret (the latter also logs `TOTP secret of platform admin <id>
  cannot be decrypted` at error level: `CODE_ENC_KEY` changed or the row is corrupt; re-create that admin);
  `admin.token_reused` (session id) on refresh-cookie reuse. No password, code, secret or token is ever logged or audited.
- **Grants:** the app role has `SELECT, INSERT` on both tables and `UPDATE` only on `platform_admins.totp_last_step` and
  `platform_admin_sessions.(token_hash, prev_token_hash, revoked_at)` (migration `0035`). Status, password, TOTP secret and
  session expiry change only as the owner (psql below).
- **Revoke all sessions of an admin** (suspected compromise; their access tokens die at once too, via `sid`), as the owner:

      update platform_admin_sessions set revoked_at = now()
       where revoked_at is null
         and admin_id = (select id from platform_admins where email = 'you@example.com');

- **Admin locked out by the login throttle** (5 / 10 min per email and per IP) during an incident: the per-email counter is
  the Redis key `<RATE_LIMIT_PREFIX>:admin-login:email:<sha256 of the trimmed, lower-cased email>` (prefix `rl` by default):

      docker compose -f deploy/docker-compose.yml exec redis redis-cli DEL "rl:admin-login:email:$(printf %s 'you@example.com' | tr A-Z a-z | sha256sum | cut -d' ' -f1)"

  The per-IP counter is `rl:admin-login:ip:<client ip>`. Clear only after confirming the attempts were the admin's own.
- **Disable an admin** (lost phone, leaver): `update platform_admins set status = 'disabled' where email = '…';` as the
  owner (`docker compose -f deploy/docker-compose.yml exec postgres psql -U postgres mudarris`). Access tokens stop working
  at once and refresh fails. To re-enrol a lost authenticator, delete the row as the owner
  (`delete from platform_admins where email = '…';`, sessions cascade; audit rows keep the id) and run the CLI again.

### Tenant pages (Task 7)
Bearer admin access token only (`@AdminAuthenticated()`); a staff token or no token is `401 unauthorized`. No cookie, so
no CSRF header. Errors are the usual `{error:{code,message}}`; a query or body that fails validation is `400 validation_failed`.

| Route | Answer |
|---|---|
| `GET /admin/stats` | `{tenantsByStatus:{trial,active,past_due,suspended}, signups7d, signups30d, activeStudentsTotal}` |
| `GET /admin/tenants?q=&status=&page=1` | `{items:[{id, slug, displayName, status, createdAt, ownerEmail, staffCount, activeStudents, lastActivityAt}], total, page}`; 25 per page, newest first. `q` matches display name (whichever way أ, ة and ى are written), slug, owner email or the owner's number, however it is typed (`%` and `_` literal); `status` is one of the four statuses. `lastActivityAt` is the last command from an app or act of the staff in the log: not the server's jobs, not the admin's own acts |
| `GET /admin/tenants/:id` | the list fields plus `honorific, ownerPhone, contactedAt, steps, reached, groupsActive, studentsTotal, familyDevices, pendingRegistrations, staff:[{email, role, status}]`; `404 not_found`. `ownerPhone` is the number given at sign-up, else the one on his page |
| `GET /admin/newcomers` | `{steps, items:[{id, displayName, honorific, ownerEmail, ownerPhone, createdAt, lastActivityAt, contactedAt, reached}]}`: the teachers of the last 30 days (trial or active) who have not reached all five first steps, newest first |
| `POST /admin/tenants/:id/contacted` | empty body → `200 {contactedAt}`: the admin opened a message to the teacher from the panel (WhatsApp or mail; the server sends nothing). Audited as `admin.teacher_contacted` |
| `GET /admin/tenants/:id/audit?before=&limit=50` | `{items:[{id, createdAt, actorType, actorId, actorEmail, action, entity, entityId, data}], nextBefore}`, newest first; `limit` 1..100; pass `nextBefore` back as `before` (opaque `<ISO µs>~<id>`; a plain ISO timestamp also works); `nextBefore: null` on the last page. `actorEmail` names the platform admin who acted (null for anyone else, and for the shared API token). Keys in `data` that look like credentials (`password`, `secret`, `token`, `hash`, ...) or exam answer keys (`correctOptions`, `acceptedAnswers`) come back as `"[redacted]"` at any depth |
| `POST /admin/tenants/:id/status` | body `{status:'active'|'suspended', reason}` (reason 3..500 chars) → `200 {id, status}`; `409 no_change` if already in that status; `trial`/`past_due` are refused (`400`, billing owns them in Phase 6) |
| `POST /admin/tenants/:id/password-link` | empty body → `200 {email, link, expiresAt}`: a new-password link for the owner, for a teacher the email does not reach. One use, 24 hours, and an older link stops working. **Whoever holds it can open the account**: the answer is the only place it appears (`no-store`, never logged), and `admin.password_link_issued` records who asked for it |

- **Suspend** is read-only with all data kept. In Phase 5 it closes the public registration form and submissions (404),
  shows the page with `registrationOpen:false` and drops the page from the sitemap (the API memoises the sitemap for up to
  10 minutes). Family reads, sync commands and jobs keep working; command-level limits come in Phase 6. **Restore** sets
  `active`. Both are audited as `admin.tenant_status_changed` (actor `admin`, the admin id, `{before, after, reason}`) in the
  tenant's own audit log.
- **Audit data is sensitive.** A tenant's `audit_log.data` can hold student names, phones and money amounts. Only a platform admin
  reads it through the viewer (collapsed by default in the UI); do not copy it into tickets or chat. The viewer redacts credential and
  answer-key keys only, not personal data.
- **How the cross-tenant reads work:** the app role stays under RLS. The list, detail, stats, new teachers and a teacher's use of his
  plan come from `SECURITY DEFINER` functions owned by the migrating role (migrations `0036`, `0053` and `0054`:
  `admin_list_tenants`, `admin_tenant_detail`, `admin_platform_stats`, `admin_newcomers`, `admin_owner`, `admin_last_activity`,
  `admin_usage`; `search_path` pinned, `EXECUTE` revoked from `PUBLIC`, granted to `mudarris_app`) that return counts and
  tenant/staff identity only (the owner's own number included), never student names, phones or money. The audit viewer and the status
  change run inside `withTenant(id)`. **Never open a big table to the admin with a second policy:** the two are joined by OR, no index
  serves them, and every query of every teacher on that table reads all teachers' rows (`students` did until `0054`). A test in
  `test/db/migrate.e2e-spec.ts` refuses it.
- **A teacher who writes that he forgot his password:** search for him by the number he writes from. If it is not the number on his
  page of the panel, send the link to the registered number anyway, never to the one that asked.

## Guardian's consent
`/admin/consent` («موافقة ولي الأمر») holds the text a guardian agrees to before a student's data is kept, and the switch.
**Nobody is asked anything until it is turned on**, and the text that comes with the system (version 1) is a draft for the
lawyer. Turned on:

- the registration form on every teacher's page needs the guardian's name and his yes;
- the family app shows the text to each guardian who has not agreed, once every time it opens; «مش دلوقتي» closes it, and the app
  works the same without an answer;
- in the teacher app, the student's «العائلة» tab says where the guardian stands, sends him the link (`/parent#<code>`), and
  records a signed paper (`/consent` prints one) or a consent taken back; «رسائل واتساب» counts who is missing and sends to them
  one by one.

Existing students keep working either way: what a missing consent means for them is for the lawyer to say.

A text is never edited. «غيّر النص» adds a version, and its tick decides whether those who agreed before are asked again: yes when
what is done with the data changes, no for a corrected word. Every yes is a row in `guardian_consents` (who, when, from where, to
which version), and the app role can only add to it. Each change of the text or the switch is audited (`admin.consent_text_added`,
`admin.consent_switched`) with its reason.

| Route | Answer |
|---|---|
| `GET /admin/consent` | `{asked, version, acceptedFrom, text, texts:[{version, text, createdAt}], history}`; `acceptedFrom` is the oldest version whose consent still counts |
| `POST /admin/consent/texts` | body `{text, askAgain, reason}` (text 80..8000 characters): the next version; `409 no_change` for the same text |
| `PUT /admin/consent` | body `{asked, reason}`: the switch; `409 no_change` when it stands there already |

Same callers as the billing pages: a signed-in admin, or the shared token for scripts.

## Erasing and copies of the data
What the data law and the privacy page promise, and who does it:

- **A copy.** «الإعدادات» > «بياناتك» in the teacher app gives him everything he keeps here as one Excel file (`GET /account/export`:
  the owner, or whoever has `manage_backup`; six an hour).
- **A student.** The teacher erases him from the delete dialog, «امسح بياناته نهائيًا» (`student.erase`, the owner only). The name,
  numbers, attendance, results, codes and consent go at once, from his phones too; invoices and payments stay without a name.
- **A teacher.** He asks from the same page with his password (`POST /account/erasure`). Nothing goes yet: `/admin` lists who is
  waiting, and `mudarris erase-teacher` on the server does too. Talk to him first (he may only want to stop paying), let him take his
  copy, then `mudarris erase-teacher <his e-mail>`: it says who he is and asks before it erases. The API cannot do this itself.
  What he paid the platform stays (sum, plan, day), without his name.
- **By letter or phone,** from somebody who does not have the app any more: check who he is, then the same command.

The law gives six working days to answer any of these (article 32), and a leak has to reach the Data Protection Centre within 72 hours
and whoever it touches within three days after that (article 7). `/privacy` says both.

The files go in the retention job, within six hours of either. Backups keep whoever was erased until they are forgotten (eight weeks,
"Backups"), and `mudarris restore` erases again whoever was erased since. **On a new server it cannot know**: what was erased after the
last backup has to be erased again by hand, so keep the letters of the last day. `erasures` holds the list (ids and dates only).

## Push and email setup (Phase 2d)

Contract: `docs/NOTIFICATIONS.md`. Tests never touch the network; the providers below only run in a real deploy.

### Push (FCM)
**Until this is set up** (`PUSH_PROVIDER=log`) deliveries are only logged (the API warns at boot in production) and nothing reaches a
phone by itself. Notifications inside the apps work either way.

1. In the [Firebase console](https://console.firebase.google.com) make a project (free, no Analytics). Add two Android apps to it,
   `online.mudarris.teacher` and `online.mudarris.family`; skip the steps it shows after each. Then download `google-services.json`
   once: it has both.
2. **For the apps:** in the GitHub repository, Settings > Secrets and variables > Actions > Variables, add `GOOGLE_SERVICES_JSON` with
   what is in that file. «release» builds it in, so an app that is already installed needs the next version.
3. **For the server:** in Firebase, Project settings > Service accounts > Generate new private key. Copy that file to the server
   (`scp`), then as root `mudarris push <file>`: it checks the file, restarts the API with it, and puts everything back when the API
   does not run. Then delete the file, there and on your computer. `mudarris push off` stops it.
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
6. Rotating the key: create a new one in Firebase, `mudarris push <file>`, then delete the old one in Firebase.

### Email (Resend, password reset)
**Until this is set up** (`EMAIL_PROVIDER=log`) nothing is mailed, and nobody is told to wait for a mail: «نسيت كلمة السر» leads to
`/contact`. The teacher writes to you, and you give him a link from his page in `/admin`, «رابط كلمة سر جديدة» (make sure that it is
him: it opens his account). An assistant does not need you: his teacher gives him a new password from «المساعدين» in the app.

1. In Resend, add and verify the domain `mudarris.online`: publish the SPF and DKIM DNS records it gives you (and a DMARC record).
2. Create an API key with «Sending access», then on the server, as root, `mudarris mail`: it asks for the key and restarts the API with
   it (`mudarris mail off` stops it). The sender is `EMAIL_FROM` in `deploy/.env`.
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
- [ ] `smoke.sh` ends with `SMOKE PASSED` (includes the password-reset request check). In production run it as the
      smoke tenant (`SMOKE_EMAIL`/`SMOKE_PASSWORD`); the Phase 5 signup changes to the script were only checked
      statically (`bash -n`), so the first VPS run is their real test.
- [ ] No `*_ENABLED=false` left over from debugging (`PUSH_WORKER_ENABLED`, `SUMMARY_JOB_ENABLED`, `RETENTION_JOB_ENABLED`).

## Deploy an update / migrate
`mudarris update` (a backup, `git pull`, build, start, smoke test; back to the images before it when the new ones do not start). By
hand it is `git pull && docker compose -f deploy/docker-compose.yml up -d --build`. The `migrate` service re-runs on every `up`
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
production.

- **On this server** (what `setup` does): the `files` service, a small S3 server on the machine's own disk
  (`COMPOSE_PROFILES=files`), reached by phones at `https://files.mudarris.online` through Caddy, which lets signed links to a photo
  through and nothing else. The nightly backup takes the photos too, and `mudarris check` warns when the disk passes 85%.
- **In a bucket elsewhere:** empty `COMPOSE_PROFILES`, `FILES_DOMAIN` and `S3_PUBLIC_ENDPOINT`, fill the other `S3_*` values, `up -d`.
  Keep the bucket private, with no public ACL, and back it up with the provider's versioning. Moving over: copy the volume
  into the bucket first (`aws s3 sync` between the two endpoints), then switch; the keys (`t/<tenantId>/...`) stay the same.

## Billing (Phase 6)
Subscriptions, Paymob payments, dunning, referrals and the admin API. Design: `docs/superpowers/specs/2026-12-04-mudarris-growth-design.md`. Env keys: `apps/api/.env.example`.

### Plans and prices
Plans live in the admin site, «الباقات» (`/admin/plans`): names, prices, limits, the recommended one, whether the website shows prices, and the free trial. The server, the teacher app, the website and the emails all read them from there. Never edit `plans` or `billing_settings` by hand: devices, the audit log and the website would not hear of it.

| Change | Teachers who subscribe from now on | Teachers already on the plan |
|---|---|---|
| Price | at once | from their next renewal. Paid periods, open payment links and an amount already written to a teacher (the reminder, its link and the card charge after it, kept as `renewal_quoted`) stay as they were |
| Name, limits | at once | at once, on their devices with the next sync. Nobody loses a student: a teacher above a lowered limit just cannot add more, and lowering one below what somebody uses asks for a second yes |
| Hide | cannot choose it | keep it; whoever paid for it keeps renewing it |
| Trial length or plan | at once | running trials keep theirs (`extend-trial` changes one teacher's) |

- To raise a price for new teachers only: hide the plan and add another with the same name.
- A price agreed with one teacher: add the plan hidden, then record the payment on it from the teacher's page.
- A plan is hidden, never deleted: subscriptions and payments point at it.
- «اعرض الأسعار» is about the website only; the app always shows the plans to a signed-in owner.
- The website keeps the plans for 5 minutes and drops them when an admin saves on the site. After a change by API, give it those 5 minutes.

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

Types worth knowing: `webhook_received`, `webhook_unknown_order` (tenant NULL; callback named no known payment, check the order id), `card_token_pending` / `card_token_received` / `card_token_attached`, `dunning_action`, `reconcile_checked`, `referral_resolved`, `referral_side_skipped`, `plan_change_scheduled` / `plan_change_dropped`, `renewal_quoted` (what a renewal costs, fixed the first time we tell the teacher), `admin_alert` (needs a human: amount mismatch, unresolved charge, missing encryption key). Payloads never contain card tokens or PAN; if you ever find one, treat it as an incident.
Payments: `billing_payments` (status `pending|success|failed|refunded`, `raw` scrubbed).

### Reconcile a stuck payment
1. List: the admin site, «الاشتراكات والمدفوعات» with the status «معلّقة» (its «راجع» button does step 2), `GET /admin/billing/payments?...` or `select * from billing_payments where status = 'pending' order by created_at`.
2. Wait for the job (30 minutes), or force: `POST /admin/billing/payments/:id/reconcile` with `{ "reason": "..." }`. It asks the gateway; for a `charge:` payment the gateway cannot answer, check the Paymob dashboard by merchant order id and send `{ "resolution": "success" | "failed", "reason": "..." }` (reason mandatory; `resolution` is optional and only for payments the gateway cannot answer). The settlement and its audit row are one transaction.
3. Never edit `billing_payments` or `subscriptions` by hand.

### Admin API
Day to day, use the admin site: a teacher's page has their subscription (record a payment, extend a trial, free months), `/admin/billing` has revenue, who to call and the payments, `/admin/plans` the plans and the trial, `/admin/referrals` the held rewards. Every change is audited under the admin who made it.

The same routes take the shared token for scripts: header `Authorization: Bearer <ADMIN_API_TOKEN>` (constant-time; optional: without it only signed-in admins get in; throttled per IP; its changes are audited with no name). Rotate by editing `deploy/.env` and `up -d api`. Routes: `GET /admin/billing/tenants`, `GET /admin/billing/tenants/:id` (billing view; the plain `/admin/tenants*` reads are the Phase 5 admin pages, admin JWT), `GET /admin/billing/due`, `GET`/`POST /admin/plans`, `PUT /admin/plans/:code` (the whole plan; `confirm: true` is the second yes), `GET`/`PUT /admin/billing/settings` (trial, prices on the website), `POST /admin/tenants/:id/{suspend,restore,extend-trial,grant-months,record-payment}`, `GET /admin/metrics/{mrr,funnel}`, `GET /admin/referrals`, `POST /admin/referrals/:id/resolve`, `GET /admin/billing/payments`, `POST /admin/billing/payments/:id/reconcile`, `GET`/`PUT /admin/contact`. Every mutation requires `reason` (1..500 chars) and is audited.

### Manual grant (beta teachers, goodwill)
    curl -X POST https://api.mudarris.online/admin/tenants/<tenant-id>/grant-months \
      -H "Authorization: Bearer $ADMIN_API_TOKEN" -H 'Content-Type: application/json' \
      -d '{"months": 3, "reason": "beta program"}'
A tenant in trial or suspended gets credit months instead of an immediate extension; read the response. `extend-trial` takes `{ "days", "reason" }`.

### A teacher who paid outside the site (cash, a transfer)
On the teacher's page: «تسجيل دفعة». It works while online payments are closed, charges the plan's list price, follows checkout's rules (limits, no lower plan inside a paid period) and is a normal payment from there on: activation, MRR and the referral reward. The form carries one payment id, so pressing twice records one payment. By API: `POST /admin/tenants/<id>/record-payment` with `{ "paymentId": "<new uuid>", "planCode", "interval": "month"|"year", "method": "cash"|"bank_transfer"|"instapay"|"wallet", "reason" }`; keep the same `paymentId` when you retry. There is no undo: a payment recorded by mistake is corrected by suspending the teacher or by support, never by editing the tables.

### `BILLING_ENC_KEY` rotation
Saved card tokens are AES-256-GCM encrypted with this key. There is no re-encrypt script. Rotating (or losing) the key makes every stored card undecryptable, so renewals cannot auto-charge: affected teachers must re-add a card by paying once through checkout (they get the normal reminders; subscriptions stay valid until their period ends). Only rotate after a suspected leak, announce it, and expect a wave of manual renewals. A missing key makes card-token callbacks fail with 500 `billing_not_configured` (Paymob retries) and logs at error level.

### Before payments open (`BILLING_GATEWAY=off`)
Production starts without Paymob: `off` needs no Paymob value. Checkout answers `503 payments_closed`, saved cards are not
charged, webhooks are refused, and the billing job does not run, so no trial expires, nobody is suspended and no trial email
goes out. Everything else works. The API logs a warning at boot while it is on. The app does not count the trial's days down and
offers no subscription; its page says that payments are not open yet and leads to `/contact`. A teacher who outgrows the trial's
plan writes to you there: record a payment on a bigger plan, or raise the limit of the trial's plan in `/admin/plans`.

**When you switch to `paymob`, the first job run (2 minutes after boot) suspends every trial that has already ended**,
and starts reminding (then suspending) those whose recorded payment ran out. Give them time first: `/admin/billing`
lists both under «محتاجين متابعة», and each teacher's page has «مدّ التجربة» and «تسجيل دفعة». By hand:
`POST /admin/tenants/<id>/extend-trial` (body `{"days":14,"reason":"payments opened"}`) for each of:

    select tenant_id, trial_ends_at from subscriptions where status = 'trial' and trial_ends_at <= now() + interval '14 days';

### Going live
1. Complete every section of `docs/PAYMOB_VERIFICATION.md` on staging with sandbox keys, and record the sign-off.
2. Generate `BILLING_ENC_KEY` (`openssl rand -base64 32`) and `ADMIN_API_TOKEN` (`openssl rand -hex 32`); put live Paymob values, `PUBLIC_BASE_URL` and the live callback URLs (dashboard) in place. Back up `deploy/.env`.
3. Take a backup (`deploy/backup/backup.sh`) and deploy; migrations 0031 (billing tables, RLS platform policy) and 0032 (admin read policies) run with `migrate`.
4. Only then set `BILLING_GATEWAY=paymob` and `up -d api`. The API refuses to boot if any Paymob key, integration id, `BILLING_ENC_KEY` or `PUBLIC_BASE_URL` is missing.
5. Make one real low-value payment per method, confirm `billing_events` shows the full chain and the subscription extends once.
6. Watch `billing:` log lines and `admin_alert` events for the first week.
7. Show the prices on the website: `/admin/plans`, «اعرض الأسعار» (the trial emails link to `/pricing`).
Going back: set `BILLING_GATEWAY=off` (nothing is charged, expired or suspended while it is off). `fake` is refused in production.

### Tests that need a database
These DB-backed specs were written without a Postgres to run them on. They ran for the first time on 2026-12-22
(`docs/decisions/finish-pass-rulings.md`) and now run in the `api` workflow on every push, with the rest of the e2e suite:

    pnpm test:e2e test/billing test/admin test/jobs/billing-job.e2e-spec.ts \
      test/sync/protocol-doc.e2e-spec.ts test/db/migrate.e2e-spec.ts

The storage contract suite runs in the same workflow against an S3 server (versitygw). Run it once against the real bucket
too, before the first exam; still to run at all is `PAYMOB_VERIFICATION.md` (needs the merchant sandbox).

    S3_TEST_ENDPOINT=https://<endpoint> S3_TEST_BUCKET=<bucket> S3_TEST_ACCESS_KEY_ID=<id> S3_TEST_SECRET_ACCESS_KEY=<secret> \
      pnpm test:e2e test/storage/s3-contract.e2e-spec.ts

## Rollback
Migrations are forward-only. Roll the code back by checking out the previous tag/commit and `up -d --build`
(only safe if no destructive migration shipped in between). For a bad migration, restore the pre-deploy backup
(see `deploy/backup/restore.md`, section 3). Take a manual backup (`deploy/backup/backup.sh`) before every deploy that adds migrations.

## Rotate secrets
- `JWT_SECRET`: edit `deploy/.env`, `up -d api`. All access tokens become invalid (users re-login via refresh/login).
- `ADMIN_JWT_SECRET`: edit `deploy/.env`, `up -d api`. Admin access tokens become invalid; the admin pages refresh with the cookie (sessions survive).
- `CODE_ENC_KEY` also encrypts the admin TOTP secrets: rotating it breaks every admin's second factor (re-create the admins).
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
Every night at 03:15 (`/etc/cron.d/mudarris`): the database, the exam photos kept on the server and `deploy/.env`, encrypted, into the
restic repository `RESTIC_REPOSITORY` (`deploy/backup/backup.sh`). Kept: the last ten, 14 days, 8 weeks. Every Friday the newest one is
put in a spare database and counted (`mudarris restore-test`). `mudarris status` and the outside watcher say when either fails.

- **A second place.** `setup` starts with a folder on the same server (`/var/backups/mudarris`). For a bucket, set
  `RESTIC_REPOSITORY=s3:https://<endpoint>/<bucket>` and `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` in `deploy/.env` and run
  `mudarris backup`. Without one, copy the folder to a computer of yours now and then; it is encrypted:
  `scp -r root@<server>:/var/backups/mudarris ~/mudarris-backups`.
- **After a mistake:** `mudarris restore` (or `mudarris restore <snapshot id>` from the list it shows). It checks the backup first, backs up
  what is there now, puts the database and the photos of the same night back, and starts again.
- **The server is gone:** on a new one, clone the repository, put your copy of `deploy/.env` in place (and the backups folder back in
  `/var/backups/mudarris` when they were not in a bucket), run `mudarris setup`, then `mudarris restore`, and point the DNS records
  at the new address.
- What was entered since the last night is lost (RPO about 24 h). By hand, step by step: `deploy/backup/restore.md`.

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

One upload key signs both apps. Release builds read `apps/<app>/android/key.properties`; without it a release build fails on purpose
and never falls back to debug signing (`apps/<app>/android/app/build.gradle.kts`).

**Once, on your own computer** (it needs any Java or Docker, and the GitHub CLI signed in):

    git clone https://github.com/MahmoodMakhloof/mudarris && cd mudarris
    bash apps/tool/make_signing_key.sh

It makes the key and its password in `~/mudarris-keys` and stores both, encrypted, in the repository's secrets
(`ANDROID_KEYSTORE_B64`, `ANDROID_KEYSTORE_PASSWORD`). **Copy that folder to a second place the same day.** An installed app only takes
updates signed with the same key: without it every teacher and parent has to delete the app and install another one.

### Google has to know who makes them
From January 2027 Google spreads a rule to every country, first in the big app stores and within months for every other source, a
website too: an app installs the usual way only when its maker has shown who he is and has registered it
([developer.android.com/developer-verification](https://developer.android.com/developer-verification/guides)). Ours come from our own
download page. Without this a teacher would need a way made for experts, with a day of waiting in it. **Do it before anybody installs
the apps**: a name no phone has seen yet needs only the key's SHA-256; later Google also wants an APK made for the purpose.

1. Open a [Google Play Console](https://play.google.com/console) account (25 dollars, once) and verify the identity. It registers what
   is given outside Play as well, and it is needed for Play anyway. For a company it asks for a D-U-N-S number, which is free and can
   take four weeks.
2. On its page «Android developer verification», register `online.mudarris.teacher` and `online.mudarris.family`, each with the
   SHA-256 that `make_signing_key.sh` prints (run it again to see it: the key stays as it is).

When the apps go on Play later, give Google this same key (Play App Signing, «use an existing key»). With a key of Google's own, the
app from Play and the one from the download page are two different apps to a phone, and nobody goes from one to the other without
deleting it.

### A new version of the apps
GitHub > Actions > «release» > Run workflow, with the version (three numbers, always higher than the last). It builds both apps from
`main`, signs them, and makes a GitHub release with:

- an APK of each for the download page (one file for 32 and 64 bit phones) and `manifest.json`, which the server fetches within the
  hour (`mudarris apps` fetches it now);
- a bundle (`.aab`) of each for Google Play.

The apps read the same `manifest.json` when they open and when they come back to the front, at most twice a day. An older one shows
«فيه نسخة جديدة من التطبيق» on the home page with a button to the download page; the user can close it. One older than
`apps/min-build.json` says «النسخة دي قديمة ولازم تتحدّث» instead, which cannot be closed but never blocks a teacher in the middle of a
class. Raise a number there (to the build number of the version that replaces it) only when an old version must not stay in use.

By hand: `apps/tool/build_release.sh <teacher|family>` with `key.properties` in place (`storeFile`, `storePassword`,
`keyAlias=mudarris`, `keyPassword`; never commit it or a `*.jks`, both are in `.gitignore`). `--dry-run` prints the commands. Push needs
the four `FCM_*` values, which `apps/tool/fcm_env.sh <app> < google-services.json` prints.

The device checklists: [TEACHER_SMOKE.md](TEACHER_SMOKE.md), [FAMILY_SMOKE.md](FAMILY_SMOKE.md).

## Known hardening items (later)
- Migrations currently run as the postgres container superuser, which creates `mudarris_app`. Later: a dedicated non-superuser owner role
  owns the schema and the SECURITY DEFINER functions. Under FORCE ROW LEVEL SECURITY a non-superuser owner cannot read tenant-less
  audit rows without an explicit policy, so that change needs a policy review.
- `ALTER ROLE ... PASSWORD` can appear in Postgres server logs if `log_statement` is `ddl` or `all`; keep it at `none`/`mod` or use a pre-hashed password.
- WAL archiving / PITR (RPO is 24h with nightly dumps). Redis is persisted (AOF) but holds only rate-limit counters.

- Slug rename squatting is capped: one tenant holds at most 3 old slugs at a time (`MAX_HELD_SLUGS`); a further rename away is `409 slug_change_limit` until a hold expires (90 days), and taking back one of its own held slugs is always allowed.
- Admin login lockout: the per-email throttle (5 / 10 min) also locks the real admin while someone hammers their email. Clear the key as
  documented under "Platform admin" after confirming the attempts were not theirs.
- `mudarris_app` can reach the admin tables (platform_admins, platform_admin_sessions) at the grants listed under "Platform admin"; this
  is an accepted risk (the API is the only client and the admin secrets are encrypted or hashed), revisit with the non-superuser owner role.
- `POST /profile/media` is buffered by the API before authentication; Caddy caps the body at 1.5 MB (1572864 bytes) so an anonymous
  caller cannot send more.
- `contactPhone` is public on the teacher page by design; add a hint in the teacher editor that it is shown to everyone.

## Status
| Item | State |
|---|---|
| Image build, local compose, `smoke.sh` | Done 2026-11-29 (local) |
| Local restore drill | Done 2026-11-29: `tenants` 3/3, `staff_users` 3/3, `students` 2/2 (prod vs scratch DB), PASS |
| Set up, smoke, photos, backup, restore, update, going back | Done 2026-12-24 on an empty machine, by the one command, for every change (`deploy` workflow) |
| The real server and domain | PENDING: owner to provide the server and the four DNS records |
| Privacy and terms | Written 2026-12-24 from what the system does, as drafts («مسودة»). PENDING: the lawyer's changes, who runs the platform, the server's country (step 1 of "First deploy") |
| Data licence | PENDING: owner and a lawyer |
| Guardian's consent | Ready and switched off: the lawyer's text goes into `/admin/consent`, then the switch |
| Erasing a student or a teacher, and a copy of the data | Done 2026-12-24 ("Erasing and copies of the data"); erasing and restoring run on an empty machine for every change |
| Signed Android apps | Ready (`release` workflow). PENDING: the owner makes the key once, on his own machine ("Android signing") |
| Apps registered with Google | PENDING: the owner's developer account; the rule spreads worldwide from January 2027 ("Android signing") |
| Both apps in use | Walked through on virtual phones, Android 7 and 15, for every change (`device` workflow). PENDING: real phones ([TEACHER_SMOKE.md](TEACHER_SMOKE.md), [FAMILY_SMOKE.md](FAMILY_SMOKE.md)) |
| A number for whoever is stuck | Ready: `/contact` on the website, opened by both apps. PENDING: the owner puts his WhatsApp number in `/admin/contact` |
| Alarm when the server is down | Ready (`watch` workflow): add the variable `WATCH_DOMAIN` once the domain points at the server |
| Notifications on the phones | Ready ("Push"). PENDING: the owner's Firebase project, then one push to a real phone |
| Restore drill on the VPS | Every Friday by itself (`mudarris restore-test`); record the first result here |
