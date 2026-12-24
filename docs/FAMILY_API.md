# Mudarris family API (Phase 2e)

Read contract for the Flutter Family app (Phase 4) implementer. It describes what the server does today, derived
from `apps/api/src/family/**`. A drift test (`apps/api/test/family/family-api-doc.e2e-spec.ts`) fails CI if a
family route (any method) is missing here, if this file names one that does not exist, or if the keys of a live `GET`
response differ from the keys of the JSON example below. When you add a family route: add its `## <METHOD> /family/<path>`
section (with `Scope:` and `Nullable:` lines and, when it returns a body, a `Response (parent):` example) here in the same change.

Family devices **only read data, plus their own push token, mute preferences and seen mark** (Phase 2d). All teacher-side writes go through the staff protocol (`docs/SYNC_PROTOCOL.md`).

An example value of `"<optional>"` means the key may be absent. Example values are illustrative; the key
structure is checked, and so is nullability: every section has a `Nullable:` line listing the key paths (relative to the
response root, `[]` = every array element) whose value can be `null`. **Any documented key not listed there and not
`"<optional>"` is always present and never `null`.** A drift test asserts this against live responses. Text is UTF-8
and often Arabic (right-to-left); never assume ASCII or a text direction. Counts objects (`counts`) omit a status whose count is 0. A `null` object (for example
`group`, `currentInvoice`, `lastPayment`, `latestExam`) is documented in prose where it can occur.

## Auth and 401 semantics

- Redeem a teacher-issued access code once with `POST /family/redeem` and keep the returned `deviceToken` in secure storage.
- Send `Authorization: Family <deviceToken>` on every other request. Staff `Bearer` tokens are never accepted here, and device tokens are never accepted on staff routes.
- Any authentication failure is `401 unauthorized` with the single fixed message `Invalid device token`. The causes are not distinguishable: missing or unknown token, device revoked by the teacher, access code rotated or deactivated, and the student deleted (or no longer present).
- **On a 401 the app must drop the stored key and return to the code-entry screen. It is never retried.**
- `GET /family/me` is the cheapest way to check a stored token at app start.

## Scopes and `AMOUNT_KEYS`

Each access code has a `scope`, returned by `/family/me` and echoed in `/family/home`:

- `parent`: full view including money and teacher notes.
- `student`: the same learning data and **no amount at all**.

A student-scope response never contains a key from `AMOUNT_KEYS` at any depth:
`amount, gross, discount, adjustmentsTotal, net, collected, paid, remaining, overpaid, balance, creditBalance, outstanding, outstandingTotal, price, pricePerMonth, pricePerSession, customMonthlyFee, fee`.
Marks are not money: exam `score`, `totalMarks`, `marks` and `maxMarks` are decimal strings such as `"17.00"` (and `percent` a number) and are returned to both scopes.

Scope rules by route:

- `GET /family/money`, `GET /family/invite-link` and `POST /family/consent` are parent-only. A student token gets `403 forbidden_scope`.
- The student home carries `subscription` (`state` plus `month`, no amount) instead of the parent `money` block. `state` is one of `overdue | due | paid | none`: `overdue` when any live invoice is past its grace, `due` when the earliest unpaid invoice up to the current month is still inside its grace, `paid` when invoices exist and none is owed, `none` when there is no live invoice or only future-month unpaid ones. A student device uses it only to remind the parent.
- Teacher notes on attendance and homework (`notes`) are **parent scope only**; the key is absent in student scope.
- Never exposed to either scope: staff ids, payment internals (reopen and voided events, notes, timestamps beyond the shown date), the invoice pricing snapshot, money conflicts and adjustment proposals, phones, parent contact data, discount fields, family id, card code, billing rules and the tenant status.
- Teacher-provided text (display name, slogan, bio, group name, location) is returned verbatim. All other strings are enum keys the client localizes.
- Tenants in any status (`trial`, `active`, `past_due`, `suspended`) stay readable; a suspended teacher's data is kept read-only.

## Caching (ETag)

Every `GET /family/*` response (200 and 304) carries (the `PUT`/`POST`/`DELETE` routes never carry an `ETag`):

- `ETag: "f1.<22 chars>"`: `f1.` plus the first 22 characters of `base64url(sha256("f1|" + scope + "|" + canonicalJson(body)))`. The hash is of the response body, so it changes whenever anything the response contains changes, including things that change with no row written (an invoice turning overdue at tenant midnight, a changed grace period).
- `Cache-Control: private, no-cache`
- `Vary: Authorization`

Send `If-None-Match: <etag>` (a comma-separated list is accepted, a `W/` prefix is ignored, `*` matches). When it matches the server answers `304` with an empty body: keep showing the cached body.

- **A 401 always wins over a 304.** Authentication runs before the ETag comparison, so a revoked or rotated device can never keep reading through a cached ETag.
- The scope is part of the hash, so a student token never gets a 304 for a parent's cached body.
- Keep one cache entry per URL (including `?month=`).
- **Store the `ETag` exactly as received, quotes included, and echo it byte for byte** in `If-None-Match`. Do not parse, strip or re-quote it.
- **Take the ETag only from a `200` response** (a `304` repeats the one you already hold). Never store an ETag taken from an error response or from another URL, and drop the cached body and ETag together on a 401.

Exception: `GET /family/exam-lan/credentials` is `no-store` and carries no ETag (fresh nonces every call).

## Freshness

There is no family WebSocket. The app refreshes by calling the GET routes (with `If-None-Match`, so unchanged data costs a 304):

1. on app open and on resume from background;
2. on pull-to-refresh;
3. when a push notification arrives (Phase 2d; payload, dedupe by `notificationId` and token lifecycle in `docs/NOTIFICATIONS.md`).

## Rate limits

