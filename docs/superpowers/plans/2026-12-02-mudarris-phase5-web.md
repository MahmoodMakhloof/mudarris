# Mudarris Phase 5: Web (mudarris.online) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `mudarris.online` is served from our own VPS behind Caddy. It covers:
- premium Arabic-first RTL marketing and pricing pages;
- teacher self-sign-up;
- a public SSR teacher page at `/<slug>` that the teacher customises in a web editor;
- a registration form with Turnstile and the existing server rate limits;
- a password-reset page;
- an APK download page;
- the platform admin (tenants, usage, suspend/restore, audit viewer).

It also adds the API endpoints these surfaces need.

**Architecture:**
- **Next.js 16 (App Router), `output: 'standalone'`, `apps/web`.** It runs as a `web` container in `deploy/docker-compose.yml`.
- **Caddy routing on one origin.** Caddy serves `mudarris.online`:
  - `/api/*` is proxied to `api:3000` with the prefix stripped;
  - `/downloads/*` is a static file server (APKs);
  - everything else goes to `web:3000`.

  The browser therefore talks to the API **same-origin**: no CORS, `connect-src 'self'`, and the session cookies are first-party. `api.mudarris.online` stays for the mobile apps.
- **Who calls the API from where:**
  - Server components call the API over the internal network (`API_INTERNAL_URL=http://api:3000`), and only for public, cacheable reads.
  - Every mutating or rate-limited call (sign-up, login, registration, reset, editor saves, admin) goes **from the browser to `/api/...`**, so the API's per-IP limits see the real client IP (one proxy hop, `TRUST_PROXY=1`, unchanged).
- **Teacher pages** are ISR (`revalidate = 60`) with on-demand revalidation after an editor save. Images are served by the API from object storage under the same origin.
- **OG images** are rendered by `@resvg/resvg-js` from SVG whose Arabic text is shaped by HarfBuzz (`@mudarris/brand` `shapeToPaths`, Phase 0). Satori/`next/og` is not used, because it does not shape Arabic.
- **Sessions:**
  - The staff access token is kept in memory only.
  - The refresh token is an HttpOnly cookie set by new `/auth/web/*` API routes, scoped to `Path=/api/auth/web`.
  - The platform admin has its own table, JWT secret, TOTP and cookie.

**Tech Stack:**
- Web:
  - `next@16`, `react@19.2`, `tailwindcss@4.1` with `@tailwindcss/postcss`, and `@mudarris/tokens` (`tokens.css` with its `@theme` block);
  - `@mudarris/brand` (logo SVGs and `shapeToPaths`), `@resvg/resvg-js` and `zod@4`;
  - tests: `vitest@4`, `@testing-library/react`, `happy-dom` and `@playwright/test` (Chromium headless shell only).
- No UI kit, no state library, no analytics, no Supabase.
- API: the existing NestJS 11, Kysely, Postgres 17, Redis and zod 4 stack, with no new runtime dependency (TOTP is implemented with `node:crypto`).

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md`:
- §3.1 (teacher self sign-up on mudarris.online; platform admin = email + password + TOTP; staff password reset by email link);
- §3.3 (web surfaces; parent web portal dropped);
- §3.4 (teacher page: slug rules, customisation, registration abuse protection, SSR + OG per teacher);
- §8 (tenant lifecycle; admin: tenants, subscriptions, suspend/restore, usage stats, audit viewer);
- §8b (brand).

Roadmap row 5. Depends on Phase 0 (`2026-12-02-mudarris-phase0-brand-tokens.md`: `@mudarris/tokens`, `@mudarris/brand`, `docs/brand/screens/teacher-page.html`) and on Phase 2 (done).

## Global Constraints

- **Hosting:** same VPS, `deploy/docker-compose.yml` + `deploy/Caddyfile`, no Vercel. Images are built on the VPS (`docker compose build`), so native modules (`@resvg/resvg-js`, `argon2`) match the server's arch and libc.
- **Language and direction:** `<html lang="ar" dir="rtl">` everywhere. CSS uses logical properties only. Copy is Arabic (Egyptian register for UI, as in `docs/brand/ui-direction.html`), and Latin appears only for the `MUDARRIS` tagline, emails and URLs.
- **Look:** tokens only, from `@mudarris/tokens/tokens.css`. No raw hex in `apps/web/src` outside `src/app/globals.css`'s import line; this is enforced by a test. Gold is only for key numbers, the primary action and the active state. Light and dark follow `prefers-color-scheme`. The teacher accent applies only inside `/<slug>` via `data-accent`.
- **Fonts:** El Messiri 600/700 and IBM Plex Sans Arabic 400/500/600/700, self-hosted from `packages/mudarris_design/fonts/` via `next/font/local`. No request to Google or to any third party on any page, except Turnstile on `/signup` and `/<slug>/register`.
- **Security headers** (from `src/lib/security-headers.ts`, applied in `next.config.ts` `headers()`):
  - all pages:
    - `Content-Security-Policy: default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self'; connect-src 'self'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'`
    - `Referrer-Policy: strict-origin-when-cross-origin`, `X-Content-Type-Options: nosniff`, `Permissions-Policy: camera=(), microphone=(), geolocation=()`
    - `Strict-Transport-Security: max-age=31536000; includeSubDomains`
  - `/signup` and `/:slug/register` add `https://challenges.cloudflare.com` to `script-src` and `frame-src`.
  - `/dashboard/:path*` and `/admin/:path*` add `X-Robots-Tag: noindex, nofollow` and `Cache-Control: no-store`.
- **Password reset page (owner decision, verbatim):**
  - path `/reset-password`, with the token in the URL fragment (`#token=…`, as the API already sends: `${APP_WEB_URL}/reset-password#token=${token}`);
  - the page reads the fragment, then immediately calls `history.replaceState(null, '', '/reset-password')`;
  - headers: `Referrer-Policy: no-referrer` and `Cache-Control: no-store`;
  - no third-party scripts (the CSP above, without the Turnstile additions);
  - it POSTs `{token, newPassword}` to `/api/auth/password-reset/confirm`, which returns `204` on success and `400 invalid_token` on failure.
- **Slugs:** `^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$` (the existing API rule; the column is `citext`). Reserved words live in `apps/api/src/settings/reserved-slugs.json`, the one list read by both the API and the web tests. Every top-level route segment of `apps/web/src/app` must be in it (a test enforces this).
- **Billing is out of scope** (Phase 6). The pricing page is content only. `tenants.status` is changed by the admin. In Phase 5, `suspended` closes registration and the public form; command-level limits come in Phase 6.
- **API conventions (unchanged):**
  - errors are `{error:{code,message}}`;
  - every new route is fail-closed (`@Public()` only where stated);
  - RLS via `withTenant`; synced-table writes via `SyncWriter.run`; audit via `AuditService.record`.
- **Migrations:** `0031_teacher_page.sql` and `0032_platform_admin.sql`. Renumber to the next free number at execution time if parallel plans took these.
- **Dependencies:** `apps/web` production dependencies are limited to `next`, `react`, `react-dom`, `@mudarris/tokens`, `@mudarris/brand`, `@resvg/resvg-js` and `zod`. Each extra one needs a line in the task's commit body saying why.
- **Disk:** pin `@playwright/test` to the release whose `chromium-headless-shell` build is already cached in `~/Library/Caches/ms-playwright` (`chromium_headless_shell-1228`), and run `playwright install --only-shell chromium` only if missing. No Firefox or WebKit.
- **Copy files:** marketing, pricing and legal copy lives in `apps/web/src/content/*.ts`, typed, so the owner edits text without touching components.

## Review Focus

1. **Registration silently dropped for fast or stale forms.** The API returns `202 received` but stores nothing when the form token is under 4 s old (bot rule). After a 2 h expiry, a refetched token is again under 4 s old. The form must hold submit until 4.5 s after the token was issued, and on `formToken` expiry it must refetch, wait, then resubmit once (Task 13 tests both).
2. **Refresh-token rotation across tabs.** Two tabs refreshing at once can present an already-rotated cookie and log the teacher out. The client serialises refresh with `navigator.locks.request('mdr-refresh', …)`, falls back to a `BroadcastChannel('mdr-auth')` leader, and shares the new access token (Task 11).
3. **Odd slugs and paths.** Uppercase, Arabic, percent-encoded, overly long or reserved paths, and an old slug after a rename. The rules: uppercase gets a 308 to lowercase, an old slug a 308 to the new one, everything else not matching the regex a 404, never a 500 (Tasks 3, 12).
4. **Uploaded media as an XSS vector.** An "image" that is really SVG or HTML would be served from our origin. The API sniffs magic bytes, accepts only PNG, JPEG and WebP, and serves them with `nosniff` and `Content-Security-Policy: default-src 'none'` (Task 2).
5. **Admin token confusion.** A staff JWT must never pass the admin guard, and an admin JWT must never pass the staff guard. Separate secrets, plus an explicit `typ` check in both guards (Task 6).

---

## API endpoints this phase adds (backend tasks 1–7)

| Route | Auth | Task |
|---|---|---|
| `GET /public/slug-available?slug=` | public, 30/min/IP | 1 |
| `PUT /profile/slug` (existing): records history, 90-day hold | staff `ManageSettings` | 1 |
| `profile.patch` gains `accent`, `pageShowSchedule`; `GET /profile` + feed gain `accent`, `pageShowSchedule`, `logoVersion`, `coverVersion` | staff | 2 |
| `POST /profile/media/:kind` (raw body), `DELETE /profile/media/:kind` | staff `ManageSettings` | 2 |
| `GET /public/t/:slug/media/:kind?v=` | public | 2 |
| `GET /public/t/:slug` (page read; `moved` for old slugs) | public | 3 |
| `GET /public/sitemap` | public | 3 |
| `/family/teacher` + `/family/home` `branding` filled | family | 3 |
| `POST /public/t/:slug/registrations` and `GET …/registration-form`: closed when tenant suspended | public | 4 |
| `POST /auth/signup`: Turnstile (when enabled), optional `slug`, `acceptTerms` | public | 4 |
| `POST /auth/web/signup`, `/auth/web/login`, `/auth/web/refresh`, `/auth/web/logout` | public + cookie | 5 |
| `POST /admin/auth/login`, `/admin/auth/refresh`, `/admin/auth/logout`; CLI `create-admin` | admin | 6 |
| `GET /admin/stats`, `GET /admin/tenants`, `GET /admin/tenants/:id`, `GET /admin/tenants/:id/audit`, `POST /admin/tenants/:id/status` | admin | 7 |

