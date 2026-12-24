# Notifications contract (Phase 2d)

The contract for the staff app (Phase 3), the family app (Phase 4) and the web `/reset-password` page (Phase 5).
Family request and response shapes are authoritative in `docs/FAMILY_API.md`; this file documents the staff routes
in full and only names the family routes, with links. A drift test checks the kind and route names here.

Notifications are **not** feed entities (`docs/SYNC_PROTOCOL.md`): they are read over REST, never through the change feed.

## Kinds

| Kind | Recipient | Audience | Money | Channel | Sent when |
|---|---|---|---|---|---|
| `attendance_present` | family | `both` | no | `school` | attendance `present` or `late` is marked |
| `attendance_absent` | family | `both` | no | `school` | attendance `absent` is marked |
| `homework` | family | `both` | no | `school` | a homework status is set |
| `homework_set` | family | `both` | no | `school` | the homework of a class is written (`class.log`), once for a class, to every active student of the group |
| `class_change` | family | `both` | no | `school` | a class is cancelled, moved or added, or is back as it was (`class.plan`), to every active student of the group; only a change from what the family was last told |
| `payment_recorded` | family | `parent` | **yes** | `money` | a counted payment is recorded |
| `invoice_extra` | family | `parent` | **yes** | `money` | an amount with a name is added to a month (`invoice.add_extra`); taking it off is silent |
| `fees_due` | family | `parent` | **yes** | `money` | fees are unpaid and the teacher turned the reminders on (`feeReminders`): see "Fee reminders" |
| `exam_result` | family | `both` | no | `school` | a result becomes family-visible, or its visible grade changes |
| `daily_summary` | family | `both` | no | `school` | once per day per student with activity |
| `pending_registration` | staff | none (permission `view_students`) | no | `staff` | a public registration arrives |
| `plan_limit` | staff | none (permission `manage_settings`) | no | `staff` | a student is created over the plan's student limit (at most once per Cairo day) |
| `billing` | staff | none (permission `manage_settings`) | no | `staff` | the subscription needs action: see "Billing alerts" |
| `billing_notice` | staff | none (permission `manage_settings`) | no | `staff` | a lifecycle nudge is due: see "Billing alerts" |

- Audience: `parent` = parent devices only, `student` = student devices only, `both` = either.
- **Money rule.** A student device never receives, lists or can mute money. For family rows a DB CHECK enforces it
  (`contains_money` implies audience `parent`; `payment_recorded`, `invoice_extra` and `fees_due` are parent-only). Filtering also happens at fan-out
  and at read. **The CHECK does not cover staff rows** (their audience is NULL): the refusal in the enqueue code is the
  only money guard for staff alerts, so a staff alert must never carry money.
- No notification is written for backfills older than 2 days (attendance, homework, the homework of a class), for a class that is over, for clears, for soft-deleted
  students, for uncounted payments or for a payment on a cancelled invoice (the money is taken; staff resolve it, and
  the copy would otherwise wrongly say "paid in full"). Attendance and homework notify once per (row, status): a re-mark with the same
  status is silent, and a flip back to an earlier status is not re-sent.

### Exam results

A result notifies when it becomes family-visible (the exam moves to `finished`, and the result is approved or has no
essays) and when a **visible** grade changes. Re-showing an unchanged grade (for example `finished -> running ->
finished`) is silent. The announcement is written in the same transaction as the cause (`exam.set_status`, regrade,
essay grading). **Retention caveat:** the announcement counter lives in the dedupe keys, which are pruned with the
notifications after 180 days; an old result whose grade is later re-derived and compared against a pruned history can
be announced again.

### Daily summary

- One summary per student with activity that tenant-local day, written from `dailySummaryHour` (default 21) until local
  midnight (IANA zone, DST-aware), never late. `dailySummaryEnabled=false` turns it off. Settings: `profile.patch`.
- One row for parent and student alike. It is about the day and never carries money: what is owed has its own reminder.
- **Attendance** shows the most serious status when a student is in several groups: absent over late over present.
- **An exam line is keyed on the result's first visibility** (`familyVisibleAt`), not on later grade changes.
- A result that becomes visible after that day's summary was sent never appears in a summary; the `exam_result` push
  covers it.

### Fee reminders

