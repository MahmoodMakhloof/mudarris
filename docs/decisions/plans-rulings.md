# Plans in the admin site (2026-12-23): rulings

The owner asked for the plans to be managed from the admin panel instead of being written in the code. Until then they
were constants in the API, copied into the website and named again in the teacher app. How the page is used is in
`docs/RUNBOOK.md`, "Plans and prices". Each ruling ends with what it costs if it is wrong.

- **P-SOURCE.** One place: the `plans` table and the one row of `billing_settings`, written only by `AdminPlansService`.
  The API reads them through `PLAN_CATALOG`; the website, the app and the emails get names, prices and limits from the
  API and hold none of their own. Seeded with what was in the code (199 / 399 / 699 a month, a year for ten months, a
  30-day trial on محترف), so nothing changes until an admin changes it. Cost if wrong: none, it is the request.
- **P-WHO.** Mudarris is for one teacher and their assistants, and says so (the owner confirmed it on 2026-12-23): in the
  first lines of the website, its questions, the pricing page and the app's sign-up screen. A centre of several teachers
  needs what the data does not have: a student in several groups, a teacher on each group and their share. So the top plan
  is called خبير; «سنتر» would sell it to the wrong people. Its code is still `center`, which nobody sees. «السنتر» stays
  wherever it is the place the teacher works in. Cost if wrong: words, until the day centres are a product of their own.
- **P-PRICE.** A new price is for new subscriptions at once and for current ones from their next renewal. Nobody is
  charged an amount other than the one we wrote to them: the first time a renewal is priced, the amount is kept
  (`renewal_quoted`) and stands for its reminder, its link and its card charge. Revenue figures use the price each
  subscription was bought at. Cost if wrong: `quote()` in `billing.job.ts`.
- **P-LIMITS.** Limits and names change for everybody on the plan at once, because the subscription points at the plan
  and holds no copy. Lowering a limit below what teachers already use asks for a second yes and says how many they are.
  Cost if wrong: a teacher who suddenly cannot add a student; raise the limit again.
- **P-HIDE.** Plans are hidden, never deleted, and one is always visible. A hidden plan keeps renewing for whoever paid
  for it. That is also how a price is raised for new teachers only, and how one teacher gets a price of their own (an
  admin may record a payment on a hidden plan). Cost if wrong: a list of hidden plans that grows.
- **P-ORDER.** The lower of two plans is the one with the lower monthly price; there is no ranking to maintain. It
  decides the order of the list and what counts as a downgrade in the middle of a paid period. Cost if wrong: a column.
- **P-SWITCH.** Prices stay off the website until an admin turns them on; the confirmation repeats every price first.
  The app always shows them to a signed-in owner, who needs them to pay. Cost if wrong: one button.
- **P-PAGE.** `/pricing` is rendered per request from an API answer kept for 5 minutes. When the API is down and nothing is
  kept it says the plans could not be shown, never that prices are not out yet. Cost if wrong: one page.
- **P-TRIAL.** The trial's length (7 to 90 days) and plan are settings too, for sign-ups from then on. Cost if wrong:
  `extend-trial`.

## Found on the way

- **P-LATE (bug).** The emails of day 1 and day 7 of a trial went out a day late: the day was counted back from the end of
  the trial, which is the last second of its day. It is counted from sign-up now, which also keeps the emails right
  whatever the trial's length. Cost if wrong: none.
- **P-INDEX (speed).** Loading a year of 200 teachers with 1,000 students each on a two-core machine stopped at 26
  attendance marks a second: every mark looked for the family's phones by access code, without an index. With
  `family_devices_access_code_idx` (migration 0040) the same machine takes 228. Cost if wrong: a few megabytes of index.