- Authenticated: **120 requests per minute per device**, counted across all family routes (reads and writes). Over the limit: `429 rate_limited`.
- Writes (`PUT /family/push-token`, `DELETE /family/push-token`, `PUT /family/notification-preferences`, `POST /family/notifications/seen`, `POST /family/consent`): additionally **30 per minute per device**. Over the limit: `429 rate_limited`.
- Failed token lookups: **30 per minute per IP**. Over the limit: `429 rate_limited` instead of `401`. Since a 401 is final (drop the key), a well-behaved app never hits this.
- The global per-IP limiter is skipped on family routes (many parents share one mobile-carrier address).
- `POST /family/redeem` has its own limit of 10 per minute per IP.
- Back off on 429 and retry after the window; do not drop the key.

## Months and `today`

- `?month=YYYY-MM` (on `/family/attendance` and `/family/homework`) means the calendar month in the **teacher's time zone** (`teacher.timezone`, default `Africa/Cairo`).
- Omitted: the tenant's current month at request time. The allowed range is `2020-01` to the tenant's current month plus 2; anything else is `400 validation_failed`.
- Responses that derive anything from the date return `today` (`YYYY-MM-DD`, tenant time zone). **The client never derives overdue, due dates or the current month from its own clock**; a device with a wrong clock or time zone then shows exactly what the teacher sees.
- Invoice `status` is already derived (`overdue` is computed server-side) and `payBy` (`dueOn` plus the grace days) is the last day before an invoice is overdue.
- No route takes a student or tenant id; the token decides. Any unknown query key is `400 validation_failed`.

## Enum values

Strings that are not teacher-provided text come from these closed sets (the client localizes them):

| Field | Values |
|---|---|
| `student.status` | `active`, `inactive`, `suspended` |
| `teacher.honorific` | `mister`, `ustaz`, `miss`, `ustaza` |
| `teacher.gender` | `male`, `female` |
| `teacher.links[].platform` | `website`, `youtube`, `facebook`, `tiktok`, `instagram`, `telegram`, `x`, `whatsapp` |
| `group.stage` | `primary`, `preparatory`, `secondary` |
| `group.gradeYear` | `1st_primary` ... `6th_primary`, `1st_preparatory` ... `3rd_preparatory`, `1st_secondary` ... `3rd_secondary` |
| `schedule[].day` | `saturday`, `sunday`, `monday`, `tuesday`, `wednesday`, `thursday`, `friday` |
| attendance `status` | `present`, `absent`, `late` |
| homework `status` | `done`, `not_done`, `late`, `not_submitted` |
| `subscription.state` | `overdue`, `due`, `paid`, `none` |
| invoice `status` | `pending`, `partial`, `paid`, `cancelled`, `overdue` |
| invoice `mode` | `monthly`, `per_session` |
| invoice `cancelReason` | `manual`, `holiday`, `no_sessions` |
| payment `kind` | `payment`, `credit_applied`, `refund` |
| payment `method` | `cash`, `instapay`, `wallet`, `other` |
| exam `status` | `graded`, `essay_pending`, `absent` |
| exam answer `kind` | `mcq`, `numeric`, `essay` |

Treat an unknown value as a forward-compatible addition: show it as plain text rather than crashing.

## Error codes

All errors use `{ "error": { "code": "...", "message": "..." } }`.

| Status | `code` | When |
|---|---|---|
| 401 | `unauthorized` | Any authentication failure (see above). Drop the key. |
| 403 | `forbidden_scope` | A student token on a parent-only route (`/family/money`, `/family/invite-link`, `POST /family/consent`). |
| 404 | `not_found` | Unknown exam id, or an id that belongs to someone else (byte-identical to a random uuid, a malformed id included). `POST /family/notifications/seen` with an `upTo` that is not one of this device's visible notifications (another student's, another tenant's, a parent-only one for a student token, or unknown). |
| 404 | `invalid_code` | `POST /family/redeem` (and the two `/public/family` routes) with a wrong, expired or malformed code. |
| 409 | `consent_changed` | `POST /family/consent` for a text that is not the one asked for now. Read it again with `GET /family/consent`. |
| 400 | `validation_failed` | Unknown query key, bad `month`, bad `limit` or `before` (on `/family/notifications`, a `before` that is not a visible notification id); on `POST /family/redeem`, a `deviceName` that is not a string of 1 to 100 characters after trimming; a write body with an unknown key or a bad value (`token` not a 1-4096 char string, `mutedKinds` with an unknown, duplicate or, for a student, unavailable kind, `upTo` not a uuid). |
| 429 | `rate_limited` | See "Rate limits". |

## Exams (Phase 2c)

Exam routes read through an injectable `FAMILY_EXAMS_SOURCE` (`src/family/exams.source.ts`), bound to Phase 2c's
adapter (`src/exams/family-exams.source.ts`) over `ExamFamilyReads`, the single visibility gate. What a family sees:

- Only the token's own student, and only results the teacher has released (`familyVisible`): status `submitted` or
  `timed_out`, no essay waiting for a grade (a result with essays appears only after the teacher approves it), the
  exam **finished** (never while it is a draft, ready, running or paused, so an early finisher's answers cannot reach
  classmates mid-exam), and total marks above 0. A blocked or in-progress result, an unfinished or deleted exam and
  another student's exam are simply absent (`404 not_found` on the detail route).
- A result can disappear again: a newer submission that needs approval, the teacher reopening the exam
  (`finished → running`), or the teacher deleting the exam.
- `score` is the student's effective score (score plus bonus, capped at `totalMarks`); `percent` is computed from it
  (a number with at most 2 decimals, for example `62.5`).
- `submittedAt` is when the student submitted, or for a paper exam (no online submission) when the result was
  released. It is never `null` for a returned exam today, and it is the list's sort key.