## File Structure

```
apps/api/
  migrations/0031_teacher_page.sql  migrations/0032_platform_admin.sql
  src/settings/reserved-slugs.json            (new; RESERVED_SLUGS imports it)
  src/settings/profile.service.ts|controller.ts|commands.ts   (modify)
  src/settings/profile-media.controller.ts  profile-media.service.ts  image-sniff.ts   (new)
  src/public/public.module.ts  public-page.controller.ts  public-page.service.ts  public-page.view.ts  (new)
  src/registrations/registrations.service.ts  (modify: suspended)
  src/auth/auth.controller.ts|auth.service.ts (modify: turnstile/slug/terms)
  src/auth/web-session.controller.ts  web-cookie.ts  csrf.guard.ts   (new)
  src/admin/admin.module.ts  admin-auth.controller.ts  admin-auth.service.ts  admin-jwt.guard.ts
      totp.ts  admin-tenants.controller.ts  admin-tenants.service.ts  create-admin.ts   (new)
  src/storage/object-store.ts + memory/s3 stores (modify: get, delete)
  src/family/views/teacher.view.ts            (modify: branding)
  src/app.setup.ts                            (modify: raw parser for /profile/media)
  test/public/*.e2e-spec.ts  test/admin/*.e2e-spec.ts  test/auth/web-session.e2e-spec.ts
apps/web/
  package.json  next.config.ts  tsconfig.json  postcss.config.mjs  vitest.config.ts  playwright.config.ts  Dockerfile
  src/app/layout.tsx  globals.css  not-found.tsx  healthz/route.ts  sitemap.ts  robots.ts
  src/app/(marketing)/page.tsx  pricing/page.tsx  privacy/page.tsx  terms/page.tsx  download/page.tsx
  src/app/(auth)/signup/page.tsx  login/page.tsx  forgot-password/page.tsx  reset-password/page.tsx
  src/app/dashboard/page.tsx  dashboard/editor-client.tsx
  src/app/admin/login/page.tsx  admin/page.tsx  admin/tenants/[id]/page.tsx
  src/app/[slug]/page.tsx  [slug]/register/page.tsx  [slug]/register/register-form.tsx
  src/app/og/[slug]/route.ts  web-api/revalidate/route.ts
  src/components/ui/*.tsx                     Button, Field, Card, Pill, Logo, Header, Footer, Dialog, EmptyState
  src/components/teacher-page/TeacherPageView.tsx
  src/lib/api.ts  session.ts  admin-session.ts  security-headers.ts  egypt.ts  labels.ts  turnstile.tsx  og.ts
  src/content/home.ts  pricing.ts  legal.ts
  test/*.test.ts(x)   e2e/*.spec.ts   e2e/mock-api.ts
deploy/docker-compose.yml  deploy/Caddyfile  deploy/.env.example  deploy/smoke.sh  docs/RUNBOOK.md   (modify)
.github/workflows/web.yml                     (new)
```

---

### Task 1: Shared reserved slugs, slug history and availability

**Files:**
- Create: `apps/api/src/settings/reserved-slugs.json`, `apps/api/migrations/0031_teacher_page.sql` (history part; Task 2 appends the profile columns to the same file)
- Modify: `apps/api/src/settings/profile.service.ts` (`RESERVED_SLUGS` = the JSON; `setSlug`), `apps/api/src/db/schema.ts`
- Create: `apps/api/src/public/public.module.ts`, `public-page.controller.ts` (the availability route only for now)
- Test: `apps/api/test/settings/slug.e2e-spec.ts`

**Interfaces:**
- `reserved-slugs.json`: a sorted array that keeps the 14 existing words and adds:
  `about, account, auth, blog, brand, careers, contact, dashboard, docs, download, downloads, faq, family, favicon, features, fonts, forgot-password, healthz, legal, logout, manifest, media, og, press, privacy, public, reset-password, robots, settings, sitemap, status, student, students, teacher, teachers, terms, web-api`.
- Migration:
  - `CREATE TABLE tenant_slug_history (old_slug citext PRIMARY KEY, tenant_id uuid NOT NULL REFERENCES tenants(id) ON DELETE CASCADE, changed_at timestamptz NOT NULL DEFAULT now());`
  - It is global (no RLS, like `tenants`), with `GRANT SELECT, INSERT, DELETE ON tenant_slug_history TO mudarris_app;`.
- `SLUG_HOLD_DAYS = 90`.
- `setSlug` changes:
  - When the tenant had a previous slug, it inserts that slug into history (upsert on `old_slug`, setting `tenant_id` and `changed_at`).
  - It deletes the history row of the new slug when that row is the same tenant's (reclaiming its own old slug).
  - It rejects with `409 slug_taken` when the new slug is in another tenant's history with `changed_at > now() - 90 days`. When that hold has expired, it deletes the row and proceeds.
- `GET /public/slug-available?slug=<s>` (`@Public()`, rate limit `slugcheck:ip:<ipBucket>` 30 per 60 s) returns `200 {slug, available: boolean, reason: null|'invalid'|'reserved'|'taken'}`.

- [ ] **Step 1: Write failing e2e tests:**
  - `setSlug a→b` writes a history row (`a`, tenant A).
  - Tenant B setting `a` within 90 days gets 409 `slug_taken`. With the clock 91 days later (inject `CLOCK`, or update `changed_at` directly in the test), it gets 200 and the history row for `a` is gone.
  - Tenant A setting `a` back gets 200 and the history row is removed.
  - `slug-available`:
    - `?slug=Admin` → `{available:false, reason:'invalid'}` (uppercase fails the regex before lowercasing; the web lowercases first);
    - `?slug=dashboard` → `reserved`;
    - a taken slug → `taken`;
    - a held slug → `taken`;
    - a fresh one → `available:true`;
    - the 31st call in a minute → 429.
  - A unit test: `reserved-slugs.json` is sorted, unique and lowercase.
- [ ] **Step 2: Run** `pnpm -C apps/api test:e2e -- slug`. Expected: FAIL.
- [ ] **Step 3: Implement** the migration, the `setSlug` changes and the public module/controller (`PublicModule` registered in `AppModule`).
- [ ] **Step 4: Run** `pnpm -C apps/api db:migrate && pnpm -C apps/api test:e2e -- slug && pnpm -C apps/api test`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(api): slug history with 90-day hold, availability check, shared reserved list`.

### Task 2: Teacher page fields and media (logo and cover)

**Files:**
- Modify: `apps/api/migrations/0031_teacher_page.sql` (append), `src/db/schema.ts`, `src/settings/profile.service.ts` (`SELECT_PROFILE`, `profileView`), `src/settings/profile.commands.ts`, `src/storage/object-store.ts`, `memory-object-store.ts`, `s3-object-store.ts`, `src/storage/tenant-storage.ts`, `src/app.setup.ts`
- Create: `src/settings/image-sniff.ts`, `profile-media.service.ts`, `profile-media.controller.ts`, and the public media route in `src/public/public-page.controller.ts`
- Test: `src/settings/image-sniff.spec.ts`, `test/settings/profile-media.e2e-spec.ts`, `test/settings/accents.spec.ts`

**Interfaces:**
- Migration (append): `ALTER TABLE teacher_profiles` adds:
  - `accent text NOT NULL DEFAULT 'champagne' CHECK (accent IN ('champagne','sapphire','emerald','ruby','amethyst','teal','copper','graphite'))`;
  - `page_show_schedule boolean NOT NULL DEFAULT true`;
  - `logo_sha256 text NULL CHECK (logo_sha256 ~ '^[0-9a-f]{64}$')`, `logo_type text NULL CHECK (logo_type IN ('image/png','image/jpeg','image/webp'))`;
  - `cover_sha256 text NULL`, `cover_type text NULL`, with the same checks;
  - `CHECK ((logo_sha256 IS NULL) = (logo_type IS NULL))` and the same pair check for cover.
- `ACCENTS` (in `profile.commands.ts`) = those 8 keys. `test/settings/accents.spec.ts` reads `../../../../packages/tokens/tokens.json` and asserts `Object.keys(teacherAccents)` equals `ACCENTS`.
- `profile.patch` gains `accent: z.enum(ACCENTS)` and `pageShowSchedule: z.boolean()`. `profileView` gains `accent`, `pageShowSchedule`, `logoVersion: logo_sha256?.slice(0,16) ?? null` and `coverVersion`. This is visible in the feed and in `GET /profile`.
- `ObjectStore` gains `get(key): Promise<{body: Buffer, contentType: string} | null>` and `delete(key): Promise<void>`. `TenantStorage` gains `brandKey(tid, kind, sha256) = t/<tid>/brand/<kind>-<sha256>`.
- `image-sniff.ts`: `sniffImage(buf: Buffer): {type: 'image/png'|'image/jpeg'|'image/webp', width: number, height: number} | null`.
  - PNG: signature `89 50 4E 47 0D 0A 1A 0A` with IHDR width/height at bytes 16–23.
  - JPEG: `FF D8 FF`, then walk the markers to the first SOF0–SOF15 (excluding C4, C8 and CC) and read height/width.
  - WebP: `RIFF????WEBP` with the VP8 / VP8L / VP8X dimensions.
- `MEDIA_RULES`:
  - `logo {maxBytes: 524288, minSide: 128, maxSide: 4096}`;
  - `cover {maxBytes: 1572864, minWidth: 960, minHeight: 320, maxSide: 6000}`.
- `POST /profile/media/:kind` (`kind ∈ logo|cover`, `@RequirePermission(ManageSettings)`):
  - The body is raw bytes, with a route-specific `express.raw({type: ['image/png','image/jpeg','image/webp'], limit: '1536kb'})` registered in `applyBodyParsers` for `/profile/media`.
  - Order of checks: sniff → `415 unsupported_media` if null or if it differs from the `Content-Type` header; size and dimensions → `400 validation_failed`.
  - Then put the object, run `SyncWriter.run` to update the two columns (feed bump), and audit `settings.media_changed {kind, before, after}`. After commit, best-effort delete the previous object.
  - Returns `200 {kind, version}`.
- `DELETE /profile/media/:kind` clears the columns (feed bump), audits, deletes the object, and returns `204`. With no media set it returns `404 not_found`.
- `GET /public/t/:slug/media/:kind?v=<16hex>` (`@Public()`):
  - It resolves the current slug only (not history) and streams the object.
  - Headers: `Content-Type` = stored type, `X-Content-Type-Options: nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`, `Cross-Origin-Resource-Policy: cross-origin`, `Cache-Control: public, max-age=31536000, immutable` when `v` equals the current version, else `public, max-age=60`.
  - Unknown slug or no media → 404.

- [ ] **Step 1: Write failing tests:**
  - `image-sniff.spec.ts`: fixtures built in-test (a minimal 1×1 PNG, a 200×100 baseline JPEG header, a VP8X WebP header, an `<svg>` text and `GIF89a`) → the correct type and size, or null for SVG and GIF.
  - e2e:
    - an owner uploads a 256×256 PNG → 200, `GET /profile` has `logoVersion` of 16 hex, and the feed has a `teacher_profiles` change;
    - an SVG body with `Content-Type: image/png` → 415;
    - a 100×100 PNG → 400;
    - a 600 KB logo → 400 `validation_failed` (under the 1.5 MB body limit, over `MEDIA_RULES.logo.maxBytes`), and a 2 MB body → 413;
    - an assistant without `ManageSettings` → 403;
    - the public GET with the right `v` returns identical bytes and `immutable`, and with a wrong `v` → `max-age=60`;
    - DELETE → 204, after which the public GET → 404;
    - `profile.patch {accent:'ruby', pageShowSchedule:false}` is applied, and `accent:'pink'` is rejected with `validation_failed`;
    - the accents spec passes.
- [ ] **Step 2: Run** the tests. Expected: FAIL.
- [ ] **Step 3: Implement** everything above.
- [ ] **Step 4: Run** `pnpm -C apps/api db:migrate && pnpm -C apps/api test && pnpm -C apps/api test:e2e -- profile-media`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(api): teacher page accent/schedule fields and sniffed logo/cover media`.

