# Finish pass (2026-12-22): rulings and what is left for the owner

The seven phases were merged into `main` on 2026-12-15 without ever running together: GitHub Actions had not
started yet, the build machines had no Postgres, and no browser could be installed. This pass ran everything
for the first time, fixed what that showed, and closed the gaps a first walk through the product turned up.
Branch: `claude/finish-and-polish`. Each ruling ends with what it costs if it is wrong.

## What ran for the first time

| Check | First result | Now |
|---|---|---|
| `api` workflow (lint, typecheck, build, migrate, unit, e2e on Postgres 17 + Redis) | 18 of 775 e2e tests failed | green |
| `web` workflow (lint, typecheck, vitest, build, deploy file checks, Playwright) | 3 of 38 browser tests failed | green |
| `flutter` workflow (Dart API package, kit, teacher app, family app) | 1 Dart drift test failed | green |
| `design` workflow | green | green |
| Manual end to end on a real API: sign up, edit the page, public page, registration form | not possible before | done locally (web + API + Postgres) |

The 18 API failures were all the phases disagreeing with each other, not flaky tests:

- Sign-up writes two feed rows since Phase 6 (`teacher_profiles`, then `tenant_billing_summary`); the Phase 2 specs
  still counted one.
- `GET /family/invite-link` (Phase 6) was missing from `FAMILY_API.md`, the isolation matrix and the Dart decoders.
- `NOTIFICATIONS.md` did not name `plan_limit`, `billing`, `billing_notice`.
- The public page limit test predated ruling P5-INTERNAL (no `X-Forwarded-For` means the web tier, not limited).
- Two real bugs, below (F-REFERRAL, F-ETAG).

## Rulings

- **F-REFERRAL (bug).** `POST /admin/referrals/:id/resolve` always answered 500: `ON CONFLICT (provider_event_id)`
  did not repeat the predicate of the partial unique index. Fixed in `referral.repo.ts`. Cost if wrong: none.
- **F-ETAG (bug).** Express added its own weak `ETag` to every JSON body, so `GET /family/exam-lan/credentials`
  (`no-store`, fresh nonces) carried one, against `FAMILY_API.md`. Express's automatic ETag is now off
  (`applyHttpDefaults`); the family ETags from `FamilyEtagInterceptor` are the only ones. Cost if wrong: a client
  that relied on the weak ETag of a non-family route loses its 304s (none does: only the family app sends
  `If-None-Match`).
- **F-HYDRATE (security).** A form submitted before React hydrates is a native GET of the page, with every field in
  the URL: passwords on login, sign-up, reset and admin login, the phone on the registration form. Submit buttons
  are now disabled in the server HTML and switch on at hydration, and every form declares `method="post"`.
  Cost if wrong: with JavaScript off the buttons stay disabled (the forms never worked without it).
- **F-TITLE.** Every surface prints `<honorific> <displayName>`, and teachers type their title into the name box, so
  pages read «أستاذ أ. سامي». Sign-up and `profile.patch` peel one leading title off (`teacher-name.ts`): «أ.»/«أ/»
  is dropped; a title word («مستر», «أستاذة», "Miss"...) becomes the honorific unless the patch sets one. «د.» and
  «م/» are left alone (no honorific for them). Documented in `SYNC_PROTOCOL.md`. Cost if wrong: a teacher whose
  real name starts with one of these words followed by a space loses that word; they can see it on their page and
  there is no such common name.
- **F-SIGNUPTITLE.** The website's sign-up asks for the title (four chips, none preselected, required) and sends it
  as `honorific`; both sign-up routes accept it and it wins over a typed title. Before, every teacher who signed
  up on the website was «أستاذ» until they found the setting, so a woman's first page read «أستاذ هدى». The apps'
  sign-up is unchanged (their first-run screen already asks). Cost if wrong: one more tap at sign-up.