- `status` is one of `graded | essay_pending | absent`. The current source returns only `graded`; `essay_pending`
  (always with `score`, `totalMarks` and `percent` `null`) and `absent` are reserved: render them if they appear.
- Lists are newest first by `submittedAt` (then exam id); `before` is an exclusive cursor and must be a UTC ISO
  timestamp ending in `Z` (pass the last item's `submittedAt`); `limit` is 1 to 50 (default 20). **A page never ends
  inside a tie:** exams sharing the last item's `submittedAt` (to the millisecond, common when a teacher releases
  several results at once) are all returned on that page, so `items` may hold more than `limit` entries. Do not treat
  `items.length > limit` as an error, and stop paging when a page is empty or shorter than `limit`.
- No question text, options or answer keys are ever returned. `answers` is the paper the student had: every question
  of their own set in the order they saw it, `number` counting from 1, so "question 7" means the same thing to the
  parent, the student and the teacher. A question left blank is there with `answered: false` and no marks.
  `note` is what the teacher wrote about an essay. A paper whose mark was typed as one number has only the answers
  that were entered, which is usually none.
- `gradedPaperUrls` are signed GET URLs of the student's answer photos (in answer order), or `[]`. They are signed at
  the start of the current UTC hour and stay valid until 5 minutes after that hour ends, so the body (and its ETag) is
  identical for every request within the hour and a URL always works for at least 300 s after the response. Fetch
  them right away; on a `403` from storage, refetch the exam. A URL already handed out keeps working until it expires (up to 1 h + 300 s)
  even if the teacher hides the result in the meantime; the next response simply no longer contains it.

`trend` is the last 10 graded percents, oldest first (for a chart), each with the exam's title and `date` (its exam
date), so the chart can say which end is the newest.

## GET /family/me

Scope: both

Who the token belongs to; the cheapest authenticated call.

Nullable: none

Response (parent):

```json
{
  "scope": "parent",
  "student": {
    "id": "35fb7514-0876-43c2-b873-091ac91b1a3a",
    "name": "عمر أحمد"
  },
  "tenant": {
    "id": "01a23287-f791-712f-b980-36927507051a",
    "displayName": "أ/ أحمد بدوي"
  }
}
```

Response (student):

```json
{
  "scope": "student",
  "student": {
    "id": "35fb7514-0876-43c2-b873-091ac91b1a3a",
    "name": "Omar"
  },
  "tenant": {
    "id": "01a23287-f791-712f-b980-36927507051a",
    "displayName": "Mr Ahmed"
  }
}
```
## GET /family/teacher

Scope: both

Teacher branding, identical for both scopes. `slug`, `slogan`, `bio`, `contactPhone` are `null` when unset. `branding.logoUrl` is the absolute URL of the teacher's public logo (`<APP_WEB_URL>/api/public/t/<slug>/media/logo?v=<version>`; the `v` changes with the image, so the URL is safe to cache forever), or `null` when there is no logo or no slug. `branding.accentColor` is the `#RRGGBB` colour of the teacher's page accent (never `null`; `#C9A45C` champagne by default).

Nullable: `slug`, `slogan`, `bio`, `contactPhone`, `branding.logoUrl`

Response (parent):

```json
{
  "tenantId": "01a23287-f791-712f-b980-36927507051a",
  "slug": "mr-ahmed",
  "displayName": "Mr Ahmed",
  "honorific": "ustaz",
  "gender": "male",
  "subjects": [
    "math"
  ],
  "gradesTaught": [
    "1st_secondary"
  ],
  "slogan": "Learn with joy",
  "bio": "Ten years of teaching.",
  "contactPhone": "01012345678",
  "links": [
    {
      "platform": "whatsapp",
      "url": "https://wa.me/201012345678"
    }
  ],
  "branding": {
    "logoUrl": "https://mudarris.online/api/public/t/mr-ahmed/media/logo?v=3f2a9c0d1e4b5a67",
    "accentColor": "#1D6F78"
  },
  "timezone": "Africa/Cairo"
}
```
## GET /family/student

Scope: both

The student summary with the group and its schedule. `group` is `null` when the student has no live group; `privateSchedule` is an array for private-lesson students, otherwise `null`. `day` is `saturday` ... `friday`; `time` is 24h `HH:MM`; `location` may be absent. Phones, parent data, discounts and the card code are never returned.

Nullable: `joinDate`, `group`, `privateSchedule`

Response (parent):

```json
{
  "id": "35fb7514-0876-43c2-b873-091ac91b1a3a",
  "name": "Omar",
  "status": "active",
  "joinDate": "2025-01-01",
  "group": {
    "id": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
    "name": "Secondary 1 - Sat",
    "subject": "Math",
    "stage": "secondary",
    "gradeYear": "1st_secondary",
    "isOnline": false,
    "schedule": [
      {
        "day": "saturday",
        "time": "16:00",
        "durationMinutes": 90,
        "location": "<optional>"
      }
    ]
  },
  "privateSchedule": null
}
```
## GET /family/home

Scope: both

One call for the home screen. No query keys. `attendance` and `homework` cover the current month: counts plus the last 5 days (newest first, no notes). `latestExam` is `null` when there is none. Parent: `money.currentInvoice` is the current month's non-cancelled invoice or `null`, `lastPayment` is the latest counted event of kind `payment`: never a `refund` and never a `credit_applied`; `null` when there is none. Student: no `money` key; `subscription` instead.

`classChanges`: the classes of the group that are not held as `student.group.schedule` says, from today to 14 days ahead, by day. `plan` is `cancelled` (off), `moved` (held on `newDate` at `newTime` instead of `date`; both days may be the same) or `extra` (one more class, on `date` at `newTime`). `durationMinutes` is `null` when it is the usual one. `lastClass`: the newest class (two months back at most) with something written: what was taught, the homework.