### Task 3: Public teacher page read, sitemap and family branding

**Files:**
- Create: `apps/api/src/public/public-page.service.ts`, `public-page.view.ts`
- Modify: `src/public/public-page.controller.ts`, `src/family/views/teacher.view.ts` (+ the service that calls it)
- Test: `test/public/public-page.e2e-spec.ts`, `test/family/branding.e2e-spec.ts`

**Interfaces:**
- `GET /public/t/:slug` (`@Public()`, no IP limit: ISR fronts it):
  - A slug failing the regex → `404 not_found`, without touching the DB.
  - A current slug →
    `200 {kind:'page', slug, displayName, honorific, gender, subjects, gradesTaught, slogan, bio, contactPhone, accent, logoUrl, coverUrl, links:[{platform,url}], registrationOpen, schedule, updatedAt}`
    - `logoUrl` = `/api/public/t/<slug>/media/logo?v=<version>`, or null.
    - `registrationOpen` = `profile.registration_open && tenant.status <> 'suspended'`.
    - `schedule` = `[]` when `page_show_schedule` is false. Otherwise it is the tenant's groups with `status='active'`, sorted by `sort_order, name`, mapped to `{name, subject, gradeYear, isOnline, slots: schedule[]}`. **No prices, no `max_students`, no counts, no ids.**
    - `updatedAt` = the ISO max of the profile's `updated_at`, its links and its groups.
  - A slug found in `tenant_slug_history` (any age, while the tenant still has a current slug) → `200 {kind:'moved', slug:<current>}`.
  - Unknown → `404 not_found`.
- `GET /public/sitemap` (`@Public()`) returns `200 {pages: [{slug, updatedAt}]}` for every tenant with a non-null slug and status ≠ suspended, ordered by slug, capped at 50 000.
- Family: `branding = {logoUrl: <APP_WEB_URL>/api/public/t/<slug>/media/logo?v=…|null, accentColor: <hex from ACCENT_HEX[accent]>}`. `ACCENT_HEX` is a map in `src/settings/accents.ts` that the accents spec also checks against `tokens.json`. The `FamilyTeacherView.branding` type becomes `{logoUrl: string|null; accentColor: string}`. Update `docs/FAMILY_API.md` for the teacher branding fields.

- [ ] **Step 1: Write failing e2e tests:**
  - A seeded tenant with slug, profile, 2 links and 2 groups (one archived) → the `page` payload has exactly the keys above, `schedule.length === 1`, and no key matching `/price|max|count|id$/i` at any depth.
  - With `pageShowSchedule:false` → `schedule: []`.
  - After a slug rename `a→b`, `GET /public/t/a` → `{kind:'moved', slug:'b'}`.
  - `GET /public/t/UPPER` → 404, `GET /public/t/%D8%A3` → 404, `GET /public/t/` followed by 65 characters → 404.
  - A suspended tenant → `registrationOpen:false` and it is absent from the sitemap.
  - Family: after a logo upload and `accent:'teal'`, `/family/teacher` has `branding.accentColor === '#1D6F78'` and a `logoUrl` starting with `APP_WEB_URL`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.** Reads go through `withTenant(tenantId)`; the slug resolution reads `tenants` and `tenant_slug_history` outside RLS (global tables), as `RegistrationsService.resolveTenant` does today.