- **F-GENDER.** The public page spoke of every teacher as a man: «مدرس فيزياء» above the name (and as `jobTitle` in
  the page's JSON-LD), and «هيتواصل معاك يأكد» on the registration card and the registration page. They now follow
  the profile's gender («مدرسة», «هتتواصل معاك تأكد»), like the success message already did. Cost if wrong: none.
- **F-PREFILL (bug).** A form in the server HTML can be filled before its scripts arrive (a slow phone, a password
  manager, the browser restoring fields). React did not know: on submit it reported every field as empty, and on
  its next render it cleared them. Login, forgot-password, sign-up and the admin sign-in now take over what the
  form already holds right after hydration (`use-adopt-prefilled.ts`); a browser test holds the scripts back to
  prove it. The registration form and the editor are not affected (their fields appear after a client fetch).
  Cost if wrong: none.
- **F-STATUS (bug, the Phase 5 deferred item).** `POST /admin/tenants/:id/status` wrote `tenants.status` directly:
  the subscription row and the synced billing summary did not follow, and lifting a suspension made every teacher
  `active`. It now goes through `SubscriptionService` like the billing admin routes: back to `active` while paid
  time remains, to `trial` while the trial runs, otherwise a fresh `past_due` grace period; `active` on a teacher
  who is not suspended is `409 no_change`. Cost if wrong: an admin who wanted to force `active` must grant time
  with the billing admin routes instead.
- **F-SLUGCAP.** One teacher holds at most 3 old page addresses at a time (`MAX_HELD_SLUGS`); a rename away while
  3 holds are live is `409 slug_change_limit`, and taking back one of its own held addresses is always allowed.
  Cost if wrong: a teacher who renames four times inside 90 days must wait or go back to an old address.
- **F-BIDI (a Phase 5 deferred item).** Direction overrides and isolates (U+202A-202E, U+2066-2069) are removed from
  the profile's text fields, sign-up names and the public registration form when they are written, and from
  everything `GET /public/t/:slug` returns (so text stored earlier, group names and places are covered too). LRM,
  RLM, ALM and the joiners stay. Cost if wrong: a teacher who used an override on purpose loses it.
- **F-S3.** The S3 client gives up on a bucket that does not answer: 3 s to connect, 10 s per request, 3 attempts
  (about half a minute at worst). `requestTimeout` alone only logs a warning in the current AWS SDK and keeps waiting;
  `throwOnRequestTimeout` is what ends the request, and a unit test holds it against a socket that never answers.
  Cost if wrong: a slow but healthy bucket fails a transfer that needs more than 10 s (the largest object is 1.5 MB).
- **F-PRICING.** The pricing page is built and pinned by a test to `apps/api/src/billing/plans.ts` (199 / 399 / 699,
  yearly = 10 months, 30-day trial), but `published` stays `false`: the growth design marks the numbers as still to
  be confirmed by the owner and the beta teachers. Cost if wrong: one boolean in `apps/web/src/content/pricing.ts`.
  *Replaced on 2026-12-23: plans and the switch are in the admin site, see `plans-rulings.md`.*
- **F-WEB-UX.** Small things found by using the site on a phone: show/hide on password fields; the name fields say
  "without a title"; the contact phone field says it is public; addresses in hints keep their left-to-right order;
  the address availability note sits on the address line instead of an empty row kept for it; the marketing
  header is sticky; the footer links the features and the apps page (nothing linked `/download` before); the hero
  no longer repeats the wordmark on a phone. The public teacher page is unchanged: its layout is the brand screen
  (the Phase 0 mockup, removed with the old identity), including a page with nothing filled in yet. Cost if wrong: taste.
- **F-APPNAME.** The teacher app's sign-up shows «الاسم فقط، بدون لقب» in the empty teacher name field. F-TITLE is on
  the server, so both apps get it. Cost if wrong: one placeholder.
- **F-DEPLOY (bugs).** The production stack had never been started, and it could not start: `docker-compose.yml` did not
  pass the Phase 6 billing variables, and the image refuses the default `fake` gateway. The nightly backup could not run
  either: `backup.sh` sourced `deploy/.env`, where `EMAIL_FROM=Name <address>` is a shell syntax error. The plain-http local
  recipe could not boot (the API wants an https origin) and is replaced by `*.localhost`. The `deploy` workflow now builds,
  starts, smokes, backs up and restores the real stack. Cost if wrong: none.
- **F-PAYOFF.** `BILLING_GATEWAY=off` is how production runs before Paymob: `503 payments_closed` at checkout, no charge, no
  webhook, and no billing job, so no trial expires. Cost if wrong: free use until `paymob` is set. Trials that ended
  meanwhile are suspended by the first job run after the switch: extend them first (RUNBOOK "Before payments open").
- **F-JOIN (bug).** The invite link the API hands out (`/join?ref=...`) was a 404 on the site, and `join` was free to claim as
  a page address. It redirects to sign-up, which now sends the code. Trial emails link `/pricing` (there is no `/plans`) and
  no longer offer an import guide: neither the guide nor an import feature exists. Cost if wrong: none.
- **F-SCREENS.** Every main screen of both apps is rendered on a 360 px phone with the real fonts (`test/screens`, fails on
  overflow; pictures in the `android` workflow). Fixed from the first look: homework buttons cut to «لـ…», two title bars on
  nested pages (the sync badge therefore shows on the tab roots only), scores reading «20 / 17», amounts breaking before the
  currency, the child's name squeezed out of the family header. Cost if wrong: taste.
- **F-AGENTS.** `next dev` writes `apps/web/AGENTS.md` (instructions for coding agents). It is not committed; the
  owner decides whether it belongs in the repository.

- **F-ADMIN-BILLING.** The billing admin (subscriptions, payments, revenue, referral rewards) had API routes and no
  screen, behind a shared token that named nobody. The admin site now has them: a subscription section on each
  teacher's page, `/admin/billing` and `/admin/referrals`. The routes accept a signed-in admin as well as the token
  (`AdminAnyGuard`), and every change is audited under that admin's id; the log shows the email. Cost if wrong: an
  admin account can now change money states without the second secret; it already needs a password and a TOTP code.
- **F-CASH.** A teacher who paid outside the gateway could only be given «free months», which left a trial as a trial,
  showed no revenue and paid no referral reward. `POST /admin/tenants/:id/record-payment` (0038 adds the methods
  `cash` and `bank_transfer`) records a real payment through the same path as a gateway one, at the list price, with
  checkout's rules (`billing/plan-change.ts`, now shared). It works while payments are closed. The caller's payment id
  makes a retry harmless. Cost if wrong: no discount or partial amount can be recorded, and there is no undo.

## Before launch (owner)

Nothing here can be done from a build machine. The earlier phase files list the details.

- **Server and DNS:** the VPS, three A records (apex, `www`, `api`), an S3 bucket with keys, a Turnstile widget.
  Then the RUNBOOK VPS checklist and `deploy/smoke.sh`.
- **Paymob:** a merchant account, then every section of `PAYMOB_VERIFICATION.md` against the sandbox. Nothing in
  billing has met the real gateway yet.
- **Firebase and Google Play:** the Firebase project for push, the Play developer account, and the device checks in
  `TEACHER_SMOKE.md` and `FAMILY_SMOKE.md`. The Android keystore backed up offline.
- **Words and numbers:** the legal text (privacy and terms are still marked drafts), the prices (then
  `published: true`), the trust claims on the home page, the contact email, and the Egyptian/MSA copy dialect.

## Deferred

- One run of the S3 contract suite against the real bucket. It passes in CI on a real S3 server, signed Content-Length
  included.
- The storage GC (Phase 2c). It deletes files, so it waits for the contract run above and a real bucket.
- Refusing a signed PUT for an answer photo that already exists (Phase 2c, T7-m3). The safe rule is narrower than
  the note says: refuse only a photo id that a stored result already names, and list it beside `items` instead of
  failing the batch. An object that merely exists must stay writable, because the app asks again after a failed
  or unconfirmed upload (`photo_upload_queue.dart`), and it skips a whole batch of 50 on any error. It needs the
  app side tested on a device, so it was not done here.
- The sitemap fallback (Phase 5) needs no code: Next keeps answering from the last good copy of the API read
  while the API is down (checked with the API stopped: the teacher pages stayed listed). Only a cold cache
  during an outage lists the marketing pages alone.
- Turnstile action binding (Phase 5). A mistake in it fails every sign-up and registration once Turnstile is on,
  and it cannot be checked without a real widget: do it with the keys in hand.
- Negative caching of unknown slugs (Phase 5): a load matter, nothing at launch size.
- Server-side pruning of `family_devices` (P4-I6SERVER). Pruning by "not seen for N days" would also cut off a
  parent who reads the notifications and never opens the app; it needs a rule that cannot do that.
- A group archive command and a clearable `maxStudents` (Phase 3): they need screens in the teacher app.
- The apps on a real device: both release APKs build in CI and the screens were reviewed as pictures, but push, camera, the
  LAN exam and the keystore need the two SMOKE checklists.
- The teacher app's settings pages read the profile once per visit (`ProfileLoader`). After a name is saved with a
  title in it, the page keeps showing the name as typed, and the old title selected, until it is opened again;
  what is stored and what families see is already right.