Nullable: `teacher.slug`, `teacher.slogan`, `teacher.bio`, `teacher.contactPhone`, `teacher.branding.logoUrl`, `student.joinDate`, `student.group`, `student.privateSchedule`, `latestExam`, `latestExam.subject`, `latestExam.examDate`, `latestExam.score`, `latestExam.totalMarks`, `latestExam.percent`, `latestExam.submittedAt`, `classChanges[].newDate`, `classChanges[].newTime`, `classChanges[].durationMinutes`, `classChanges[].note`, `lastClass`, `lastClass.topic`, `lastClass.homework`, `money.currentInvoice`, `money.currentInvoice.sessionCount`, `money.currentInvoice.cancelReason`, `money.classesLeft`, `money.lastPayment`, `money.lastPayment.method`, `subscription.month` (null exactly when `subscription.state` is `none`)

Response (parent):

```json
{
  "today": "2026-12-10",
  "month": "2026-12",
  "teacher": {
    "tenantId": "01a23287-f791-712f-b980-36927507051a",
    "slug": "mr-ahmed",
    "displayName": "Mr Ahmed",
    "honorific": "ustaz",
    "gender": "male",
    "subjects": [
      "math"
    ],
    "gradesTaught": [
      "1st_secondary"
    ],
    "slogan": "Learn with joy",
    "bio": "Ten years of teaching.",
    "contactPhone": "01012345678",
    "links": [
      {
        "platform": "whatsapp",
        "url": "https://wa.me/201012345678"
      }
    ],
    "branding": {
      "logoUrl": "https://mudarris.online/api/public/t/mr-ahmed/media/logo?v=3f2a9c0d1e4b5a67",
      "accentColor": "#1D6F78"
    },
    "timezone": "Africa/Cairo"
  },
  "student": {
    "id": "35fb7514-0876-43c2-b873-091ac91b1a3a",
    "name": "Omar",
    "status": "active",
    "joinDate": "2025-01-01",
    "group": {
      "id": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
      "name": "Secondary 1 - Sat",
      "subject": "Math",
      "stage": "secondary",
      "gradeYear": "1st_secondary",
      "isOnline": false,
      "schedule": [
        {
          "day": "saturday",
          "time": "16:00",
          "durationMinutes": 90,
          "location": "<optional>"
        }
      ]
    },
    "privateSchedule": null
  },
  "attendance": {
    "counts": {
      "present": 1,
      "absent": 1,
      "late": 1
    },
    "lastDays": [
      {
        "date": "2026-12-04",
        "status": "late"
      }
    ]
  },
  "homework": {
    "counts": {
      "done": 1,
      "not_done": 1,
      "late": 1,
      "not_submitted": 1
    },
    "lastDays": [
      {
        "date": "2026-12-05",
        "status": "not_submitted"
      }
    ]
  },
  "latestExam": {
    "examId": "11111111-1111-4111-8111-111111111111",
    "title": "Algebra quiz",
    "subject": "math",
    "examDate": "2026-12-01",
    "status": "graded",
    "score": "17.00",
    "totalMarks": "20.00",
    "percent": 85,
    "submittedAt": "2026-12-01T10:30:00.000Z"
  },
  "classChanges": [
    {
      "date": "2026-12-12",
      "plan": "moved",
      "newDate": "2026-12-13",
      "newTime": "18:30",
      "durationMinutes": null,
      "note": "The hall is closed on Saturday"
    }
  ],
  "lastClass": {
    "date": "2026-12-05",
    "topic": "Quadratic equations",
    "homework": "Page 40, 1 to 10"
  },
  "scope": "parent",
  "money": {
    "currentInvoice": {
      "id": "6e04df33-74d0-5f53-8481-6eec8cbdfb48",
      "month": "2026-12",
      "status": "partial",
      "mode": "monthly",
      "sessionCount": null,
      "gross": "240.00",
      "discount": "0.00",
      "adjustmentsTotal": "60.00",
      "extras": [{ "title": "Chapter 1 booklet", "amount": "60.00" }],
      "net": "300.00",
      "paid": "150.00",
      "remaining": "150.00",
      "dueOn": "2026-12-31",
      "payBy": "2027-01-05",
      "cancelReason": null
    },
    "outstandingTotal": "150.00",
    "creditBalance": "0.00",
    "classesLeft": null,
    "lastPayment": {
      "id": "5dab9cda-6d8d-4da7-a348-1f3fe9fe9fe8",
      "kind": "payment",
      "month": "2026-12",
      "amount": "100.00",
      "method": "instapay",
      "paidOn": "2026-12-01"
    }
  }
}
```

Response (student):