- [ ] **Step 4: Run** `pnpm -C apps/api test:e2e -- public-page branding`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(api): public teacher page read, sitemap, family branding`.

### Task 4: Sign-up hardening and suspended registration

**Files:**
- Modify: `apps/api/src/auth/auth.controller.ts`, `auth.service.ts`, `src/registrations/registrations.service.ts`, `deploy/smoke.sh`, `docs/RUNBOOK.md`
- Test: `test/auth/signup.e2e-spec.ts` (extend), `test/registrations/*.e2e-spec.ts` (extend)

**Interfaces:**
- `signupSchema` gains:
  - `acceptTerms: z.literal(true)`;
  - `slug` (optional, same regex and reserved rule as `PUT /profile/slug`);
  - `turnstileToken: z.string().max(4096).optional()`.
- When `TURNSTILE_ENABLED`, a missing or failed token → `403 captcha_failed` (via the existing `TURNSTILE_VERIFIER`), checked **after** `SignupThrottleGuard` and **before** argon2 hashing.
- With `slug`, the signup transaction runs the same insert as `setSlug` (history-hold rules from Task 1). A conflict → `409 slug_taken`, and nothing is created.
- `RegistrationsService.openProfile` also reads `tenants.status`, and `suspended` → `404 not_found` (same as closed).
- `smoke.sh`:
  - when `SMOKE_EMAIL` and `SMOKE_PASSWORD` are set, it skips the signup step and logs in with them;
  - the signup body gains `acceptTerms:true`;
  - the RUNBOOK documents running the prod smoke against a pre-created smoke tenant, since Turnstile blocks scripted signup.

- [ ] **Step 1: Write failing tests:**
  - signup without `acceptTerms` → 400;
  - with `TURNSTILE_ENABLED=true` and a stub verifier returning false → 403 `captcha_failed`, with no `staff_users` row created;
  - with `slug:'mr-sami'` → `GET /profile` has slug `mr-sami`;
  - a second signup with the same slug → 409 `slug_taken`, and the second email does not exist;
  - a suspended tenant: `GET /public/t/:slug/registration-form` → 404.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/api test:e2e -- signup registrations`. Expected: PASS. Then run `deploy/smoke.sh` locally (RUNBOOK local recipe), which must end `SMOKE PASSED`.
- [ ] **Step 5: Commit** `feat(api): signup turnstile, slug at signup, terms; suspended closes registration`.

### Task 5: Web session cookie routes

**Files:**
- Create: `apps/api/src/auth/web-session.controller.ts`, `web-cookie.ts`, `csrf.guard.ts`
- Modify: `apps/api/src/auth/auth.module.ts`, `src/config/env.ts` (`WEB_COOKIE_PATH_PREFIX` default `/api`)
- Test: `test/auth/web-session.e2e-spec.ts`

**Interfaces:**
- Cookie `mdr_rt` = the refresh token, with `HttpOnly; Secure; SameSite=Strict; Path=/api/auth/web; Max-Age=5184000` (60 d, `REFRESH_TTL_MS/1000`).
  - The `Secure` flag is dropped only when `NODE_ENV==='test'`.
  - The cookie is parsed by a 20-line `parseCookies(header)` in `web-cookie.ts` (no `cookie-parser` dependency).
- `CsrfGuard` requires the header `x-mudarris-csrf: 1`, and an `Origin` header that equals `APP_WEB_URL` when present. Otherwise → `403 csrf_failed`.
- Routes (all `@Public()` + `CsrfGuard`):
  - `POST /auth/web/signup` takes the Task 4 schema and calls `AuthService.signup`. It sets the cookie and returns `201 {accessToken, user, tenant}` (the refresh token is stripped from the body).
  - `POST /auth/web/login {email, password}` uses `LoginThrottleGuard`, `deviceName = 'web'`, sets the cookie and returns `200 {accessToken, user, tenant, mustChangePassword}`.
  - `POST /auth/web/refresh` takes no body and reads the cookie. It rotates via `AuthService.refresh`, sets the new cookie and returns `200 {accessToken}`. A missing or invalid cookie → `401 unauthorized` and clears the cookie (`Max-Age=0`).
  - `POST /auth/web/logout` revokes via `AuthService.logout(cookie)`, clears the cookie and returns `204`. It is idempotent.

- [ ] **Step 1: Write failing tests:**
  - `login` sets a `Set-Cookie` containing `mdr_rt=`, `HttpOnly`, `SameSite=Strict` and `Path=/api/auth/web`, and the body has no `refreshToken`.
  - `refresh` with that cookie → a new access token, a different cookie value, and the old cookie value → 401.
  - Any route without `x-mudarris-csrf` → 403 `csrf_failed`, and with `Origin: https://evil.example` → 403.
  - `logout`, then `refresh` → 401.
  - Login throttle: the 11th attempt in a minute → 429.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/api test:e2e -- web-session`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(api): cookie-based web session routes with csrf guard`.

### Task 6: Platform admin identity (TOTP, CLI, auth)

**Files:**
- Create: `apps/api/migrations/0032_platform_admin.sql` (tables part), `src/admin/admin.module.ts`, `totp.ts`, `admin-auth.service.ts`, `admin-auth.controller.ts`, `admin-jwt.guard.ts`, `create-admin.ts`
- Modify: `src/config/env.ts` (`ADMIN_JWT_SECRET`, min 32 chars, required), `src/auth/jwt.guard.ts` (reject `typ === 'admin'`), `deploy/docker-compose.yml`, `deploy/.env.example`, `.github/workflows/api.yml` (CI env), `docs/RUNBOOK.md`
- Test: `src/admin/totp.spec.ts`, `test/admin/admin-auth.e2e-spec.ts`

**Interfaces:**
- Tables (global, no RLS; `GRANT SELECT, INSERT, UPDATE ON … TO mudarris_app`):
  - `platform_admins(id uuid PK, email citext UNIQUE NOT NULL, password_hash text NOT NULL, totp_secret_enc bytea NOT NULL, totp_last_step bigint NOT NULL DEFAULT 0, status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','disabled')), created_at timestamptz NOT NULL DEFAULT now())`
  - `platform_admin_sessions(id uuid PK, admin_id uuid NOT NULL REFERENCES platform_admins ON DELETE CASCADE, token_hash bytea UNIQUE NOT NULL, created_at timestamptz NOT NULL DEFAULT now(), absolute_expires_at timestamptz NOT NULL, revoked_at timestamptz NULL)`
- `totp.ts`:
  - `totpAt(secret: Buffer, step: number): string` (RFC 6238, HMAC-SHA1, 6 digits);
  - `verifyTotp(secret, code, nowMs, lastStep): {ok: true, step: number} | {ok: false}`, which accepts the steps `now-1`, `now` and `now+1` with a period of 30 s, and only if `step > lastStep` (no replay);
  - `base32Encode/Decode` (RFC 4648, no padding).
- The secret is encrypted with AES-256-GCM under `HKDF-SHA256(CODE_ENC_KEY, salt='', info='mudarris-admin-totp', 32)`, stored as `iv(12)|tag(16)|ciphertext`.
- Admin JWT: HS256 with `ADMIN_JWT_SECRET`, claims `{sub, typ:'admin'}`, TTL 600 s. `AdminJwtGuard` requires `typ==='admin'` and an active admin. The staff `JwtGuard` rejects any token whose payload has `typ` (staff tokens have none).
- Routes (`@Public()` + `CsrfGuard` from Task 5; cookie `mdr_admin_rt`, `Path=/api/admin/auth`, otherwise as `mdr_rt`, `Max-Age=43200`):
  - `POST /admin/auth/login {email, password, totp}`:
    - throttle 5 per 10 min per IP and per email hash (reuse `emailKey`);
    - any failure → `401 invalid_credentials` with one message, using the dummy argon2 hash for unknown emails;
    - success → a session with `absolute_expires_at = now + 12 h`, the cookie, `200 {accessToken, admin:{id,email}}`, and an audit `admin.login` (tenant null, actorType `platform_admin`).
  - `POST /admin/auth/refresh` rotates the session token only while `now < absolute_expires_at` and the session is not revoked; otherwise `401`.
  - `POST /admin/auth/logout` → `204`.
- CLI: `node dist/admin/create-admin.js <email>`. It reads `ADMIN_PASSWORD` (≥ 14 chars) from env, creates the admin, and prints exactly two lines: `created <email>` and `otpauth://totp/Mudarris:<email>?secret=<BASE32>&issuer=Mudarris&algorithm=SHA1&digits=6&period=30`. It exits 1 if the email exists. RUNBOOK: `docker compose -f deploy/docker-compose.yml run --rm -e ADMIN_PASSWORD=… api node dist/admin/create-admin.js you@example.com`.

- [ ] **Step 1: Write failing tests:**
  - `totp.spec.ts`: RFC 6238 Appendix B SHA1 vectors (secret `12345678901234567890`; T=59 → `94287082`, truncated to 6 digits `287082`; T=1111111109 → `081804`; T=1234567890 → `005924`; T=2000000000 → `279037`). `verifyTotp` rejects the same step twice, accepts ±1 step and rejects ±2. Base32 round-trips.
  - e2e:
    - admin login OK → a cookie and an access token;
    - a wrong TOTP, a wrong password or an unknown email → identical 401 bodies;
    - reusing the same TOTP code for a second login → 401;
    - an admin token on `GET /profile` → 401, and a staff access token passed to `AdminJwtGuard.canActivate` (unit test, `src/admin/admin-jwt.guard.spec.ts`) → throws 401 (Task 7 adds the same check end to end on `GET /admin/stats`);
    - refresh after `absolute_expires_at` (via `CLOCK`) → 401.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement**, including the env, compose, CI env (`ADMIN_JWT_SECRET: ci-only-admin-jwt-secret-0123456789abcdef`) and the RUNBOOK section «Platform admin».
- [ ] **Step 4: Run** `pnpm -C apps/api test -- totp && pnpm -C apps/api test:e2e -- admin-auth`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(api): platform admin accounts with totp, sessions and create-admin cli`.

### Task 7: Admin tenant reads, stats, status and audit viewer

**Files:**
- Modify: `apps/api/migrations/0032_platform_admin.sql` (append the functions)
- Create: `src/admin/admin-tenants.controller.ts`, `admin-tenants.service.ts`
- Test: `test/admin/admin-tenants.e2e-spec.ts`

**Interfaces:**
- SECURITY DEFINER functions (owner = the migration role, `SET search_path = public, pg_temp`, `REVOKE ALL … FROM PUBLIC`, `GRANT EXECUTE … TO mudarris_app`):
  - `admin_list_tenants(p_q text, p_status text, p_limit int, p_offset int)` returns `TABLE(id uuid, slug text, display_name text, status text, created_at timestamptz, owner_email text, staff_count int, active_students int, last_activity_at timestamptz, total_count bigint)`.
    - `p_q` matches `display_name ILIKE`, `slug ILIKE` or `owner_email ILIKE` (escape `%` and `_`).
    - `last_activity_at = max(audit_log.created_at)` for the tenant. Add `CREATE INDEX IF NOT EXISTS audit_log_tenant_created_idx ON audit_log (tenant_id, created_at DESC)`.
  - `admin_tenant_detail(p_id uuid)` returns one row with the list's columns plus `groups_active int, students_total int, family_devices int, pending_registrations int, staff jsonb` (`[{email, role, status}]`).
  - `admin_platform_stats()` returns `(tenants_by_status jsonb, signups_7d int, signups_30d int, active_students_total int)`.
- Routes (all `AdminJwtGuard`):
  - `GET /admin/stats` returns the stats object in camelCase.
  - `GET /admin/tenants?q=&status=&page=1` uses a page size of 25 and returns `{items:[…camelCase], total, page}`. `status` must be one of the 4 statuses, else 400.
  - `GET /admin/tenants/:id` → detail, or 404.
  - `GET /admin/tenants/:id/audit?before=<iso>&limit=50` (limit max 100) reads `withTenant(id)` from `audit_log`, ordered by `created_at DESC, id DESC`, and returns `{items:[{id, createdAt, actorType, actorId, action, entity, entityId, data}], nextBefore}`.
  - `POST /admin/tenants/:id/status {status: 'active'|'suspended', reason: string 3..500}` updates `tenants.status` inside `withTenant(id)` and audits `admin.tenant_status_changed {before, after, reason}` (actorType `platform_admin`, actorId = admin id). It returns `200 {id, status}`, and `409 no_change` when the status is unchanged. Setting `trial` or `past_due` is not allowed here (Phase 6 billing owns those).

- [ ] **Step 1: Write failing e2e tests:**
  - With 3 tenants seeded, `GET /admin/tenants?q=sami` → 1 item with the correct `activeStudents` and `ownerEmail`, and `?status=bogus` → 400.
  - Suspend tenant B → 200, the B public registration form → 404, B's audit shows `admin.tenant_status_changed` with the reason, and suspending again → 409.
  - Restore → `active`.
  - `GET /admin/stats` counts match the seed, and the same route with a staff access token → 401.
  - Calling `admin_list_tenants` as `mudarris_app` works; calling it as a fresh role without the grant → permission denied (SQL-level test via `DATABASE_OWNER_URL`).
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/api db:migrate && pnpm -C apps/api test:e2e -- admin-tenants`, then the full `pnpm -C apps/api test && pnpm -C apps/api test:e2e`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(api): platform admin tenant list/detail/stats, suspend/restore, audit viewer`.

### Task 8: `apps/web` scaffold: tokens, fonts, RTL layout, API client, test harness

**Files:**
- Create: `apps/web/package.json`, `next.config.ts`, `tsconfig.json`, `postcss.config.mjs`, `vitest.config.ts`, `playwright.config.ts`, `src/app/layout.tsx`, `src/app/globals.css`, `src/app/not-found.tsx`, `src/app/healthz/route.ts`, `src/lib/api.ts`, `src/lib/security-headers.ts`, `e2e/mock-api.ts`, `.github/workflows/web.yml`
- Test: `apps/web/test/security-headers.test.ts`, `test/api.test.ts`, `test/reserved-routes.test.ts`, `test/no-raw-hex.test.ts`, `e2e/smoke.spec.ts`

**Interfaces:**
- `package.json` (`name: web`) scripts:
  - `dev` = `next dev -p 3001`, `build` = `next build`, `start` = `next start -p 3001`;
  - `test` = `vitest run`, `e2e` = `playwright test`;
  - `lint` = `eslint .`, `typecheck` = `tsc --noEmit`.
- `next.config.ts`:
  - `output: 'standalone'`, `outputFileTracingRoot: <repo root>`, `poweredByHeader: false`, `reactStrictMode: true`;
  - `headers()` maps `securityHeaders()` entries;
  - `rewrites()` returns `[{source: '/api/:path*', destination: `${API_INTERNAL_URL}/:path*`}]` **only when `DEV_API_PROXY === '1'`** (dev and e2e; in prod Caddy owns `/api`).
- `security-headers.ts` exports `securityHeaders(): {source: string, headers: {key: string, value: string}[]}[]`, which encodes exactly the Global Constraints rules. Later sources override earlier ones for the same key, so the order is: all → turnstile pages → reset-password → dashboard/admin.
- `globals.css`: `@import "tailwindcss"; @import "@mudarris/tokens/tokens.css";`, plus base styles `body { background: var(--md-bg); color: var(--md-text); font-family: var(--md-font-ui); }`.
- `layout.tsx`: `<html lang="ar" dir="rtl">`, with fonts from `next/font/local`:
  - `--md-font-display` ← `packages/mudarris_design/fonts/ElMessiri-{SemiBold,Bold}.ttf`;
  - `--md-font-ui` ← `IBMPlexSansArabic-{Regular,Medium,SemiBold,Bold}.ttf`.

  Metadata: `metadataBase = new URL(SITE_URL)` (env, default `https://mudarris.online`), `title.template = '%s · مدرّس'`, and icons from the Phase 0 assets copied into `public/` by a `prebuild` script `scripts/copy-brand.mjs` (`favicon.ico`, `favicon.svg`, `icon-180.png`, `icon-192.png`, `icon-512.png`, `og-default-1200x630.png`, `brand/*.svg`).
- `api.ts`:
  - `class ApiError extends Error { status: number; code: string }`;
  - `serverGet<T>(path: string, init?: {revalidate?: number, tags?: string[]}): Promise<T>` (base `API_INTERNAL_URL`; server only, guarded with `import 'server-only'`);
  - `clientFetch<T>(path: string, init: RequestInit & {accessToken?: string}): Promise<T>` (base `/api`; always sends `x-mudarris-csrf: 1`; parses `{error:{code,message}}` into `ApiError`; treats 204 as `undefined`).
- `/healthz` returns `200 ok` (`text/plain`, `no-store`).
- `e2e/mock-api.ts`: a `node:http` server on `127.0.0.1:4010` with programmable routes (`mock.on(method, path, handler)`), started by Playwright `webServer[0]`. `webServer[1]` = `next build && next start -p 3001` with `DEV_API_PROXY=1` and `API_INTERNAL_URL=http://127.0.0.1:4010`.
- `web.yml` runs on paths `apps/web/**`, `packages/**`: install, build tokens and brand, then `pnpm -C apps/web lint typecheck test build`, then `pnpm -C apps/web exec playwright install --only-shell chromium && pnpm -C apps/web e2e`.

- [ ] **Step 1: Write failing tests:**
  - `security-headers.test.ts`:
    - resolving the headers for `/reset-password` gives `Referrer-Policy: no-referrer` and a CSP that contains no `challenges.cloudflare.com`;
    - `/ahmed/register` has the Cloudflare origin in `script-src` and `frame-src`;
    - `/admin/tenants/x` has `X-Robots-Tag` and `no-store`;
    - every route has `frame-ancestors 'none'`.
    - Write `resolveHeaders(path)` as a test helper that applies Next's path-to-regexp matching in order.
  - `api.test.ts`: `clientFetch` maps `{error:{code:'slug_taken'}}` with status 409 to an `ApiError` with that code and status, and always sends the CSRF header.
  - `reserved-routes.test.ts`: every directory directly under `src/app` that is not `[slug]`, not a `(group)` and not starting with `_` is in `apps/api/src/settings/reserved-slugs.json`. This also applies to segments inside route groups.
  - `no-raw-hex.test.ts`: no `/#[0-9a-fA-F]{3,8}\b/` in `src/**/*.{ts,tsx,css}`, with no exceptions. `src/lib/og.ts` (Task 12) needs literal colours for resvg and takes them from the `tokens` export of `@mudarris/tokens`.
  - `e2e/smoke.spec.ts`: `/healthz` → 200; `/` has `html[dir=rtl]` and `lang=ar`; a response header `content-security-policy` exists; there are no console errors.
- [ ] **Step 2: Run** `pnpm -C apps/web test`. Expected: FAIL.
- [ ] **Step 3: Implement** the scaffold. `pnpm install` from the repo root. Check `du -sh node_modules/.pnpm` growth is under 400 MB.
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web build && pnpm -C apps/web e2e -- smoke`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): next standalone scaffold with tokens, fonts, rtl, headers, test harness`.

### Task 9: Web UI primitives

**Files:**
- Create in `apps/web/src/components/ui/`: `Button.tsx`, `Field.tsx`, `Card.tsx`, `Pill.tsx`, `Logo.tsx`, `Header.tsx`, `Footer.tsx`, `Dialog.tsx`, `EmptyState.tsx`, `GoldNumber.tsx`
- Test: `apps/web/test/ui.test.tsx`

**Interfaces:**
- These mirror the Phase 0 `md-*` sheet (`docs/brand/components.html`) and the Flutter API names:
  - `Button({kind?: 'primary'|'secondary'|'ghost'|'danger', loading?: boolean, href?: string, ...button props})` renders `<a>` when `href` is given. When `loading`, it sets `aria-busy="true"`, is disabled, and keeps its width.
  - `Field({label, name, error?, hint?, ...input props})` links `label` to the input `id`, sets `aria-invalid` and `aria-describedby` for the error and hint, and uses `dir="ltr"` for `type in (email, tel, url, password)` with text still right-aligned via logical properties.
  - `Card({inverse?, as?})`, `Pill({tone: 'neutral'|'ok'|'warn'|'gold'|'goldOutline'|'inverse'})`.
  - `Logo({variant: 'wordmark'|'icon'|'lockup', size})` inlines the Phase 0 SVG (imported as a string with `?raw`, or as a React component generated by `copy-brand.mjs`) with `aria-label="مدرّس"`.
  - `Header` (logo, nav: المميزات، الأسعار، دخول, primary CTA «ابدأ مجاناً») and `Footer` (links, © year, «صُنع في مصر»).
  - `Dialog` uses the native `<dialog>` with focus return.
  - `GoldNumber` uses `background: var(--md-gradient-champagne); -webkit-background-clip: text`, with the `--md-gold` fallback under `@supports not`.

- [ ] **Step 1: Write failing tests:**
  - `Button loading` → `aria-busy`, disabled, and a click does not call `onClick`;
  - `Field error` → `aria-invalid="true"`, with the error text referenced by `aria-describedby`;
  - `Field type=email` has `dir="ltr"`;
  - `Logo` has `role="img"` and `aria-label="مدرّس"`;
  - `Dialog` returns focus to its opener on close.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement** with Tailwind utilities from the `@theme` names (`bg-surface`, `text-text-muted`, `rounded-card`, `font-display`).
- [ ] **Step 4: Run** `pnpm -C apps/web test`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): token-driven ui primitives`.