- Off until the teacher turns `feeReminders` on (`profile.patch`): asking a family for money is his to decide.
- Written from 17:00 tenant-local time, one per student per day at most (dedupe key `fees_due|<student>|<day>`), on these days of
  an unpaid month: two days before its `dueOn` when that is the last day of the month, or on the `dueOn` of a teacher who collects at
  the start of the month (`billDay` up to 15), the day it becomes overdue (`dueOn + graceDays + 1`),
  and the same weekday for three weeks after that. Then no more: the teacher takes it from there.
- One message says everything owed by then, by its months, with the last day to pay while nothing is late, and where to transfer
  (`payWallet`, `payInstapay`) when the teacher named it. A month whose first reminder is still ahead is not in it.
- Not for a student who is not active, and not when his credit covers all of it. A day the server missed is not sent late.

### Billing alerts (Phase 6)

Three staff kinds, all gated by `manage_settings` (the owner always sees them) and none of them carrying an amount:

- `plan_limit`: written by the command that created a student beyond the plan's limit (the student is kept and
  flagged `overLimitAt`). Dedupe key `plan_limit|<Cairo day>`, so one alert per day however many students go over.
- `billing`: written by the billing job when a renewal is coming up, a charge failed, the grace period is on its
  last day, the subscription was suspended, the saved card can no longer be used, or a pending plan change was
  dropped because the tenant no longer fits the plan. Each is deduped per event (per Cairo day for the ones that can
  repeat). The renewal-reminder, payment-failed, last-day and suspended alerts are also emailed to the owner; a mail
  failure never undoes the state change.
- `billing_notice`: the lifecycle nudges (`trial_d1`, `trial_d7`, `trial_d25`, `trial_d29`, `trial_expired`,
  `renewal_m3`, `past_due_d0`, `past_due_d3`, `past_due_d5`, `winback_d7`, `winback_d30`), each sent once per kind
  and period. `trial_d7` is skipped for a tenant that finished the onboarding checklist.

## Push payload

FCM HTTP v1, Android, high priority, TTL 24 h. `notification` carries Arabic `title` and `body`.

| Field | Value |
|---|---|
| `data.notificationId` | the notification id |
| `data.kind` | one of the kinds above |
| `data.tenantId` | tenant uuid |
| `data.studentId` | family rows only |
| `data.audience` | family rows only (`parent`, `student`, `both`) |
| `android.notification.channel_id` | `money`, `school` or `staff` (create the channels in the app) |
| `android.notification.tag` and `android.collapse_key` | = `notificationId` |

Delivery is at-least-once (see below), so **apps must dedupe by `notificationId`**: a resend replaces the same banner,
and the app must not count it twice. On a push, refresh with the normal GET routes (`FAMILY_API.md`, "Freshness"). The
push token is never logged by the server.

## Staff routes

All need a staff access token. Writes are limited to 30 per minute per user (`429 rate_limited`).

### `PUT /devices/push-token`

Body (strict): `{ "token": string 1-4096, "platform": "android", "deviceName"?: string up to 100 }` -> `204`.
Upserts on (tenant, token). A token already held by another staff user of the tenant (shared phone) is re-pointed to
the caller. Call after login and on every FCM token refresh.

### `DELETE /devices/push-token`

Body (strict): `{ "token": string }` -> `204`. Deletes the caller's own row for that token; an unknown token or someone
else's row is a silent no-op.

### `GET /alerts`

Query: `limit` (1-50, default 30), `before` (an alert id from this list; unknown is `400 validation_failed`). Any other
key is `400`. Response `200`:

```json
{ "items": [ { "id": "uuid", "kind": "pending_registration", "title": "...", "body": "...", "data": { }, "createdAt": "ISO", "seen": false } ],
  "unseen": 0, "next": "uuid | null" }
```

Newest first (`createdAt`, then `id`). The owner sees every staff alert; others see the kinds whose permission they
hold (`pending_registration` needs `view_students`; `plan_limit`, `billing` and `billing_notice` need
`manage_settings`). `next` is the `before` for the following page, or `null`.

### `POST /alerts/seen`

Body (strict): `{ "upTo": uuid }` -> `204`. `upTo` must be a visible alert, else `404 not_found` (identical to an
unknown id).

### Auth routes that touch tokens