```json
{
  "today": "2026-12-10",
  "month": "2026-12",
  "teacher": {
    "tenantId": "01a23287-f791-712f-b980-36927507051a",
    "slug": "mr-ahmed",
    "displayName": "Mr Ahmed",
    "honorific": "ustaz",
    "gender": "male",
    "subjects": [
      "math"
    ],
    "gradesTaught": [
      "1st_secondary"
    ],
    "slogan": "Learn with joy",
    "bio": "Ten years of teaching.",
    "contactPhone": "01012345678",
    "links": [
      {
        "platform": "whatsapp",
        "url": "https://wa.me/201012345678"
      }
    ],
    "branding": {
      "logoUrl": "https://mudarris.online/api/public/t/mr-ahmed/media/logo?v=3f2a9c0d1e4b5a67",
      "accentColor": "#1D6F78"
    },
    "timezone": "Africa/Cairo"
  },
  "student": {
    "id": "35fb7514-0876-43c2-b873-091ac91b1a3a",
    "name": "Omar",
    "status": "active",
    "joinDate": "2025-01-01",
    "group": {
      "id": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
      "name": "Secondary 1 - Sat",
      "subject": "Math",
      "stage": "secondary",
      "gradeYear": "1st_secondary",
      "isOnline": false,
      "schedule": [
        {
          "day": "saturday",
          "time": "16:00",
          "durationMinutes": 90,
          "location": "<optional>"
        }
      ]
    },
    "privateSchedule": null
  },
  "attendance": {
    "counts": {
      "present": 1,
      "absent": 1,
      "late": 1
    },
    "lastDays": [
      {
        "date": "2026-12-04",
        "status": "late"
      }
    ]
  },
  "homework": {
    "counts": {
      "done": 1,
      "not_done": 1,
      "late": 1,
      "not_submitted": 1
    },
    "lastDays": [
      {
        "date": "2026-12-05",
        "status": "not_submitted"
      }
    ]
  },
  "latestExam": {
    "examId": "11111111-1111-4111-8111-111111111111",
    "title": "Algebra quiz",
    "subject": "math",
    "examDate": "2026-12-01",
    "status": "graded",
    "score": "17.00",
    "totalMarks": "20.00",
    "percent": 85,
    "submittedAt": "2026-12-01T10:30:00.000Z"
  },
  "classChanges": [
    {
      "date": "2026-12-12",
      "plan": "moved",
      "newDate": "2026-12-13",
      "newTime": "18:30",
      "durationMinutes": null,
      "note": "The hall is closed on Saturday"
    }
  ],
  "lastClass": {
    "date": "2026-12-05",
    "topic": "Quadratic equations",
    "homework": "Page 40, 1 to 10"
  },
  "scope": "student",
  "subscription": {
    "state": "due",
    "month": "2026-12"
  }
}
```
## GET /family/attendance

Scope: both

Query: optional `month`. `days` is newest first; `status` is `present | absent | late`. `notes` is parent-only (absent in student scope) and may be `null`. `topic` and `homework` are what the teacher wrote about that class (what was taught, what is asked for the next one), so whoever was away reads what he missed; a moved class is under the day it was held.

Nullable: `days[].notes`, `days[].topic`, `days[].homework`

Response (parent):

```json
{
  "month": "2026-12",
  "today": "2026-12-10",
  "counts": {
    "present": 1,
    "absent": 1,
    "late": 1
  },
  "days": [
    {
      "date": "2026-12-04",
      "groupId": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
      "status": "late",
      "notes": "Good work",
      "topic": "Quadratic equations",
      "homework": "Page 40, 1 to 10"
    }
  ]
}
```

Response (student):

```json
{
  "month": "2026-12",
  "today": "2026-12-10",
  "counts": {
    "present": 1,
    "absent": 1,
    "late": 1
  },
  "days": [
    {
      "date": "2026-12-04",
      "groupId": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
      "status": "late",
      "topic": "Quadratic equations",
      "homework": "Page 40, 1 to 10"
    }
  ]
}
```
## GET /family/homework

Scope: both

Query: optional `month`. `status` is `not_submitted | done | not_done | late`. `notes` is parent-only (absent in student scope) and may be `null`. `days[].homework` is the homework the mark is about, in the teacher's words: what the class before that day asked for. `due` is what is asked for the next class: the newest homework of the student's group, from the last 14 days, that nobody has marked yet; `null` without one, and on any month but the current.

Nullable: `days[].notes`, `days[].homework`, `due`

Response (parent):

```json
{
  "month": "2026-12",
  "today": "2026-12-10",
  "counts": {
    "done": 1,
    "not_done": 1,
    "late": 1,
    "not_submitted": 1
  },
  "due": {
    "date": "2026-12-05",
    "homework": "Page 40, 1 to 10"
  },
  "days": [
    {
      "date": "2026-12-04",
      "groupId": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
      "status": "late",
      "notes": "Good work",
      "homework": "Page 33"
    }
  ]
}
```

Response (student):

```json
{
  "month": "2026-12",
  "today": "2026-12-10",
  "counts": {
    "done": 1,
    "not_done": 1,
    "late": 1,
    "not_submitted": 1
  },
  "due": {
    "date": "2026-12-05",
    "homework": "Page 40, 1 to 10"
  },
  "days": [
    {
      "date": "2026-12-04",
      "groupId": "09ac477e-da9a-4cc7-8013-cca6ddce4bd4",
      "status": "late",
      "homework": "Page 33"
    }
  ]
}
```
## GET /family/classes

Scope: both

Query: optional `month`. What the teacher wrote about the classes of the student's group, newest first, only the days with something to say: `topic` (what was taught), `homework` (in words), and `change` when the class is not held as the timetable says (see `classChanges` of the home). A class moved into the month from another one is listed under its old day. No group, no days. The same for both scopes.

Nullable: `days[].topic`, `days[].homework`, `days[].change`, `days[].change.newDate`, `days[].change.newTime`, `days[].change.durationMinutes`, `days[].change.note`

Response (parent):

```json
{
  "month": "2026-12",
  "today": "2026-12-10",
  "days": [
    {
      "date": "2026-12-12",
      "topic": null,
      "homework": null,
      "change": {
        "date": "2026-12-12",
        "plan": "moved",
        "newDate": "2026-12-13",
        "newTime": "18:30",
        "durationMinutes": null,
        "note": "The hall is closed on Saturday"
      }
    }
  ]
}
```
## GET /family/money

Scope: parent

Student scope: `403 forbidden_scope`. All amounts are decimal strings. Rules:

