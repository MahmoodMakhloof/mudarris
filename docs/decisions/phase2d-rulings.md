# Phase 2d (notifications): controller rulings and deferred items

I executed docs/superpowers/plans/2026-12-01-mudarris-phase2d-notifications.md autonomously with SDD on 2026-12-02. This file records the rulings I made along the way, for the owner to review. Before execution, the plan was rebased onto 2c/2e (ed3e3ab) and a preflight scan found 13 conflicts. C1–C8 and C13 were applied directly in the plan.

## Rulings
- **C9.** After the 180-day retention prune, the exam announcement counter can announce the same result again. This is documented. If it is wrong, the cost is one extra push that is still truthful.
- **C10.** FAMILY_API.md is the authority for family request and response shapes. NOTIFICATIONS.md names the family routes and links to them. If it is wrong, readers have two places to check.
- **C11.** The dead-token test puts the second delivery in a later run. There is no locking across worker slots. If it is wrong, the cost is a flaky test.
- **C12.** FakeEmailSender has `settled()`. The request path never awaits the email send, which keeps the endpoint safe against account enumeration. If it is wrong, the cost is a flaky test.
- **C13.** The exam-result dedupe key is `exam_result|<resultId>|<n>`. A notification goes out only when the visible score or total changes. Showing the same grade again sends nothing, and a change in rank alone sends nothing.
- **C14.** The honorific for `miss` is «ميس», the common Egyptian spelling. If the owner prefers «مس», it is a one-string change.
- **C15.** LogEmailSender may print the reset link in development. The implementation is stricter than this and never prints it.
- **C16.** A push token is treated as dead only on UNREGISTERED, or on an INVALID_ARGUMENT that names the registration token. SENDER_ID_MISMATCH and a bare 404 are treated as config errors: they are logged and retried, so a deploy with the wrong Firebase project cannot wipe every token. A breaker stops pruning for the rest of a run when at least 10 outcomes are in and more than 50% are dead. If it is wrong, a truly dead token keeps retrying for up to 8 attempts or 24 h.
- **C17 (parked).** The breaker works per run. Across runs it slows mass pruning but does not stop it, and at low volume it rarely trips. Planned follow-up: defer pruning to the end of the run so that a tripped run prunes nothing, or keep a rolling window at the worker level.

## Decisions made in tasks (accepted)
- A money notification is refused for staff audiences in code. This is the only guard, because the DB CHECK does not cover staff rows, where audience is NULL.
- When a staff push token moves to another user, the old row is deleted and a new row is inserted, so old pending deliveries are skipped. If two users register the same token concurrently, the first writer wins.
- Quiet hours are cleared with `!== undefined`, so an explicit null clears them.
- In the daily summary, attendance shows the most serious status (absent, then late, then present). An exam line is keyed on the result's first visibility.
- No payment notification is sent for a cancelled invoice.
- Change-password and password reset delete all of the user's staff devices, so the app must register the device again.

## Deferred
- The OAuth token cache should be cleared only when the cached token is the one that got the 401. The OAuth error label is cosmetic.
- Clamp the claim lease in SQL. The app already clamps it.
- Switch the drift fixture to a real `attendance.mark` once the date check and the hook share a clock.
- Add an AMOUNT_KEYS check on parent `items[].data`. Fix the blank lines in FAMILY_API.
- Add explicit `tenant_id` filters in the daily-summary queries (defence in depth; RLS already scopes them).
- Take a per-user lock in the password-reset request, confirm and change-password paths. The race is narrow.
- Add a test that the retention cap of 20000 → 10000 is enforced.
- Run CI migrations as a non-superuser owner, so the owner policies get exercised (pre-launch).
- Derive the drift-test route list from controller metadata.
- Re-check mute at claim time. Today mute applies at fan-out, as documented.
- Password-reset request: move the token transaction off the request path, to remove the timing side channel. Use ipBucket for the reset throttle keys.
- The web `/reset-password` page (Phase 5) must clear the URL fragment, send `Referrer-Policy: no-referrer`, and load no third-party scripts.
- Go-live: turn Resend click tracking off for the sending domain.
- Flake watch: family-isolation, family-auth and repricing have each failed once under `-w 3`. They now have 90 s timeouts. Keep the jest JSON output in CI.