### Task 10: Marketing, pricing, legal, download, sitemap and robots

**Files:**
- Create: `apps/web/src/app/(marketing)/page.tsx`, `(marketing)/pricing/page.tsx`, `(marketing)/privacy/page.tsx`, `(marketing)/terms/page.tsx`, `(marketing)/download/page.tsx`, `src/content/home.ts`, `src/content/pricing.ts`, `src/content/legal.ts`, `src/app/sitemap.ts`, `src/app/robots.ts`
- Test: `apps/web/test/content.test.ts`, `e2e/marketing.spec.ts`

**Interfaces:**
- `home.ts` exports `home = {hero, pillars, features, steps, familyShowcase, trust, faq, finalCta}`, typed.
  - Draft copy (the owner may edit):
    - hero title «إدارة دروسك… بفخامة تليق بيك»;
    - subtitle «حضور بالـQR، فواتير ودفعات جزئية، امتحانات على شبكة السنتر، وتطبيق لولي الأمر باسمك وشعارك.»;
    - CTAs «ابدأ مجاناً» → `/signup` and «شوف صفحة مدرس» → `/<DEMO_SLUG>` (env, hidden when unset).
  - `pillars` follows the spec order: «فلوسك مضبوطة» (money: no payment lost or counted twice), «وقتك محفوظ» (time), «صورتك قدّام أولياء الأمور» (image).
  - `trust` states that teacher data is never visible to another teacher.
- `pricing.ts`: `pricing = {published: false, trialDays: null as number|null, plans: [] as Plan[]}`, with `Plan = {key, name, priceEgpMonthly, highlights: string[], limits: {students: number|null, assistants: number}}`.
  - While `published === false`, the page shows «الأسعار هتتعلن قريب — ابدأ دلوقتي مجاناً» with the sign-up CTA and a contact link.
  - When true, it shows plan cards with `GoldNumber` prices. No checkout (Phase 6).
- `legal.ts`: `privacy` and `terms` section arrays, starting as clearly marked drafts (`draft: true` renders a muted banner «مسودة»). The owner must supply the final text before launch.
- `/download`:
  - It client-fetches `/downloads/manifest.json` with the shape `{teacher?: {version, file, sha256, bytes, updatedAt}, family?: {…}}`.
  - It shows two cards («تطبيق المدرس»، «تطبيق الأسرة») with a download button (`/downloads/<file>`), the version, the size in MB and the sha256 (in a `<details>`), plus Arabic install steps for sideloading (allow "install unknown apps").
  - A missing entry gets «قريباً».
- `sitemap.ts` covers the static marketing URLs plus `serverGet('/public/sitemap', {revalidate: 3600})` pages → `${SITE_URL}/<slug>` with `lastModified`. `robots.ts` disallows `/dashboard`, `/admin`, `/web-api`, `/og` and `/reset-password`, and points to the sitemap.
- Every marketing page exports `metadata` (title, description, `openGraph.images = ['/og-default-1200x630.png']`, `alternates.canonical`), and is statically rendered.

- [ ] **Step 1: Write failing tests:**
  - `content.test.ts`: every string in `home` is non-empty and contains no Latin letters outside the allow-list (`QR`, `MUDARRIS`, `LAN`), and `pricing.published === false` renders the coming-soon block (render the page component with RTL).
  - `marketing.spec.ts`:
    - `/` has an `h1` with the hero title, a primary CTA linking `/signup`, and no request to any origin other than `127.0.0.1:3001` (`page.on('request')`);
    - `/pricing` shows the coming-soon text;
    - `/download` with the mock manifest serving only `teacher` shows one download link `/downloads/mudarris-teacher-1.0.0.apk` and one «قريباً»;
    - `/sitemap.xml` includes `/<slug>` from the mock `/public/sitemap`;
    - `/robots.txt` disallows `/admin`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement** the pages per `docs/brand/ui-direction.html` (ivory sections, an onyx hero band with the gold wordmark, generous spacing). Page structure for `/`: hero → pillars → feature grid (6) → 3 steps → family app showcase (dark card) → trust → FAQ (`<details>`) → final CTA.
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web e2e -- marketing`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): marketing, pricing (unpublished), legal drafts, download, sitemap`.