- `invoices`: every month, newest first. `status` is `pending | partial | paid | cancelled | overdue` (overdue derived at tenant `today`). `mode` is `monthly | per_session` (`sessionCount` is set for per-session). `paid` is capped at the amount due (a cancelled invoice has `remaining` and `paid` of `0.00`); any overpayment shows up as `creditBalance`, so a parent never sees "paid 320 of 250". `cancelReason` is `manual | holiday | no_sessions | null`.
- `invoices[].extras`: what the teacher added to the month under a name (a booklet, a book), oldest first, `[]` without any. Their sum is inside `adjustmentsTotal`; what is left of `adjustmentsTotal` is a plain correction, whose reason is never sent.
- `payments`: newest first, only what currently counts: payments and applied credit (`credit_applied`) plus refunds. Voided and reopened payments are hidden; a restored payment appears once, with the original's method and date. `kind` is `payment | credit_applied | refund`; `month` is `null` for refunds; `method` is `cash | instapay | wallet | other`, `null` for credit and refunds. `paidOn` is the tenant-local date.
- `outstandingTotal`: sum of `remaining` over overdue, pending and partial invoices up to the current month. `creditBalance` may be negative and is shown as is; the server spends it on the next month by itself (`credit_applied`).
- `classesLeft`: how many more classes the credit covers, for a student who pays by the class (`0` when none); `null` for everybody else.
- `payTo`: where the teacher takes transfers, `null` when he named nothing. `wallet` is an Egyptian mobile (Vodafone Cash and the like); `instapay` is an address (`ahmed@instapay`), an Egyptian mobile or a link (`https://ipn.eg/...`). Either may be `null`. No payment goes through us: the parent transfers, and the teacher records it.

Nullable: `classesLeft`, `payTo`, `payTo.wallet`, `payTo.instapay`, `invoices[].sessionCount`, `invoices[].cancelReason`, `payments[].month`, `payments[].method`

Response (parent):

```json
{
  "today": "2026-12-10",
  "creditBalance": "0.00",
  "classesLeft": null,
  "outstandingTotal": "150.00",
  "payTo": {
    "wallet": "01012345678",
    "instapay": "ahmed@instapay"
  },
  "invoices": [
    {
      "id": "6e04df33-74d0-5f53-8481-6eec8cbdfb48",
      "month": "2026-12",
      "status": "partial",
      "mode": "monthly",
      "sessionCount": null,
      "gross": "240.00",
      "discount": "0.00",
      "adjustmentsTotal": "60.00",
      "extras": [{ "title": "Chapter 1 booklet", "amount": "60.00" }],
      "net": "300.00",
      "paid": "150.00",
      "remaining": "150.00",
      "dueOn": "2026-12-31",
      "payBy": "2027-01-05",
      "cancelReason": null
    }
  ],
  "payments": [
    {
      "id": "0193f6b2-7c1e-7a44-9d0a-5b1f0c3f2e11",
      "kind": "credit_applied",
      "month": "2026-12",
      "amount": "50.00",
      "method": null,
      "paidOn": "2026-12-01"
    },
    {
      "id": "5dab9cda-6d8d-4da7-a348-1f3fe9fe9fe8",
      "kind": "payment",
      "month": "2026-12",
      "amount": "100.00",
      "method": "instapay",
      "paidOn": "2026-12-01"
    },
    {
      "id": "da1de5b0-eefc-4192-bc9f-8280ce45a3c7",
      "kind": "refund",
      "month": null,
      "amount": "20.00",
      "method": null,
      "paidOn": "2026-12-01"
    }
  ]
}
```
## GET /family/exams

Scope: both

Query: optional `limit` (1 to 50, default 20) and `before` (UTC `Z` ISO cursor, see "Exams"). Only released results (see "Exams").

Nullable: `items[].subject`, `items[].examDate`, `items[].score`, `items[].totalMarks`, `items[].percent`, `items[].submittedAt`, `trend[].date`

Response (parent):

```json
{
  "items": [
    {
      "examId": "11111111-1111-4111-8111-111111111111",
      "title": "Algebra quiz",
      "subject": "math",
      "examDate": "2026-12-01",
      "status": "graded",
      "score": "17.00",
      "totalMarks": "20.00",
      "percent": 85,
      "submittedAt": "2026-12-01T10:30:00.000Z"
    }
  ],
  "trend": [
    {
      "examId": "11111111-1111-4111-8111-111111111111",
      "title": "Algebra quiz",
      "date": "2026-12-01",
      "percent": 85
    }
  ]
}
```
## GET /family/exams/:examId

Scope: both

`examId` must be a uuid; anything else, or an exam that is not this student's or not released (see "Exams"), is `404 not_found`. No query keys. `answers[].number` is the question's number on the student's own paper; `kind` is `mcq | numeric | essay`; `answered` is `false` for a question left blank; `correct` is `true` only at full marks and `null` for an essay not graded yet; `marks` is what the answer earned and `maxMarks` what the question is worth; `note` is the teacher's word about an essay. `gradedPaperUrls`: see "Exams".

Nullable: `subject`, `examDate`, `score`, `totalMarks`, `percent`, `submittedAt`, `answers[].correct`, `answers[].marks`, `answers[].maxMarks`, `answers[].note`

Response (parent):

```json
{
  "examId": "11111111-1111-4111-8111-111111111111",
  "title": "Algebra quiz",
  "subject": "math",
  "examDate": "2026-12-01",
  "status": "graded",
  "score": "17.00",
  "totalMarks": "20.00",
  "percent": 85,
  "submittedAt": "2026-12-01T10:30:00.000Z",
  "answers": [
    {
      "questionId": "22222222-2222-4222-8222-222222222222",
      "number": 1,
      "kind": "mcq",
      "answered": true,
      "correct": true,
      "marks": "2.00",
      "maxMarks": "2.00",
      "note": null
    }
  ],
  "gradedPaperUrls": []
}
```
## GET /family/invite-link

Scope: parent