- `POST /auth/logout` body `{ refreshToken, pushToken? }` -> `204`. **The app must send `pushToken` on logout.** Staff
  tokens are unique per tenant: without it, a phone that moves between tenants keeps receiving the old tenant's pushes.
- `POST /auth/change-password` drops the current phone's push token. **The app must register its token again
  afterwards** (`PUT /devices/push-token`).
- `POST /auth/password-reset/request` body `{ email }` -> always `202 {"status":"sent"}` (no enumeration; the email is
  sent after the response). The link carries the token **only in the URL fragment**. While the server sends no mail at all
  (`EMAIL_PROVIDER=log`) the answer is `{"status":"email_off"}`, for everybody alike, and no token is made: the app and the
  website then lead to `/contact`, and the platform admin gives a link by hand.
- `POST /auth/password-reset/confirm` body `{ token, newPassword }` -> `204`. A reset revokes all of the user's
  sessions and push devices.
- **Web `/reset-password` page (Phase 5) must:** read the token from the URL fragment and clear it at once with
  `history.replaceState`; send `Referrer-Policy: no-referrer`; load no third-party scripts.

## Family routes

Documented in `docs/FAMILY_API.md` (authoritative for request and response shapes, scopes, rate limits and errors):

- `GET /family/notifications` ([section](FAMILY_API.md#get-familynotifications))
- `POST /family/notifications/seen` ([section](FAMILY_API.md#post-familynotificationsseen))
- `GET /family/notification-preferences` ([section](FAMILY_API.md#get-familynotification-preferences))
- `PUT /family/notification-preferences` ([section](FAMILY_API.md#put-familynotification-preferences))
- `PUT /family/push-token` ([section](FAMILY_API.md#put-familypush-token))
- `DELETE /family/push-token` ([section](FAMILY_API.md#delete-familypush-token))

## Semantics

- **Seen** is a monotonic watermark, per device (family) or per membership (staff): `upTo` sets it to the created time
  of that notification, an older `upTo` never un-sees, and `unseen` counts visible rows newer than the mark. A row
  committed after a later-stamped row may appear already seen (rare, accepted).
- **Mute** is per family device, push only. The in-app list is unaffected. A student cannot mute (or see) money kinds.
  Staff have no mute. Mute applies at **fan-out time** (when the delivery row is written) and is not re-checked when the
  push is sent: a push already queued when the user mutes (for example deferred by quiet hours, or retrying) may still
  arrive once.
- **Quiet hours** (`quietHoursStart`/`quietHoursEnd`, tenant-local hours, may wrap midnight, set by `profile.patch`)
  defer the **push** to the next local `quietHoursEnd:00`. The in-app row is immediate. Nothing is lost.
- **Order.** What is happening now goes first: `daily_summary` and `fees_due` are told to every family at one hour, so
  their pushes wait behind any other that is due (`can_wait`).
- **Retry.** A failed send retries with exponential backoff from 30 s, capped at 1 h (a provider `Retry-After` is
  honoured), up to 8 attempts, then `failed`. A push older than 24 h is `expired` and never sent.
- **At-least-once.** A crash between send and ack resends after the lease; same collapse key, so one banner.
- **Revoked tokens.** The token is resolved again at send time: a revoked device or rotated code receives nothing.
- **Retention.** Notifications (and their deliveries) are pruned after 180 days.

## Device-token lifecycle

1. Register after login or redeem (`PUT /devices/push-token` or `PUT /family/push-token`) and again on **every FCM token
   refresh**.
2. Delete on logout (staff: pass `pushToken` to `POST /auth/logout`; family: `DELETE /family/push-token`).
3. The server prunes dead tokens itself: FCM errorCode `UNREGISTERED`, or an `INVALID_ARGUMENT` whose message names the
   registration token, marks the delivery `dead` and removes that token everywhere. The app only has to register again
   when it gets a new token. A `SENDER_ID_MISMATCH` or a bare 404 is treated as a server config error (logged, retried),
   never as a dead token. A breaker protects against a misconfigured deploy: once a worker run has at least 10 outcomes
   and more than half are dead, it stops pruning for the rest of that run and leaves the remaining rows to retry.
4. A staff token re-registered by a different staff user (a shared phone) becomes a new device row: the previous user's
   queued pushes to it are skipped, never delivered to the new user. Re-registering by the same user is idempotent.
5. After `POST /auth/change-password`, register again (the current phone's token was dropped).
