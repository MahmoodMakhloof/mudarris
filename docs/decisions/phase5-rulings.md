# Phase 5 (web + platform admin): controller rulings and open items

I executed docs/superpowers/plans/2026-12-02-mudarris-phase5-web.md autonomously with SDD on 2026-12-02 and 2026-12-03. Subagents ran on Sonnet, and the controller supervised. Preflight found 16 conflicts (C1–C16, see the plan workspace). This file records the decisions for the owner to review. Each ruling ends with what it costs if it is wrong.

## Rulings
- **P5-ALL.** I accepted every preflight ruling C1–C16 as written:
  - one migration per task, numbered from 0031 to 0035;
  - the audit timestamp column is `at`, and the audit actor is `admin`;
  - no Docker image builds happen on the dev machine.

  Cost if wrong: rework on individual items.
- **P5-ORDER.** The backend tasks (1–7) ran first. The web tasks waited until the Phase 0 brand kit was merged into main.
- **P5-ADMIN-SESS.** Admin sessions are hardened as follows:
  - Reusing a refresh token revokes the whole session and writes the audit row `admin.token_reused`.
  - The admin access token carries a `sid` claim, and every request is checked against the session's revoked state.
  - Logout revokes that session.
  - The RUNBOOK has a SQL command that revokes every admin session.

  Cost if wrong: an admin is logged out more often than necessary.
- **P5-AUDIT.** The admin audit viewer hides exam answer keys (`correctOptions`, `acceptedAnswers`) as well as credentials. Audit data counts as personal data, because it includes student details and money. In the UI it is collapsed by default. Cost if wrong: the admin cannot see answer keys in the audit (the teacher app still shows them).
- **P5-SIZING.** Width and height sizing utilities that don't depend on text direction are allowed under the "logical properties only" rule. Cost if wrong: none.
- **P5-CSP-NAV.** Pages that load Turnstile, and so have a page-specific CSP, are reached only by a full page navigation. Cost if wrong: one full page load when the visitor clicks the call-to-action.
- **P5-OG.** Share images:
  - A name containing Latin letters or digits falls back to the default share image in v1.
  - Input is capped at 60 graphemes for the name, and at 3 subjects or 60 characters for the subject line.
  - An in-process cache keeps up to 300 images.

  Cost if wrong: teachers with Latin names get the generic card.
- **P5-SIGNUP.** Turnstile is required only on web signup (`/auth/web/signup`). In-app signup (`/auth/signup`) keeps its per-IP throttle and requires `acceptTerms: true`, but has no Turnstile, because the Flutter app cannot show it. Cost if wrong: bots can sign up through the app endpoint, limited only by the IP throttle. Phase 6 may make signup web-only.
- **P5-INTERNAL.** An API request with no `X-Forwarded-For` header came from the web container inside the compose network, so it is exempt from the public page limit of 300 per minute per IP. Only Caddy publishes ports, and Caddy always sets that header. Cost if wrong: if the API port is ever published, a client that leaves out the header bypasses the page limit. The RUNBOOK warns about this.
- **Final review, D-I1.** The home page stays static. The demo button fetches `/web-api/demo`, which reads `DEMO_SLUG` when the visitor opens the page. `SITE_URL` stays fixed at build time.

## Before merge
- Run all Playwright specs once browsers can be installed (this needs network). This covers the Task 12 browser tests and `editor.spec.ts`, `admin.spec.ts` and the rest. None of them has been executed yet.

## Before launch (owner)
- VPS and DNS: three A records, for the apex, www and api hosts.
- An S3 bucket and keys.
- A Turnstile widget (site key and secret).
- On the first build, confirm that the `node:22.22-alpine` tag exists and that the web image is under 250 MB.
- Do the manual end-to-end flow on the VPS (see the RUNBOOK VPS checklist).
- Confirm the legal text (privacy and terms), the pricing, the trust claims on the home page and the contact email.
- Keep these offline: the Android keystore and its passwords, `deploy/.env`, and the restic password.

## Deferred
- Negative caching of unknown slugs; Turnstile action binding; a cap on how often a teacher can change their slug; a separate DB role for admin authentication; a "show phone" opt-in for `contactPhone`; stripping bidi control characters on the API side; a stale-while-error fallback for the sitemap.
- Phase 6: when a `trial` or `past_due` tenant is restored, it becomes `active`.