Student scope: `403 forbidden_scope`. «ادعُ مدرس تاني»: the ready-to-share text and the join link that carry this
teacher's public family invite code (`fam_` plus 6 characters). The payload holds no student, device, access-code or
name data, so it is safe to hand to the system share sheet as is. `404 not_found` when the teacher has no invite
link. No query keys. The link is stable for the teacher, so the usual ETag caching applies.

Nullable: none

Response (parent):

```json
{
  "text": "جرّب تطبيق مدرِس — ولي الأمر بيتابع كل مدرسي ابنه في تطبيق واحد: https://mudarris.online/join?ref=fam_8KQ3ZX",
  "url": "https://mudarris.online/join?ref=fam_8KQ3ZX"
}
```
## POST /family/redeem

Scope: both

The only public family route (no `Authorization` header; 10 per minute per IP, 200 on success). Body: `{ "code": "<access code>", "deviceName": "<optional, 1-100 chars>" }`. The code is case- and punctuation-tolerant. A wrong code is always `404 invalid_code`. The `deviceToken` is returned **once**; store it securely. The response also carries what `GET /family/me` returns. `deviceName` (optional, a label for the teacher's device list) must be a string of 1 to 100 characters after trimming; an empty, blank, over-long or non-string value is `400 validation_failed`.

Nullable: none

Response (parent):

```json
{
  "scope": "parent",
  "student": {
    "id": "35fb7514-0876-43c2-b873-091ac91b1a3a",
    "name": "Omar"
  },
  "tenant": {
    "id": "01a23287-f791-712f-b980-36927507051a",
    "displayName": "Mr Ahmed"
  },
  "deviceToken": "<43-char base64url token>"
}
```
## GET /family/consent

Scope: both

The guardian's consent to the student's data being kept. `consent` is `null` while the platform asks nobody (the switch in
the admin panel), and always for a student token: then show nothing. Otherwise `text` is what the guardian reads
(paragraphs separated by newlines) and `status` is `none`, `given` or `withdrawn`; `none` also when the consent was to a text
that no longer counts. `source` is `registration`, `link`, `family_app` or `paper`. Ask while `status` is not `given`; the
app stays usable without an answer. No query keys.

Nullable: `consent`, `consent.at`, `consent.source`, `consent.guardianName`

Response (parent):

```json
{
  "consent": {
    "version": 1,
    "text": "بصفتي ولي أمر الطالب، أوافق على ...",
    "status": "none",
    "at": null,
    "source": null,
    "guardianName": null
  }
}
```

Response (student):

```json
{ "consent": null }
```
## POST /family/consent

Scope: parent

Student scope: `403 forbidden_scope`. Body: `{ "version": 1, "guardianName": "<2-80 chars>" }`: the guardian says yes to the
text he read. `version` is the one from `GET /family/consent`; when another text took its place meanwhile (or nobody is asked
any more) the answer is `409 consent_changed` and he reads the new one first. A second yes changes nothing and answers the
first. There is no way to withdraw here: the guardian tells the teacher, who records it. Write limit: 30 per minute per device.

Nullable: `at`, `source`, `guardianName`

Response (parent):

```json
{
  "status": "given",
  "at": "2026-12-24T05:00:00.000Z",
  "source": "family_app",
  "guardianName": "Tarek Hassan"
}
```

**Before the app.** The link a teacher sends a parent is `https://mudarris.online/parent#<access code>`. That page reads two
public routes, with the code in the body and the same 10 per minute per IP as `POST /family/redeem`: `POST
/public/family/welcome` `{code}` answers `{scope, student: {name}, teacher: {displayName, honorific, gender, branding},
consent}` and `POST /public/family/consent` `{code, version, guardianName}` answers like `POST /family/consent`. Neither
opens a device.
## GET /family/notifications

Scope: both

The device's in-app notifications (Phase 2d), newest first (`createdAt`, then `id`). Only this student's, and only
those for the token's scope: a parent sees parent and shared notifications, a student sees student and shared ones.
**Money notifications (`payment_recorded`, `invoice_extra`, `fees_due`) are parent-only and
never appear for a student token.** Muted kinds are still listed (muting only stops the push).

Query: optional `limit` (1 to 50, default 30) and `before` (a notification `id` from this list: pass the previous
page's `next`). A `before` that is not one of this device's visible notifications is `400 validation_failed`.
`next` is the id to pass as `before` for the following page, or `null` on the last page.

- `kind` is one of `attendance_present | attendance_absent | homework | homework_set | class_change | payment_recorded |
  invoice_extra | fees_due | exam_result | daily_summary`; treat an unknown one as a plain message.
- `title` and `body` are ready-to-show Arabic text (amounts appear only in a parent's `body`).
- `data` holds ids for deep links; its keys depend on the kind and are all optional: `studentId`, `groupId`, `date`,
  `month`, `invoiceId`, `examId`, `resultId`, `score`, `total` (`score`/`total` are exam marks, never money). There
  is never an amount in `data`.
- `seen` is per device: `true` once `POST /family/notifications/seen` covered it. `unseen` counts this device's
  visible notifications not yet seen (for a badge).

Nullable: `next`

Response (parent):

```json
{
  "items": [
    {
      "id": "0193a7c2-5b1e-7c3a-9d2f-5e8f1a2b3c4d",
      "kind": "payment_recorded",
      "title": "تم تسجيل دفعة",
      "body": "تم تسجيل دفعة 250.00 ج.م لعمر عن شهر ديسمبر. تم السداد بالكامل.",
      "data": {
        "studentId": "<optional>",
        "groupId": "<optional>",
        "date": "<optional>",
        "month": "<optional>",
        "invoiceId": "<optional>",
        "examId": "<optional>",
        "resultId": "<optional>",
        "score": "<optional>",
        "total": "<optional>"
      },
      "createdAt": "2026-12-10T10:00:00.000Z",
      "seen": false
    }
  ],
  "unseen": 1,
  "next": null
}
```

Response (student):

```json
{
  "items": [
    {
      "id": "0193a7c2-6c2f-7d4b-8e3a-6f9a2b3c4d5e",
      "kind": "attendance_present",
      "title": "تسجيل حضور",
      "body": "تم تسجيل حضور عمر يوم الخميس 10 ديسمبر.",
      "data": {
        "studentId": "<optional>",
        "groupId": "<optional>",
        "date": "<optional>",
        "month": "<optional>",
        "invoiceId": "<optional>",
        "examId": "<optional>",
        "resultId": "<optional>",
        "score": "<optional>",
        "total": "<optional>"
      },
      "createdAt": "2026-12-10T10:00:00.000Z",
      "seen": true
    }
  ],
  "unseen": 0,
  "next": null
}
```
## POST /family/notifications/seen

Scope: both

Body: `{ "upTo": "<notification id>" }`. Marks every notification of this device up to and including `upTo` (by
`createdAt`) as seen; `204` with no body. Monotonic: an older `upTo` never marks anything unseen again. `upTo` must be
one of this device's visible notifications (see `GET /family/notifications`), else `404 not_found` (byte-identical
for another student's, another tenant's, a parent-only id on a student token, or an unknown id). Write limit: 30 per
minute per device.

Nullable: none
## GET /family/notification-preferences

Scope: both

The device's mute list. `available` is every kind this scope can receive (a student's list never contains
`payment_recorded`, `invoice_extra` or `fees_due`); `mutedKinds` is the subset muted on this device (in `available` order). Preferences are per
device. No query keys.

Nullable: none

Response (parent):

```json
{
  "mutedKinds": ["homework"],
  "available": ["attendance_present", "attendance_absent", "homework", "homework_set", "class_change", "payment_recorded", "invoice_extra", "fees_due", "exam_result", "daily_summary"]
}
```

Response (student):

```json
{
  "mutedKinds": [],
  "available": ["attendance_present", "attendance_absent", "homework", "homework_set", "class_change", "exam_result", "daily_summary"]
}
```
## PUT /family/notification-preferences

Scope: both

Body: `{ "mutedKinds": ["homework"] }`: the whole mute list (replaces it), unique kinds from `available`, at most 10;
`[]` unmutes everything. A muted kind gets no push on this device but is still listed in `GET /family/notifications`.
An unknown or duplicate kind, or (for a student token) a money kind, is `400 validation_failed`. `200` with the
same shape as `GET /family/notification-preferences`. Write limit: 30 per minute per device.

Nullable: none

Response (parent):

```json
{
  "mutedKinds": ["homework"],
  "available": ["attendance_present", "attendance_absent", "homework", "homework_set", "class_change", "payment_recorded", "invoice_extra", "fees_due", "exam_result", "daily_summary"]
}
```
## PUT /family/push-token

Scope: both

Body: `{ "token": "<FCM registration token, 1-4096 chars>" }`. Registers (or replaces) this device's push token; `204`
with no body. Call it after redeeming and whenever FCM rotates the token. Several codes redeemed on one phone may share
one token: registering it on one device never clears it from another. A token that FCM reports as no longer valid is
cleared by the server; the device then stays signed in with in-app notifications only, until it registers a new token.
Write limit: 30 per minute per device.

Nullable: none
## DELETE /family/push-token

Scope: both

Removes this device's push token (no body); `204`. The device keeps its in-app notifications. Call it when the user
turns notifications off for this code, before dropping a key. Write limit: 30 per minute per device.

Nullable: none

## GET /family/exam-lan/credentials

Scope: both

Credentials for the kiosk LAN exam login, for this device's own student only. No query keys (any key is
`400 validation_failed`). Sent with `Cache-Control: no-store` and **no `ETag`**: the nonces are fresh on every call, so
never cache or revalidate it. Limit: 10 per minute per device, on top of the shared 120/min read budget (`429 rate_limited`). Call it over HTTPS while online, before the exam, and store the result in the app's
encrypted database. Nothing here is stored server-side except the tenant's LAN secret, which is never returned.