### Task 11: Auth pages and session client (sign-up, login, forgot, reset)

**Files:**
- Create: `apps/web/src/lib/session.ts`, `src/lib/turnstile.tsx`, `src/lib/egypt.ts`, `src/app/(auth)/signup/page.tsx` (+ `signup-form.tsx`), `(auth)/login/page.tsx`, `(auth)/forgot-password/page.tsx`, `(auth)/reset-password/page.tsx` (+ `reset-form.tsx`)
- Test: `apps/web/test/session.test.ts`, `test/reset.test.tsx`, `e2e/auth.spec.ts`

**Interfaces:**
- `session.ts` (client only):
  - `getAccessToken(): Promise<string|null>`:
    - returns the in-memory token if it expires in more than 30 s;
    - else runs `refresh()` under `navigator.locks.request('mdr-refresh', …)` (fallback: an in-module promise singleton);
    - after a refresh, it posts `{type:'token', accessToken}` on `BroadcastChannel('mdr-auth')`, and other tabs adopt it.
  - `login(email, password)`, `signup(input)` and `logout()` call `/api/auth/web/*`.
  - `authedFetch<T>(path, init)` retries once after a 401 with a refreshed token, and redirects to `/login?next=<path>` when the refresh fails.
  - The token is never written to storage.
- `turnstile.tsx`: `<Turnstile siteKey onToken onExpire />`.
  - It loads `https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit` with `next/script` `strategy="afterInteractive"` and renders with `{sitekey, language: 'ar', theme: 'auto', callback, 'expired-callback'}`.
  - It exposes `reset()` via ref.
  - It renders nothing when `siteKey` is empty (dev), and the form then omits `turnstileToken`.
- `egypt.ts`: `canonicalEgyptPhone(input: string): string|null`, a port of `apps/api/src/common/egypt.ts`. Its test reuses the API's vectors (copy `egypt.spec.ts`'s cases verbatim).
- `/signup` (server component reads `TURNSTILE_SITE_KEY` from env at request time → `dynamic = 'force-dynamic'`). Fields:
  - «اسمك زي ما هيظهر للطلاب» (→ `teacherName` and `displayName`), «الإيميل», «كلمة السر» (min 8), and «رابط صفحتك» (optional slug);
  - the slug is lowercased as the user types, with a live `mudarris.online/<slug>` preview and a debounced (400 ms) `GET /api/public/slug-available`. It shows ✓ متاح, or the reason: «مستخدم», «محجوز» or «حروف إنجليزي صغيرة وأرقام وشرطة بس»;
  - the checkbox «موافق على الشروط وسياسة الخصوصية» links `/terms` and `/privacy`;
  - then Turnstile.
  - On success → `/dashboard?welcome=1`.
  - Error mapping: `email_taken` → the email field «الإيميل ده متسجل قبل كده»; `slug_taken` → the slug field; `captcha_failed` → reset the widget plus a general error; `429` → «محاولات كتير، جرّب بعد شوية».
- `/login`: email and password → `session.login` → `next` param (same-origin paths only: must start with `/` and not `//`) or `/dashboard`. With `mustChangePassword`, show «لازم تغيّر كلمة السر» and a link to `/forgot-password`.
- `/forgot-password`: email → `POST /api/auth/password-reset/request` → always the same confirmation text «لو الإيميل متسجل هيوصلك لينك خلال دقايق».
- `/reset-password` (static page and client form):
  - on mount: `const t = new URLSearchParams(location.hash.slice(1)).get('token'); history.replaceState(null, '', '/reset-password');`, then keep `t` in component state only;
  - with no token, show «اللينك ناقص أو قديم» and a link to `/forgot-password`;
  - fields: new password and confirm (≥ 8, must match) → `POST /api/auth/password-reset/confirm`;
  - 204 → success «اتغيرت كلمة السر. افتح التطبيق وادخل بيها.» plus a link to `/login`;
  - `invalid_token` → the expired message.
  - No `<Script>`, no external `<link>`, and no analytics on this route.

- [ ] **Step 1: Write failing tests:**
  - `session.test.ts` (happy-dom, mocked `fetch`, mocked `navigator.locks`): two concurrent `getAccessToken()` calls with an expired token → exactly one `POST /api/auth/web/refresh`; a 401 from refresh → `null`; `authedFetch` retries once on 401.
  - `reset.test.tsx`:
    - with `location.hash = '#token=abc'`, after render `history.replaceState` was called with `'/reset-password'` before any fetch, and submit posts `{token:'abc', newPassword}` to `/api/auth/password-reset/confirm`;
    - mismatched passwords → no fetch;
    - a 400 `invalid_token` → the expired message.
  - `auth.spec.ts`:
    - signup: type the slug `Mr-Sami` and the input shows `mr-sami`; the mock says available → ✓; submit → the mock received `acceptTerms:true`, `slug:'mr-sami'` and the header `x-mudarris-csrf: 1`; the browser lands on `/dashboard?welcome=1`;
    - `/reset-password#token=xyz`: `page.url()` ends with `/reset-password` (no hash) after load, the `referrer-policy` response header is `no-referrer`, and no request goes to a non-local origin;
    - login with `?next=//evil.com` ends on `/dashboard`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web e2e -- auth`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): signup with turnstile and slug check, login, forgot and secure reset-password page`.

### Task 12: Public teacher page `/<slug>` and OG image

**Files:**
- Create: `apps/web/src/app/[slug]/page.tsx`, `src/components/teacher-page/TeacherPageView.tsx`, `src/lib/labels.ts`, `src/lib/og.ts`, `src/app/og/[slug]/route.ts`
- Test: `apps/web/test/labels.test.ts`, `test/teacher-page.test.tsx`, `test/og.test.ts`, `e2e/teacher-page.spec.ts`

**Interfaces:**
- `labels.ts`:
  - `GRADE_LABELS: Record<Grade, string>`: `1st_primary 'أولى ابتدائي'`, `2nd_primary 'تانية ابتدائي'`, `3rd_primary 'تالتة ابتدائي'`, `4th_primary 'رابعة ابتدائي'`, `5th_primary 'خامسة ابتدائي'`, `6th_primary 'سادسة ابتدائي'`, `1st_preparatory 'أولى إعدادي'`, `2nd_preparatory 'تانية إعدادي'`, `3rd_preparatory 'تالتة إعدادي'`, `1st_secondary 'أولى ثانوي'`, `2nd_secondary 'تانية ثانوي'`, `3rd_secondary 'تالتة ثانوي'`.
  - `HONORIFIC_LABELS`: `mister 'مستر'`, `ustaz 'أستاذ'`, `miss 'مس'`, `ustaza 'أستاذة'`.
  - `DAY_LABELS`: `saturday 'السبت'`, `sunday 'الأحد'`, `monday 'الاتنين'`, `tuesday 'التلات'`, `wednesday 'الأربع'`, `thursday 'الخميس'`, `friday 'الجمعة'`.
  - `PLATFORM_LABELS`: `website 'الموقع'`, `youtube 'يوتيوب'`, `facebook 'فيسبوك'`, `tiktok 'تيك توك'`, `instagram 'إنستجرام'`, `telegram 'تليجرام'`, `x 'إكس'`, `whatsapp 'واتساب'`.
  - `formatTime12('16:00') = '٤:٠٠ م'`, using Arabic-Indic digits and «ص»/«م».
- `type PublicPage` = the Task 3 `page` payload.
- `TeacherPageView({page, preview?: boolean})` follows the layout of `docs/brand/screens/teacher-page.html`. It renders inside `<main data-accent={page.accent}>`:
  - an optional cover image (`object-fit: cover`, aspect 3:1), and the logo (96 px rounded) or a monogram fallback in the accent;
  - `{honorific} {displayName}` in `font-display`, the slogan, subject and grade pills, and the bio (`white-space: pre-line`);
  - the schedule (a table on desktop, cards on mobile) when there are slots;
  - the contacts row: `wa.me/20<phone without leading 0>` from `contactPhone`, `tel:` and the links (`rel="me noopener"`, `target="_blank"`);
  - the CTA «سجّل دلوقتي» → `/<slug>/register`, only when `registrationOpen`;
  - the footer «صفحة على مدرّس» with the small wordmark linking `/`.

  With `preview`, the links are inert.
- `[slug]/page.tsx`: `export const revalidate = 60; export const dynamicParams = true; generateStaticParams = () => []`.
  - If `params.slug !== params.slug.toLowerCase()` → `permanentRedirect('/' + lower)`.
  - Then `serverGet('/public/t/' + encodeURIComponent(slug), {revalidate: 60, tags: ['teacher:' + slug]})`:
    - `moved` → `permanentRedirect('/' + moved.slug)`;
    - `404` → `notFound()`.
  - `generateMetadata`: title `{honorific} {displayName}`, description = slogan or «{subjects} — {grades}», `openGraph.images = ['/og/<slug>?v=<sha1(updatedAt).slice(0,8)>']`, canonical `/<slug>`.
  - JSON-LD `<script type="application/ld+json">` with `{"@context":"https://schema.org","@type":"Person","name","jobTitle":"مدرس {subjects[0]}","url","image":logoUrl,"sameAs":[link urls]}`, serialised with `<` escaped as `<`.
- `og.ts`: `renderTeacherOg(page: PublicPage): Promise<Buffer>` builds a 1200×630 SVG:
  - an onyx radial background and a champagne hairline frame inset 24;
  - the teacher name shaped with `shapeToPaths(ElMessiri-Bold, '{honorific} {displayName}', 72)`, right-aligned at x=1104, y=300 in `#F3E9D2`, auto-shrinking to fit 960 px wide (minimum 44);
  - the subjects line in Plex SemiBold 34 in `#D9B46A`;
  - the small lockup at the bottom-left;
  - rendered with `new Resvg(svg, {font: {loadSystemFonts: false}})`.

  Colours are imported from `@mudarris/tokens`.
- `og/[slug]/route.ts`: `GET` → `image/png` with `Cache-Control: public, max-age=3600, stale-while-revalidate=86400`. It answers 404 when the page is missing and 302 to the current slug when it has moved.

- [ ] **Step 1: Write failing tests:**
  - `labels.test.ts`: `formatTime12('16:00') === '٤:٠٠ م'` and `formatTime12('09:30') === '٩:٣٠ ص'`; every grade in the API's `GRADES` (copied list) has a label.
  - `teacher-page.test.tsx`:
    - with `registrationOpen:false` there is no register link;
    - with `schedule: []` there is no schedule heading;
    - `contactPhone '01012345678'` → an `href` of `https://wa.me/201012345678`;
    - an accent sets `data-accent="ruby"`;
    - no element has inline `style` colours.
  - `og.test.ts`: `renderTeacherOg(fixture)` has a PNG IHDR of 1200×630; it is deterministic (same sha256 twice); and its pixel bbox of the name region is non-empty.
  - `teacher-page.spec.ts` (mock API):
    - `/mr-sami` renders the h1 «مستر سامي», the register CTA and the `og:image` meta containing `/og/mr-sami?v=`;
    - `/Mr-Sami` → 308 → `/mr-sami`;
    - the mock returning `moved` for `/old-sami` → the final URL `/mr-sami`;
    - `/nope` → 404 page with the status 404;
    - `/og/mr-sami` → `content-type: image/png`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web e2e -- teacher-page`. Expected: PASS. Then compare visually with `docs/brand/screens/teacher-page.html` in light and dark at 390 and 1280 widths.
- [ ] **Step 5: Commit** `feat(web): ssr teacher page with accent theming, json-ld and arabic og image`.

### Task 13: Registration page `/<slug>/register`

**Files:**
- Create: `apps/web/src/app/[slug]/register/page.tsx`, `[slug]/register/register-form.tsx`
- Test: `apps/web/test/register-form.test.tsx`, `e2e/register.spec.ts`

**Interfaces:**
- `page.tsx` (`dynamic = 'force-dynamic'`) loads the public page the same way as Task 12 (redirect and 404 rules reused through a shared `loadPublicPage(slug)` in `src/lib/public-page.ts`). If `!registrationOpen`, it renders «التسجيل مقفول دلوقتي» with the teacher contacts. Otherwise it renders `<RegisterForm slug siteKey={process.env.TURNSTILE_SITE_KEY ?? ''} teacher={…} />`.
- `RegisterForm`:
  - **On mount**, it fetches `GET /api/public/t/<slug>/registration-form` → `{formToken, gradeYears, exemptionReasons, turnstileSiteKeyRequired}` and stores `tokenIssuedAt = Date.now()`.
  - Fields:
    - «اسم الطالب رباعي» (`name`, 5–80);
    - «السنة الدراسية» (`gradeYear` select from `gradeYears` with `GRADE_LABELS`);
    - «موبايل الطالب (اختياري)» (`phone`);
    - «موبايل ولي الأمر» (`parentPhone`, required);
    - «المنطقة» (`areaName`, 2–60);
    - «سبب إعفاء» (`exemptionReason` select, only when the list is non-empty, with «لا يوجد» = null).
  - The honeypot is `<input name="website" tabIndex={-1} autoComplete="off" aria-hidden="true">`, wrapped in a visually hidden container (`position:absolute; inset-inline-start:-10000px`).
  - Client checks: the phones go through `canonicalEgyptPhone` (send the canonical value), and the lengths are counted with `[...s].length`.
  - **Submit gating:** submission is allowed only when `Date.now() - tokenIssuedAt >= 4500`. Otherwise it waits the remainder (button `loading`), then sends.
  - It POSTs `/api/public/t/<slug>/registrations` with `{name, gradeYear, phone, parentPhone, areaName, exemptionReason, formToken, website, turnstileToken}`. Responses:
    - `202` → a success card «وصلنا طلبك ✓ — {honorific} {displayName} هيتواصل معاك» plus a button «تسجيل طالب تاني» (fetches a new token);
    - `400` with a message starting `formToken:` → refetch the token, wait until 4.5 s since the new issue, and resubmit **once** automatically; on a second failure show a general error;
    - `400 validation_failed` with another message → map the prefix (`name:`, `parentPhone:`, `phone:`, `areaName:`, `gradeYear:`, `exemptionReason:`) to that field with the Arabic message «القيمة دي مش صحيحة»;
    - `403 captcha_failed` → `turnstile.reset()` and «اتأكد إنك مش روبوت وجرب تاني»;
    - `422 too_many_pending` → «فيه طلبات كتير مستنية لنفس رقم ولي الأمر»;
    - `429` → «محاولات كتير، جرّب بعد شوية»;
    - `404` → the closed message.

- [ ] **Step 1: Write failing tests** (`register-form.test.tsx`, fake timers, mocked `fetch`):
  - Submit at t=1 s after mount → the POST is sent at t ≥ 4.5 s, not before.
  - A `400 {code:'validation_failed', message:'formToken: invalid or expired'}` → a second GET of the form and a second POST, at least 4.5 s after the second GET, then no third POST on a second failure.
  - `parentPhone '+20 101 234 5678'` → the body carries `'01012345678'`.
  - Arabic-Indic digits `٠١٠١٢٣٤٥٦٧٨` → `'01012345678'`.
  - An empty optional phone → `phone: null`.
  - `validation_failed 'parentPhone: must be an Egyptian mobile number'` → an error on that field.
  - The honeypot is not focusable (`tabIndex -1`) and is excluded from the accessible tree.

  `e2e/register.spec.ts`:
  - With no Turnstile site key (env empty), fill the form, submit, and the mock receives one POST with `formToken` and `website: ''`; the success card is shown.
  - With `registrationOpen:false`, the closed message is shown and no form-token GET happens.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web e2e -- register`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): teacher registration form with turnstile, honeypot and fill-time gating`.

### Task 14: Teacher page editor `/dashboard`

**Files:**
- Create: `apps/web/src/app/dashboard/page.tsx`, `dashboard/editor-client.tsx`, `dashboard/media-upload.tsx`, `dashboard/links-editor.tsx`, `src/lib/commands.ts`, `src/lib/image-resize.ts`, `src/app/web-api/revalidate/route.ts`
- Test: `apps/web/test/commands.test.ts`, `test/image-resize.test.ts`, `test/editor.test.tsx`, `e2e/editor.spec.ts`

**Interfaces:**
- `commands.ts`: `sendCommands(cmds: {type: string, payload: object}[]): Promise<CommandResult[]>`.
  - Each command gets `commandId = crypto.randomUUID()` and `clientTs = new Date().toISOString()`, and they are sent via `authedFetch('/sync/commands', {method: 'POST', body: {commands}})`.
  - `CommandResult` = `{commandId, status: 'applied'|'rejected'|'retry', code?, message?}`.
  - A `retry` status is resent once with the **same** `commandId`.
- `profilePatch(fields)`, `setLink(platform, url)` and `deleteLink(platform)` build the `profile.patch`, `teacher_link.set` and `teacher_link.delete` payloads.
- `image-resize.ts`: `resizeForUpload(file: File, kind: 'logo'|'cover'): Promise<Blob>`.
  - It decodes with `createImageBitmap`. A logo is scaled to fit 512×512; a cover to fit 1600×600, at 3:1 or wider, keeping the aspect ratio, never upscaling, but rejecting below the API minimums (logo 128 px, cover 960×320) with an Arabic message.
  - It encodes `image/webp` at quality 0.9, falling back to `image/jpeg` 0.9 when `toBlob('image/webp')` returns PNG (Safari).
  - The result must be within `MEDIA_RULES` bytes, retrying at qualities 0.8 and then 0.7.
- `/dashboard` (client):
  - It requires a session (`getAccessToken`), else `/login?next=/dashboard`.
  - It loads `GET /api/profile` and `GET /api/auth/me` (`{sub, tid, role, perms}`). When `perms` lacks the `ManageSettings` permission string (the value of `Permission.ManageSettings` in `apps/api/src/permissions/permission.enum.ts`), it shows «الصفحة دي لصاحب الحساب بس» and no form.
  - With `?welcome=1`, it shows a welcome card with the download CTA → `/download`.
  - Layout is two columns on desktop (form | live `TeacherPageView preview`) and stacked on mobile with a «معاينة» toggle.
  - Sections:
    - «الرابط»: slug + `PUT /api/profile/slug`, with the Task 11 availability check and a copy-link button;
    - «البيانات»: `displayName`, honorific + gender (a single select of 4 options that sets both), subjects (chips, max 30, each ≤ 60), `gradesTaught` (checkbox grid), slogan (≤ 200 with a counter), bio (≤ 2000 with a counter) and `contactPhone`;
    - «الشكل»: accent swatches (8, `role="radiogroup"`), logo and cover upload with preview and remove;
    - «الروابط»: the 8 platforms with an https URL each. For WhatsApp the field accepts a phone and converts it to `https://wa.me/20…`;
    - «التسجيل»: `registrationOpen` and `pageShowSchedule` toggles.
  - Save:
    - it diffs against the loaded state and sends only the changed fields in one `profile.patch` plus link set/delete commands in one batch;
    - on all `applied` → toast «اتحفظ» and `POST /web-api/revalidate`;
    - a `rejected` → the message by field when the code is `validation_failed` (prefix mapping as in Task 13), else a general error.
  - Leaving with unsaved changes → `beforeunload` prompt.
- `web-api/revalidate/route.ts` (`POST`):
  - it reads `Authorization: Bearer <access>`, calls `${API_INTERNAL_URL}/profile` with it, and on 200 runs `revalidateTag('teacher:' + slug)` and `revalidatePath('/' + slug)`;
  - it returns `{revalidated: slug}`; a 401 from the API → 401;
  - rate limit: an in-memory token bucket of 10 per minute per access-token `sub`.