- `tickets`: one per live secret version, newest first (the current version, plus the previous one for 24 h after a
  rotation). `ticket` is 64 lowercase hex characters: `hex(HMAC-SHA256(secret_v, "mudarris-exam-login|v<version>|<studentId lowercase>"))`
  keyed with the 32 bytes the base64url tenant secret decodes to. **A ticket is a per-student derived key, not a bearer
  token. It travels only on this HTTPS response and must never be sent to the LAN server, which is plain HTTP on a hotspot.**
- LAN login is challenge-response: the phone answers the LAN server's nonce with
  `HMAC-SHA256(hex-decode(ticket), "mudarris-exam-auth|<examId>|<serverNonce>|<deviceId>")` (see `docs/LAN_EXAM_PROTOCOL.md`, created by Phase 3 Task 29).
- `challenges`: 10 per live version, each `nonce` 16 random bytes as base64url (22 chars) and
  `proof = hex(HMAC-SHA256(secret_v, "mudarris-exam|v<version>|<nonce>"))`. The phone uses one to check that the LAN
  server really belongs to this teacher (the server must reproduce the proof for a nonce it is shown); use each once.
- The raw tenant secret is never returned, and there are no money fields. A revoked device or rotated code gets `401`.
- A tenant with no LAN secret yet gets version 1 created by this call.

Nullable: none

Response (parent):

```json
{
  "tenantId": "<uuid>",
  "studentId": "<uuid>",
  "tickets": [
    { "version": 2, "ticket": "<64 hex chars>" },
    { "version": 1, "ticket": "<64 hex chars>" }
  ],
  "challenges": [
    {
      "version": 2,
      "nonce": "<22 base64url chars>",
      "proof": "<64 hex chars>"
    }
  ]
}
```