- [ ] **Step 1: Write failing tests:**
  - `commands.test.ts`: two commands → one POST with 2 entries, valid uuids and ISO `clientTs`; a `retry` result → resent once with the same `commandId`.
  - `image-resize.test.ts` (mock `createImageBitmap` and canvas): 2000×2000 → 512×512; a 100×100 logo → rejects with the min-size message; a cover of 3000×1000 → 1600×533; a cover of 1000×300 → rejects.
  - `editor.test.tsx`:
    - changing only the slogan sends `profile.patch {fields: {slogan}}` and nothing else;
    - selecting the honorific «مس» sends `{honorific: 'miss', gender: 'female'}`;
    - a WhatsApp phone `01012345678` → `teacher_link.set {platform: 'whatsapp', url: 'https://wa.me/201012345678'}`;
    - clearing a link → `teacher_link.delete`;
    - the preview updates the accent immediately.
  - `editor.spec.ts` (mock API with an authenticated session cookie flow):
    - load → edit the slogan → save → the mock got `/sync/commands` and then `/web-api/revalidate` was called;
    - upload a fixture PNG 800×800 → the mock got `POST /profile/media/logo` with `content-type: image/webp` or `image/jpeg` and a body ≤ 524288 bytes;
    - a slug change to a taken slug → the inline error «مستخدم».
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web e2e -- editor`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): teacher page editor with live preview, media upload and revalidation`.

### Task 15: Platform admin UI `/admin`

**Files:**
- Create: `apps/web/src/lib/admin-session.ts`, `src/app/admin/login/page.tsx`, `src/app/admin/page.tsx`, `src/app/admin/tenants/[id]/page.tsx`, `src/app/admin/layout.tsx`
- Test: `apps/web/test/admin-session.test.ts`, `e2e/admin.spec.ts`

**Interfaces:**
- `admin-session.ts` has the same contract as `session.ts`: a separate lock name `mdr-admin-refresh`, a separate channel `mdr-admin`, the endpoints `/api/admin/auth/{login,refresh,logout}`, and `adminFetch<T>(path, init)`.
- `admin/layout.tsx` uses `metadata.robots = {index: false, follow: false}`, shows a minimal onyx header with «إدارة المنصّة», and renders a logout button.
- `/admin/login`: email, password and a 6-digit TOTP (`inputMode="numeric"`, `autoComplete="one-time-code"`, `dir="ltr"`); `401` → «بيانات الدخول غلط».
- `/admin`:
  - stats tiles (tenants by status, sign-ups in 7 and 30 days, active students), with the key number in `GoldNumber`;
  - a tenants table with a search box (debounced 300 ms → `?q=`), a status filter, and pagination (25), with the columns الاسم، الرابط، الحالة (Pill: `active` ok, `trial` gold-outline, `past_due` warn, `suspended` inverse), الطلاب، المساعدين، آخر نشاط (relative Arabic) and تاريخ التسجيل;
  - the URL state is mirrored in the query string.
- `/admin/tenants/[id]`:
  - a detail card and a staff list;
  - a «إيقاف» / «تفعيل» button → a `Dialog` with a required reason (3–500) → `POST /api/admin/tenants/:id/status`, with `409 no_change` shown inline;
  - an audit list (50 per page, a «تحميل المزيد» button using `nextBefore`) that shows `action`, actor type, time and a collapsible JSON `data` (`<pre dir="ltr">`).

- [ ] **Step 1: Write failing tests:**
  - `admin-session.test.ts`: concurrent refreshes → one call, and its lock name ≠ the staff lock.
  - `admin.spec.ts` (mock API):
    - login → `/admin` shows the stats from the mock and a table of 25 rows with a page-2 link;
    - typing `sami` → the request `?q=sami`;
    - open a tenant → suspend with the reason «اختبار» → the mock receives `{status: 'suspended', reason: 'اختبار'}` and the pill changes;
    - «تحميل المزيد» → a request with `before=`;
    - the response headers on `/admin` include `x-robots-tag: noindex, nofollow`;
    - `/admin` without a session → redirect to `/admin/login`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `pnpm -C apps/web test && pnpm -C apps/web e2e -- admin`. Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): platform admin ui (stats, tenants, suspend/restore, audit)`.

### Task 16: Deploy: web image, Caddy routing, downloads, smoke and runbook

**Files:**
- Create: `apps/web/Dockerfile`, `apps/web/.dockerignore`
- Modify: `deploy/docker-compose.yml`, `deploy/Caddyfile`, `deploy/.env.example`, `deploy/smoke.sh`, `docs/RUNBOOK.md`
- Test: `deploy/smoke.sh` (extended), run against the local compose

**Interfaces:**
- `Dockerfile` (multi-stage; the context is the repo root):
  - `node:22-alpine`, `corepack enable`, `pnpm install --frozen-lockfile --filter web...`;
  - `pnpm -C packages/tokens build && pnpm -C packages/brand build && pnpm -C apps/web build`;
  - the runtime stage copies `apps/web/.next/standalone`, `.next/static` and `public`, runs as user `node`, with `ENV NODE_ENV=production PORT=3000 HOSTNAME=0.0.0.0`, `HEALTHCHECK CMD wget -qO- http://127.0.0.1:3000/healthz || exit 1`, and `CMD ["node", "apps/web/server.js"]`.
- Compose service `web`:
  - `build: {context: .., dockerfile: apps/web/Dockerfile}`, `image: mudarris-web:${WEB_TAG:-latest}`, `restart: unless-stopped`;
  - env:
    - `API_INTERNAL_URL=http://api:3000`
    - `SITE_URL=${APP_WEB_URL:-https://mudarris.online}`
    - `TURNSTILE_SITE_KEY=${TURNSTILE_SITE_KEY:-}`
    - `DEMO_SLUG=${DEMO_SLUG:-}`
  - `depends_on: api`.
- The `caddy` service mounts `./downloads:/srv/downloads:ro` and gains `WEB_DOMAIN: ${WEB_DOMAIN:-mudarris.online}`. The api env gains `ADMIN_JWT_SECRET` (Task 6). `.env.example` gains `WEB_DOMAIN`, `TURNSTILE_SITE_KEY`, `DEMO_SLUG` and `ADMIN_JWT_SECRET`.
- Caddyfile (new site blocks; the existing API block is unchanged):
  ```
  {$WEB_DOMAIN:mudarris.online} {
      encode zstd gzip
      handle_path /api/* {
          reverse_proxy api:3000
      }
      handle /downloads/* {
          root * /srv
          header /downloads/*.apk Content-Type application/vnd.android.package-archive
          header /downloads/*.apk Content-Disposition attachment
          header /downloads/manifest.json Cache-Control "no-cache"
          file_server
      }
      handle {
          reverse_proxy web:3000
      }
  }
  www.{$WEB_DOMAIN:mudarris.online} {
      redir https://{$WEB_DOMAIN:mudarris.online}{uri} permanent
  }
  ```
- `smoke.sh` additions, run when `WEB_BASE` is set:
  - `GET $WEB_BASE/healthz` 200;
  - `GET $WEB_BASE/` 200, with `content-security-policy` present;
  - `GET $WEB_BASE/api/health` 200 (proves the prefix strip);
  - `GET $WEB_BASE/reset-password` → `referrer-policy: no-referrer`;
  - `GET $WEB_BASE/downloads/manifest.json` → 200 or 404 (warn on 404);
  - `GET https://www.<domain>/` → 301 (skipped for http://localhost).
- RUNBOOK sections:
  - «Web (mudarris.online)»: DNS A records for `mudarris.online`, `www` and `api`; env; build and deploy commands; ISR cache notes (container-local, rebuilt on deploy).
  - «Publishing APKs»: copy `mudarris-teacher-<ver>.apk` and `mudarris-family-<ver>.apk` to `deploy/downloads/`, then write `manifest.json` with `sha256sum` (exact command), with no restart needed.
  - «Turnstile»: create the widget in the Cloudflare dashboard for the hostnames `mudarris.online` and `localhost`, then set `TURNSTILE_SITE_KEY`, `TURNSTILE_SECRET` and `TURNSTILE_ENABLED=true`.
  - «Platform admin» (from Task 6).

- [ ] **Step 1: Extend `smoke.sh`** first, and run it against the current local compose (`WEB_BASE=http://localhost:8080 deploy/smoke.sh http://localhost:8080`). Expected: FAIL on the web checks.
- [ ] **Step 2: Implement** the Dockerfile, compose, Caddyfile, `.env.example` and RUNBOOK. Local recipe: `API_DOMAIN=http://localhost:8081`, `WEB_DOMAIN=http://localhost:8080`, with the two HTTP ports published in a local override file `deploy/docker-compose.local.yml` (create it).
- [ ] **Step 3: Run** `docker compose -f deploy/docker-compose.yml -f deploy/docker-compose.local.yml up -d --build`, then `WEB_BASE=http://localhost:8080 deploy/smoke.sh http://localhost:8081`. Expected: ends with `SMOKE PASSED`. Check `docker images mudarris-web` is under 250 MB, and run `docker builder prune -f` afterwards (disk).
- [ ] **Step 4: Manual end-to-end on the local stack:**
  - sign up at `/signup` (Turnstile disabled);
  - set the slug, logo and accent in `/dashboard`;
  - open `/<slug>`, and register a student at `/<slug>/register`;
  - confirm the pending registration in `GET /api/sync/changes` as the owner;
  - request a reset (email `log` provider), and open the logged link shape with a token from the DB test helper at `/reset-password#token=…`;
  - create an admin via the CLI, log in at `/admin`, suspend the tenant, and see that `/<slug>/register` now shows closed.

  Record the results in RUNBOOK «Status».
- [ ] **Step 5: Commit** `feat(deploy): web container, caddy routing for mudarris.online, apk downloads, smoke`.

---

## Owner inputs this phase needs

- DNS: `mudarris.online`, `www` and `api` A records pointing to the VPS, which is still pending in the RUNBOOK.
- A Cloudflare account and a Turnstile widget, giving `TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET`.
- Final privacy policy and terms text. Drafts ship marked «مسودة».
- Marketing copy approval for `src/content/home.ts`, plus prices if the pricing page should go live before Phase 6.
- The demo teacher slug (`DEMO_SLUG`), backed by a real demo tenant with a filled page.
- The platform admin email(s). The owner runs `create-admin` and scans the otpauth URI into an authenticator app.
- APK builds from Phases 3 and 4 placed in `deploy/downloads/`.
- `RESEND_API_KEY` with a verified `mudarris.online` domain, so reset emails actually send (Phase 2d go-live item).
