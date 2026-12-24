# Mudarris sync protocol (Phases 2a, 2b and 2c)

Contract for the Flutter teacher app (Phase 3) and family app (Phase 4) implementers. It describes what the
server does today, derived from `apps/api/src/sync/**` and the feature `*.commands.ts` files. A drift test
(`apps/api/test/sync/protocol-doc.e2e-spec.ts`) fails CI if a registered command or feed entity is missing here,
or if this file names one that is not registered. When you add a command: add its `### \`type\`` section
(with a `Permission:` line) here in the same change.

Model: devices write by sending **commands** (`POST /sync/commands`) and read by pulling a per-tenant ordered
**change feed** (`GET /sync/changes`). A WebSocket (`/sync/ws`) only nudges "pull now"; data never travels over it.
All endpoints are authenticated with a staff access token (`Authorization: Bearer <accessToken>`) unless stated.
Errors outside per-command results use `{ "error": { "code": "...", "message": "..." } }`.

Family app reads are not part of this protocol; see `docs/FAMILY_API.md`.

## Conventions

| Thing | Rule |
|---|---|
| Ids | uuid. Client-generated ids are sent as uuid (any case accepted; the server lowercases them). Always compare and store ids lowercase. |
| Money | JSON decimal **strings** matching `^\d{1,10}(\.\d{1,2})?$` (e.g. `"250.00"`); signed values (deltas, credit balance) match `^-?\d{1,10}(\.\d{1,2})?$`. Never floats. |
| Marks | Exam marks are JSON decimal **strings** matching `^\d{1,4}(\.\d{1,2})?$` (at most `9999.99`); the server always sends 2 decimals. Percentages are strings `0.00`..`100.00`, rounded half-up at 0.01 on hundredths: `pct = (eff * 10000 * 2 + total) / (2 * total)` in integer hundredths (`total = 0` → `0.00`). Never floats. |
| Dates | `YYYY-MM-DD`, must be a real calendar date with a year from 1900 to 2999. Session dates mean the calendar day in the tenant time zone (default `Africa/Cairo`). |
| Timestamps | ISO-8601 with seconds and a `Z` or numeric offset, year 1900 to 2999 (the server sends UTC). |
| Phones | Stored canonical `^01[0125][0-9]{8}$`. Input accepts spaces, dashes, dots, parentheses, Arabic-Indic and Persian digits, and `+20` / `0020` / `20` prefixes. Anything else is `validation_failed`. Feed data always carries the canonical form. In commands, "no phone" is `null` (or omitting the key): an empty string `""` is **not** a phone and is `validation_failed` (the public registration form is the one exception, where `""` means none). |
| Currency | `EGP` only. |
| Stages | `primary`, `preparatory`, `secondary`. |
| Grades | `1st_primary` … `6th_primary`, `1st_preparatory` … `3rd_preparatory`, `1st_secondary` … `3rd_secondary` (12 keys). A grade key must end in `_<stage>`. |
| Terms | `term1`, `term2`. |
| Attendance status | `present`, `absent`, `late`. |
| Homework status | `not_submitted`, `done`, `not_done`, `late`. |
| Group status | `active`, `archived`, `deleted`. |
| Student status | `active`, `inactive`, `suspended`. |
| Discount type | `none`, `sibling`, `free`, `custom`. |
| Honorific | `mister`, `ustaz`, `miss`, `ustaza` (with `gender` `male` / `female`; `mister`/`ustaz` imply male, `miss`/`ustaza` female). |
| Time zone | Any IANA name known to the server (`Intl.supportedValuesOf('timeZone')`). |

Object payloads are **strict**: an unknown key is `validation_failed`. Strings are trimmed before length checks.
"Optional" means the key may be omitted (the server default applies); "nullable" means `null` is allowed.

## Command envelope

`POST /sync/commands` (HTTP 200, body limit 512 KB, 1 to 100 commands, processed strictly in array order):

```json
{ "commands": [
  { "commandId": "<uuid>", "type": "student.patch", "payload": { }, "clientTs": "2026-12-01T09:30:00+02:00" }
] }
```

- `commandId`: client-generated uuid, unique per logical command. `clientTs`: device clock, ISO-8601 with seconds
  and offset, year 1900 to 2999; stored for audit, and used for ordering **only** by the money commands (`payment.record`, `payment.reopen`; see "Money"), clamped to the server's `now + 5 minutes`. Every other command ignores it for ordering (arrival order decides).
- `type`: 1 to 100 chars. `payload`: any JSON value (must be present; each type then validates it).
- A malformed **envelope** is a whole-request `400 validation_failed` and nothing is applied: body not an object,
  `commands` not an array, empty or more than 100 commands, an entry that is not an object, or an entry whose
  `commandId` is missing or not a uuid. More than 512 KB is `413`.
- A malformed **command** inside a well-formed envelope (bad or missing `type`, missing `payload`, bad `clientTs`)
  is **not** a whole-batch error: that command alone gets `rejected` `validation_failed` (stored under its
  `commandId`, so a resend replays it) and the rest of the batch is processed normally.

Response (HTTP 200):

```json
{ "results": [ { "commandId": "...", "status": "applied", "entityId": "...", "data": { }, "replayed": true } ],
  "seq": 1234 }
```

`results` has one entry per command, same order. `seq` is the tenant head after the batch.

| `status` | Meaning | Extra fields |
|---|---|---|
| `applied` | Done. | `entityId` (id of the affected entity, when the command has one; may differ from the one you sent, see `lesson.create`), `data` (only where a command documents it), `replayed: true` if this is a stored result. |
| `rejected` | Permanently invalid. Retrying the same command can never succeed. | `code`, `message`, `replayed: true` on replay. |
| `retry` | Transient server failure (including a server-side timeout or rate limit). Nothing was stored for this command or any later command in the batch. | none |

Semantics:

- The whole batch is one transaction with a savepoint per command. A rejection rolls back only that command.
  An unexpected error stops the batch: the failing command **and every later command** come back `retry`
  (earlier ones in the batch stay applied).
- **Idempotency.** The server stores every `applied` and `rejected` result by `commandId`. Re-sending a stored
  `commandId` with the same `{type, payload}` returns the stored result with `replayed: true` and writes nothing
  (no rows, no feed entries, no seq). Re-sending the same `commandId` with a different `{type, payload}` is
  `rejected` `command_id_reused` (payload equality ignores key order). `retry` is never stored.
- Batches of one tenant run one at a time; two identical batches sent concurrently apply once, the second replays.
- Rejection codes a command can produce today: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`,
  `already_exists`, `unknown_command`, `command_id_reused`. **This is an open set**: later phases add codes. A
  client must treat any `rejected` result as permanent whatever its `code`, and show a generic message for a code
  it does not know (never retry it, never crash on it).
  - `validation_failed`: payload failed its schema, or a cross-field rule (message says which field).
    A database CHECK or NOT NULL violation, or any Postgres data exception (out-of-range date, bad format,
    numeric overflow), also maps here.
  - `forbidden`: the actor is not the owner and lacks the command's permission.
  - `not_found`: the entity does not exist **in this tenant**. Another tenant's id is indistinguishable from a
    random uuid. A database foreign-key violation also maps here.
  - `entity_deleted`: the target is soft-deleted and cannot be patched.
  - `already_exists`: create with an id that exists, or a uniqueness conflict.
  - `unknown_command`: `type` is not registered.
- Permission check order: unknown type, then payload validation, then permission, then the handler. The owner role
  passes every permission check.
- The server has no plan limits or suspended-tenant gating yet (Phase 6); all commands are accepted.

### Client outbox rules

1. Persist every command (with its `commandId` and original payload) in a local outbox **before** sending.
2. Send in outbox order. Dependent commands (create then patch) must be in the same or a later batch than their
   dependency, never earlier.
3. Process results in order. `applied` and `rejected` remove the command from the outbox (a rejection is a
   permanent answer: surface it to the user, do not resend). **Treat `replayed: true` exactly like the original
   result: success stays success, rejection stays rejection.**
4. At the first `retry`, stop. That command and all later ones in the batch were not applied; keep them, in order,
   and re-send after a backoff.
5. **Never regenerate a `commandId`**, and never edit the payload of an already-sent command. After a timeout or
   network error the batch may or may not have been applied: send the identical batch again; the server
   replays whatever it already applied.
6. If a rejected command was a dependency of later outbox commands, those will be rejected too (`not_found`);
   handle that in UI.
7. After a batch, pull the feed (the returned `seq` tells you the head). The feed is how the device learns the
   authoritative row, including server-assigned values.

### Transport-level handling

What to do when `POST /sync/commands` does not return HTTP 200 with `results`:

| Response | Meaning | Client action |
|---|---|---|
| `401` | Access token expired or revoked. | Refresh the token, then resend the **identical** batch (same `commandId`s, same payloads). If the refresh also fails, sign the user in again; keep the outbox. |
| `5xx`, timeout, connection reset | The batch may or may not have been applied. | Back off and resend the **identical** batch; already-applied commands come back `replayed: true`. |
| `413` | Body over 512 KB. | Split the batch into smaller batches, keeping each command's `commandId` and payload and the outbox order. |
| `400` (whole batch) | Malformed envelope: a client bug. | Do not resend as is. Quarantine the batch (keep it for diagnostics/support), alert, and continue with the rest of the outbox only if the bug is understood. |
| `429` | Rate limited. | Back off, then resend the identical batch. |

### Last-arrival-wins per field

There are no versions or vector clocks. Patch commands are per-column updates applied in the order the **server
receives** them. Two devices patching different fields both survive (device A `phone`, device B stale
`discountType`: both land). Two devices patching the same field: the later arrival wins, regardless of
`clientTs`. A patch that changes nothing creates no feed entry and no seq bump, so replays and repeated patches
are invisible to other devices.

## Command result retention

Stored command results are kept **90 days** (a retention job prunes them). Consequences for clients:

- **Drop an outbox entry as soon as you hold a stored result for it** (`applied` or `rejected`). Do not keep commands
  around "just in case".
- A resend after 90 days finds no stored result. **Money commands stay idempotent**: the event id is the command id,
  so a replay cannot add a second event (it is refused as `already_exists`). **Natural-key commands converge** on the
  same row. But a resend of an old `*.patch`, `invoice.cancel` or `invoice.uncancel` command (more than 90 days old)
  **can be re-applied** and may overwrite or reverse a newer edit. Never resend one.
- **Clients must not hold unsent commands longer than 90 days.** Drop or re-create them instead of sending them late.
- There is no cut-off on `clientTs`: an offline device's old payment is never refused for being old.

## Notifications are not feed entities

In-app notifications and staff alerts are read over REST (`docs/NOTIFICATIONS.md`, `docs/FAMILY_API.md`), never through
the change feed or the WebSocket. Some commands write a notification in their own transaction (see their `Side effect:`
lines and `exam.set_status`); it never changes a command's result, and a replayed command never notifies again.

## Natural-key ids

Some entities converge across offline devices through a key instead of a server-assigned id.

- **Attendance and homework rows** are keyed by `(studentId, groupId, date)`. Their `id` is a deterministic
  uuid v5, so a device knows the id offline:

  ```
  id = uuidV5( name = "<kind>|<studentId lowercase>|<groupId lowercase>|<YYYY-MM-DD>",
               namespace = 6f1d7c1e-2a9b-4c55-9a51-3f0d6f2b8e10 )
  ```

  `kind` is the literal `attendance` or `homework`. Reference implementation: `sessionRowId` in
  `apps/api/src/sessions/session-ids.ts` (unit tested). Use this namespace constant verbatim in Dart.
  The mark/clear result `entityId` is this id, and it is the id in the feed.
- **Class rows** (`class_days`) are keyed by `(groupId, date)`: uuid v5 of `class|<groupId lowercase>|<YYYY-MM-DD>` in the same
  namespace (`classDayId` in the same file).
- **Invoices** are keyed by `(studentId, month)`; **billing calendar rows** by `month`. See "Money" for the ids and
  the namespace.
- **Lessons** converge on `(subject, stage, gradeYear, term, name)` compared case-insensitively on subject and
  name, with null `gradeYear`/`term` equal to each other. Creating a duplicate returns `applied` with the
  **existing** lesson's id as `entityId` and `data.canonicalId`; the client re-keys its local row to that id. The
  server remembers the sent id as an alias, so already-queued commands naming it still apply (see `lesson.create`).
- **Teacher links** are keyed by `platform` (one per platform). The id is server-generated.
- **Student card codes** are generated by the client in `student.create` (8 chars, Crockford base32 uppercase
  `[0-9A-HJKMNP-TV-Z]`) so a card works offline immediately. On collision the server assigns a fresh code and
  returns it as `data.cardCode`; the feed row carries the final value.
- **Exam questions** are keyed by `(examId, bankQuestionId)`:
  `id = uuidV5("exam_question|<examId lowercase>|<bankQuestionId lowercase>", namespace = a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54)`.
  Reference implementation: `examQuestionId` in `apps/api/src/exams/exam-ids.ts`.
- **Exam results** are keyed by `(examId, studentId)`:
  `id = uuidV5("exam_result|<examId lowercase>|<studentId lowercase>", namespace = a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54)`.
  Reference implementation: `examResultId` in `apps/api/src/exams/exam-ids.ts`. It is the `exam_result.submit`
  `entityId` and the `exam_results` feed id.

## Commands

Unless noted: `id` fields are client-generated uuids; `fields` objects accept any non-empty subset of the listed
keys (empty or all-undefined `fields` is `validation_failed`).

### `student.create`

Permission: `edit_students`

Payload (strict):

| Field | Type | Required | Notes |
|---|---|---|---|
| `id` | uuid | yes | |
| `cardCode` | string | yes | `^[0-9A-HJKMNP-TV-Z]{8}$` |
| `name` | string | yes | 1 to 200 |
| `phone`, `parentPhone` | string or null | no | canonical Egyptian mobile after normalisation; `""` is `validation_failed` (send `null` for none) |
| `parentName` | string or null | no | max 200 |
| `groupId` | uuid or null | no | must be a live (not deleted) group, else `not_found` |
| `discountType` | enum | no | default `none` |
| `discountValue` | money string | no | default `"0"` |
| `discountIsPercent` | boolean | no | default `true`; when true `discountValue` must be at most 100 |
| `exemptionReason` | string or null | no | max 100; a key from the teacher's `exemptionReasons` |
| `familyId` | uuid or null | no | free grouping key chosen by the client (siblings share it); **no foreign key**: any uuid is accepted |
| `isPrivate` | boolean | no | |
| `customMonthlyFee` | money string or null | no | |
| `privateSchedule` | array (max 14) of schedule items or null | no | schedule item below |
| `notes` | string or null | no | max 2000 |
| `joinDate` | date | no | default today in the tenant time zone. Billing starts with its month: a student who was here before the app joins on the 1st of the first month to bill, which may be the next one |
| `status` | enum | no | default `active` |

Schedule item (strict): `day` (`saturday` … `friday`, lowercase English), `time` (`HH:MM` 24h), `durationMinutes`
(integer 15 to 480), optional `location` (max 100).

Result: `applied` with `entityId = id`; `data: { "cardCode": "<new>" }` only when the server replaced a taken card
code. The student is created together with its parent and student access codes.
Rejections: `validation_failed` (including `discountType: "free"` without a known `exemptionReason`),
`forbidden`, `already_exists` (id exists, including a soft-deleted student), `not_found` (group missing or deleted).

Side effect: once the tenant has 5 active students, records the `students_added` onboarding milestone (best effort, never fails the command). The student's invoice of the month follows within seconds, in a transaction of its own (see Monthly invoice job).

### `student.patch`

Permission: `edit_students`

Payload: `{ "id": uuid, "fields": { ... } }` where `fields` may contain any of the `student.create` fields
except `id`/`cardCode` (so: `name`, `phone`, `parentName`, `parentPhone`, `groupId`, `discountType`,
`discountValue`, `discountIsPercent`, `exemptionReason`, `familyId`, `isPrivate`, `customMonthlyFee`,
`privateSchedule`, `notes`, `joinDate`, `status`), with the same types, but no defaults: only the sent keys change.
The discount rules (percent at most 100; `free` needs a known `exemptionReason`) are checked against the
merged result of current row and patch.

Side effect: a billing field reprices the student's invoices (see Repricing). Like `student.create`, it can reach the `students_added` milestone (re-activation).

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`.

### `group.create`

Permission: `edit_groups`

Payload (strict):

| Field | Type | Required | Notes |
|---|---|---|---|
| `id` | uuid | yes | |
| `name` | string | yes | 1 to 200 |
| `subject` | string | yes | 1 to 100 |
| `stage` | enum | yes | |
| `gradeYear` | grade key | yes | must end in `_<stage>` else `validation_failed` |
| `schedule` | array (max 14) of schedule items | no | |
| `maxStudents` | integer or null | no | 1 to 10000: the places in the group. Null or omitted: no limit. Nothing is refused past it; the public page says the group is full |
| `billingMode` | `monthly` or `per_session` | no | |
| `pricePerMonth`, `pricePerSession` | money string | no | |
| `sessionsPerPayment` | integer | no | 1 to 60, default 1. By the class: how many the teacher collects at once (4, 8, 12). It bills nothing; the apps offer that sum |
| `chargeAbsence` | boolean | no | default `false`. By the class: one the student missed (`absent`) is billed like one he came to |
| `isOnline` | boolean | no | |
| `color` | `#RRGGBB` uppercase hex or null | no | not a Flutter ARGB int |
| `sortOrder` | integer | no | 0 to 100000 |

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `already_exists`.

Side effect: records the `group_created` onboarding milestone (best effort: a milestone error never fails or rejects the command).

### `group.patch`

Permission: `edit_groups`

Payload: `{ "id": uuid, "fields": { ... } }`; `fields` any of `name`, `subject`, `stage`, `gradeYear`,
`schedule`, `maxStudents`, `billingMode`, `pricePerMonth`, `pricePerSession`, `sessionsPerPayment`, `chargeAbsence`, `isOnline`,
`color`, `sortOrder` (same types as `group.create`, no `status`: deletion goes through `entity.delete`). The stage/grade pairing is
checked against the merged result.

Side effect: `billingMode`/`pricePerMonth`/`pricePerSession`/`chargeAbsence` reprice the group's invoices (see Repricing).

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`.

### `lesson.create`

Permission: `create_exams`

Payload (strict): `id` (uuid), `subject` (1 to 100), `stage`, `name` (1 to 200); optional `gradeYear` (grade key
or null, must end in `_<stage>`), `term` (`term1`/`term2` or null), `sortOrder` (0 to 100000).

Result: `applied`, `entityId` = `id`; **or**, when a lesson with the same natural key already exists, `applied`
with `entityId` = the existing (canonical) lesson's id and `data: { "canonicalId": "<that id>" }`. In that case no
lesson is written; the server records the sent `id` as an **alias** of the canonical lesson. The client should
re-key its local row to `canonicalId`, but it does not have to rewrite queued commands: a later `lesson.patch` or
`entity.delete` naming the alias id is applied to the canonical lesson. Aliases are server-side only (not in the
feed) and disappear when the canonical lesson is deleted. A `lesson.create` naming an id that is already an alias
returns the same canonical answer.
Rejections: `validation_failed`, `forbidden`, `already_exists` (whenever `id` already exists as a lesson, whatever
its fields, including in another tenant).

### `lesson.patch`

Permission: `create_exams`

Payload: `{ "id": uuid, "fields": { ... } }`; `fields` any of `subject`, `stage`, `gradeYear` (nullable), `term`
(nullable), `name`, `sortOrder`. The merged result must keep the stage/grade pairing and must not collide with
another lesson's natural key.

`id` may be an alias recorded by a deduplicated `lesson.create`; it is resolved to the canonical lesson first.

Result: `applied`, `entityId` = the canonical lesson id (equal to `id` unless `id` was an alias, in which case
`data: { "canonicalId": ... }` is also returned).
Rejections: `validation_failed`, `forbidden`, `not_found`, `already_exists` (natural-key collision with another lesson).

### `question.create`

Permission: `create_exams`

Adds a question-bank entry. Payload (strict): `id`, `subject` (1..100), `stage`, `type` (`mcq`/`numeric`/`essay`), `difficulty` (`easy`/`medium`/`hard`), optional `gradeYear` (must belong to `stage`), `term`, `lessonId` (a lesson id or a lesson alias; resolved to the canonical lesson), `text`/`textAr` (1..5000 chars), `imageId` (a bank image uuid; at least one of `text`, `textAr`, `imageId` is required), `explanation`, `explanationImageId`, `tags` (up to 20 strings of 1..40 chars), `defaultMarks` (decimal string `"5.00"`, greater than 0, at most `9999.99`; default `"1.00"`).

By type:

- `mcq`: `optionCount` 2..6 and `correctOptions` (1..`optionCount` distinct integers in `[0, optionCount)`; the first is the primary answer) are required. `options` (exactly `optionCount` strings of up to 500 chars; an empty string only with `optionsInImage: true`) is required unless `optionsInImage` is true. `optionsAr` is optional with the same length. `acceptedAnswers` is not allowed.
- `numeric`: `acceptedAnswers` (1..10 plain decimals or fractions such as `"0.5"`, `"1/2"`; Arabic-Indic digits allowed; exponents are not) is required. No option fields.
- `essay`: no option fields and no `acceptedAnswers`.

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `already_exists` (the id exists, deleted or not), `not_found` (unknown or other-tenant lesson).

### `question.patch`

Permission: `create_exams`

Payload (strict): `{ "id": uuid, "fields": { ... } }`, any create field except `id` (nullable ones accept `null` to clear). The merged row is validated exactly like `question.create`, so changing `type` also needs the new type's fields and nulls for the old type's.

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `not_found` (unknown question, or unknown lesson), `entity_deleted` (the question is soft-deleted; it is not restored).

### `exam.create`

Permission: `create_exams`

Payload (strict): `id`, `kind` (`online`/`paper`), `groupId` (a live group of the tenant, else `not_found`), `title` (1..200), `subject` (1..100), optional nullable `term`, `examDate` (date), `durationMinutes` (1..600), optional nullable `paperTotal` (marks > 0; only for `kind` `paper`, else `validation_failed`: what a paper exam **without questions** is marked out of), optional `settings` (strict, every key optional):

| Key | Type | Default | Notes |
|---|---|---|---|
| `shuffleQuestions`, `shuffleOptions` | boolean | `false` | |
| `allowBack` | boolean | `true` | |
| `questionsPerStudent` | int 1..300 or null | `null` (all) | auto-graded questions each student gets |
| `essaysPerStudent` | int 0..300 or null | `null` (all) | |
| `participantStudentIds`, `bonusStudentIds`, `showWrongAnswersStudentIds` | distinct uuid arrays, ≤ 500 | `[]` | every id a non-deleted student of the tenant, else `not_found` |
| `smartStudents` | ≤ 200 `{ studentId, hardCount? }` (distinct students; `hardCount` 0..300 or null, stored as null when omitted) | `[]` | |
| `essayGraders` | ≤ 20 `{ staffId, questionIds }` (distinct staff; `questionIds` ≤ 300 distinct exam question ids) | `[]` | `staffId` = staff user id of an active member of the tenant, else `not_found` |

The exam starts in `status: "draft"` with no questions.
Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `already_exists`, `not_found`.

### `exam.patch`

Permission: `create_exams`

Payload (strict): `{ "id": uuid, "fields": { ... } }`, at least one of the `exam.create` fields except `id` (`kind`, `groupId`, `title`, `subject`, `term`, `examDate`, `durationMinutes`, `paperTotal`) and the `settings` keys, flattened (e.g. `{ "fields": { "questionsPerStudent": 2 } }`). References are checked as in `exam.create`. A new `paperTotal` re-derives every stored result, in any status; an exam turned `online` loses it.

Once the exam's status is not `draft`/`ready`, changing any of `kind`, `questionsPerStudent`, `essaysPerStudent`, `smartStudents`, `bonusStudentIds`, `shuffleQuestions`, `shuffleOptions` is `exam_locked` (sending the current value is not a change). Participants, graders, the show-wrong list, title, date and duration may always change.

A change to `groupId`, `questionsPerStudent`, `essaysPerStudent`, `smartStudents`, `bonusStudentIds`, `shuffleQuestions`, `shuffleOptions` or `participantStudentIds` re-derives every existing result of the exam and re-ranks it (only results that change get a feed entry); each result's `offRoster` is re-evaluated against the new group and participants.

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`, `exam_locked`.

### `exam.set_questions`

Permission: `create_exams`

Payload (strict): `{ "examId": uuid, "questions": [ { "bankQuestionId": uuid, "marks"?: marks string > 0, "bonus"?: boolean } ] }`, 0..300 distinct bank questions, in exam order.

Requires status `draft` or `ready` (else `exam_locked`; a deleted exam is `entity_deleted`). Each bank question (non-deleted, of the tenant, else `not_found`) is **copied** into the exam (its snapshot, with the answer key) replacing the previous set; later bank edits do not change the exam. `marks` defaults to the question's `defaultMarks`. The exam question id is `examQuestionId(examId, bankQuestionId)` (see "Natural-key ids").

The snapshot never travels in the feed. The `exams` row gets `questionsHash`/`essaysHash` (sha256 of the question/essay file, see "Exam question files" under "Exams"), `questionCount` (all questions), `essayCount`, `bonusCount` and `marksPool` (sum of the marks of non-bonus questions, cancelled ones included, so it equals a result's `totalMarks` when every student gets every question; at most `9999.99`, else `validation_failed`). When the result would produce the same files, nothing is written (no feed change). Bank questions newly added to the exam get `timesUsed + 1`.

Results already stored for the exam (a `ready` exam tried on devices) are re-derived against the new snapshot and re-ranked. **The new snapshot is copied from the bank again, so it discards earlier `exam.regrade` fixes** (keys set, questions cancelled): re-apply them after `exam.set_questions` if they are still wanted.

Result: `applied`, `entityId = examId`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`, `exam_locked`.

### `exam.set_status`

Permission: `run_exams`

Payload (strict): `{ "examId": uuid, "status": "draft" | "ready" | "running" | "paused" | "finished" }`.

Allowed: `draft ↔ ready`, `ready → running`, `running ↔ paused`, `running|paused → finished`, `finished → running`, and for `paper` exams also `ready → finished`. A paper exam without questions (`paperTotal`, marks written by hand) has nothing to prepare or run: it may go `→ finished` from any status, and marks recorded while it was a draft always count. The current status is a no-op success (no write). Anything else is `invalid_transition`; any move of a deleted exam is `entity_deleted`.

Every status change re-applies the family-visibility rule to the exam's results (see "Results" under "Exams"):
moving to `finished` makes its final, approved-or-essay-free results family-visible; moving away from `finished`
(`finished → running`) hides them again. Moving into or out of `draft` re-derives every result, because submissions
received while the exam was `draft` count only while it still is (see "Submissions, attempts and revisions").
Only results whose row changes get a feed entry, except that moving into or out of `finished` re-sends **every**
result of the exam (per-answer correctness is redacted in the feed unless the exam is `finished`, see "Results").

A result that becomes family-visible (or whose visible grade later changes) writes an `exam_result` notification in the
same transaction; re-showing an unchanged grade is silent (see `docs/NOTIFICATIONS.md`).

Result: `applied`, `entityId = examId`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`, `invalid_transition`.

### `exam.regrade`

Permission: `create_exams`

Payload (strict): `{ "examId": uuid, "questionId": uuid, "action": "set_key" | "cancel" | "restore", "correctOptions"?: [int, …], "acceptedAnswers"?: [string, …] }`.

Fixes one of the exam's frozen questions after the fact. Allowed in any exam status except deleted (`entity_deleted`);
an unknown or other-tenant exam, or a question not in this exam, is `not_found`.

- `set_key` needs **exactly one** of `correctOptions` (an MCQ: 1..`optionCount` distinct ints in `[0, optionCount)`,
  the first is the primary answer, as in the bank) or `acceptedAnswers` (a numeric question: 1..10 plain decimals or
  fractions). The wrong field for the type, both, neither, or any key on an essay is `validation_failed`. The bank
  question is not changed.
- `cancel` / `restore` set / clear the question's `cancelled` flag (no key fields allowed). A cancelled question
  earns every student its full marks; a cancelled essay needs no grade and counts in neither `essaysTotal` nor
  `essaysGraded`.

The exam's `questionsHash`/`essaysHash`, `questionCount`, `essayCount`, `bonusCount` and `marksPool` are rebuilt
(`marksPool` counts cancelled questions, so a cancel or restore leaves it unchanged), so devices see a new hash in the `exams` feed row and refetch the question files. Every result of the exam is then
re-derived and the exam re-ranked (only results whose grade changes get a feed entry). One `exam.regraded` audit
records `{ questionId, action, changes: [ { studentId, before, after } ] }` listing only the changed results; each
changed family-visible result also gets its own `exam_result.grade_changed` audit. An identical regrade (the same key,
or cancelling a cancelled question) writes nothing: no hash change, no feed entry, no audit.

If an approved result's essays are no longer all graded (an essay was restored), it reads `essayState: "pending"`
(hidden from families, unranked) until that essay is graded; the existing approval then applies again.

Result: `applied`, `entityId = examId`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `entity_deleted`.

### `exam_result.submit`

Permission: `run_exams`

Payload (strict):

| Key | Type | Notes |
|---|---|---|
| `examId`, `studentId` | uuid | an exam / student of the tenant, **including** soft-deleted ones, else `not_found` |
| `attempt` | int 0..20 | a retake is a new attempt (it gets a new question set) |
| `revision` | int 0..1000000 | stamped by the LAN exam server: 0 for the first snapshot of a student's attempt, +1 for every later snapshot of that student; a new attempt starts again at 0 |
| `status` | `in_progress` / `submitted` / `timed_out` / `blocked` | |
| `answers` | ≤ 300 answers, distinct `questionId` (else `validation_failed`) | see below |
| `startedAt` | ISO timestamp | |
| `submittedAt`? | ISO timestamp or null | |
| `timeTakenSeconds`? | int 0..86400 or null | |
| `blockedReason`? | string ≤ 300 or null | e.g. `left_app` |
| `tabSwitches`? | ≤ 500 `{ ts: ISO timestamp, event: "hidden" \| "visible" }` | `tabSwitchCount` = the number of `hidden` events |

An answer (strict): `questionId` (exam question id), and optionally `selectedOption` (int 0..5 or null),
`numericAnswer` (string ≤ 40 or null), `textAnswer` (≤ 5000 or null), `photoIds` (≤ 10 distinct uuids),
`answeredAt` (ISO or null). `numericMarkedCorrect` is accepted but ignored (stored as null): only a teacher's paper
marking (`exam_result.record_paper`) may mark a numeric answer correct.

**Student work is never refused**: the command applies for any tenant status, any exam status (a `draft` or deleted
exam included) and a student outside the exam's group and participants (the result gets `offRoster: true`,
re-evaluated whenever the result is re-derived). It is rejected only for an unknown or other-tenant exam/student
(`not_found`, identical either way), a schema failure or a missing permission. The exam's status at receipt is
stored with the submission: a submission received while the exam was `draft` (a teacher trying the exam on a real
student's device) counts only while the exam is still `draft`, and is ignored once it leaves `draft`.

Every distinct payload is stored (append-only) under the command id; the **same** payload resent under another
command id (a LAN relay retry) is `applied` with `data: { "duplicate": true }` and changes nothing. "Same" is
judged on the canonical form: every timestamp re-written as UTC ISO with milliseconds (`2026-12-10T09:00:00.000Z`),
answers sorted by `questionId`, absent optional keys as `null`/`[]`; the payload hash is the sha256 of that canonical
JSON, so a re-serialised equivalent payload (another offset, key order or answer order) is a duplicate. The stored
answers (and the feed's `answers`) are in `questionId` order. The result row
(id `examResultId(examId, studentId)`, see "Natural-key ids") is then re-derived on the server from **all** stored
submissions, whatever their arrival order: the winner is the max of (online over paper, `attempt`, `revision`,
payload hash). So a stale lower revision arriving late is stored but never wins. Two different payloads with the
same `attempt` and `revision` are both stored, the larger payload hash wins and an
`exam_result.divergent_submission` audit is written.

Scoring uses the exam's frozen questions (never the bank) and the student's own question set for the winning
`attempt` (random subset, essays, bonus). An answer to a question outside the student's set is kept unscored and
listed in `unknownAnswerIds`. Ranks are competition ranks ("1224") on `percentage` over the exam's results with
status `submitted`/`timed_out` and no essay pending; other results have `rank: null`. Any other result whose rank
changes gets a new feed entry.

Result: `applied`, `entityId` = the result id, `data: { status, score, totalMarks, percentage, essayState }`
(marks/percentage strings).
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `exam_result.record_paper`

Permission: `grade_exams`

A teacher enters a student's paper sheet. Works for `kind: "paper"` and `kind: "online"` exams alike.

Payload (strict):

| Key | Type | Notes |
|---|---|---|
| `examId`, `studentId` | uuid | an exam / student of the tenant (soft-deleted included), else `not_found` |
| `answers` | ≤ 300 answers, distinct `questionId` (else `validation_failed`) | see below |
| `overrideScore`? | marks string | a typed total that replaces the computed score |
| `model`? | int 1..26 | the printed model the student had (1 = أ), see "Printed models"; left out for a paper in the student's own order |

An answer (strict): `questionId` (exam question id), and optionally `selectedOption` (int 0..5 or null) and
`numericMarkedCorrect` (boolean: the teacher marked the numeric answer right or wrong). `selectedOption` uses the
exam's **original** (unshuffled) option order: the device maps a printed position back through the student's
`optionOrder`. Online-only fields (`numericAnswer`, `textAnswer`, `photoIds`, `answeredAt`) are `validation_failed`.
This is the only command that stores `numericMarkedCorrect`.

- If the result's current winning submission is online → `result_is_online`: a paper sheet never overwrites a
  student's online work. Nothing is stored. (An online `exam_result.submit` arriving **after** a paper entry is
  applied and wins: online always beats paper.)
- `overrideScore` when the student's question set contains a (non-cancelled) essay → `typed_score_with_essays`.
  Essay marks on paper are entered with `essay.grade`; the result then waits for `exam_result.approve` as usual.
  A cancelled essay needs no grade, so it never blocks a typed score.
- `model` on an exam that gives students different questions (a subset, or bonus questions for some) → `validation_failed`.
  The result carries it as `paperModel` (null otherwise); it changes no mark, only which number each question had.
- `overrideScore` above the student's total marks (the non-bonus questions of their set, or the exam's `paperTotal` when it has no questions) → `marks_exceed_exam`
  (a typo guard; extra marks go through `exam_result.set_bonus`).
- Each entry is stored (append-only, id = the `commandId`) as a submission with `source: "paper"`, `attempt: 0`,
  `status: "submitted"` and `revision` = 1 + the result's highest paper revision, so the **last arrival wins** among
  paper entries (re-entering the same sheet is a new entry). The result is then re-derived and the exam re-ranked as
  for `exam_result.submit`, and an `exam_result.paper_recorded` audit records before/after.

Result: `applied`, `entityId` = the result id, `data: { revision, status, score, totalMarks, percentage, essayState }`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `result_is_online`, `typed_score_with_essays`, `marks_exceed_exam`.

### `essay.grade`

Permission: `grade_exams`

Payload (strict): `{ "examId": uuid, "studentId": uuid, "questionId": uuid, "marks": "4.50", "feedback"?: string ≤ 1000 or null }`.

- `questionId` must be a `type: "essay"` question (bonus or not) of **this** exam's frozen questions, else
  `not_an_essay` (an MCQ, a numeric, another exam's question or an unknown id).
- `marks` (marks string) must not exceed the question's marks, else `marks_exceed_question`.
- The result (`examResultId(examId, studentId)`) must exist (a submission was stored), else `result_not_found`.
- Like `exam_result.submit`, grading is never refused for the tenant or exam status (a deleted exam included).
  Unknown or other-tenant exam/student → `not_found`.
- Any `grade_exams` holder may grade any essay: the exam's `essayGraders` is a work list for the apps, never a lock.
  `gradedBy` records who graded.

Every grade is stored (append-only) as an event with id = the `commandId`. Its ordering time is
`least(clientTs, server now + 5 minutes)`. Per question, the grade with the latest ordering time wins (an equal time:
the larger event id), so two devices grading offline converge to the same result in any arrival order. The
answer gets `awardedMarks`, `feedback`, `gradedBy` and `gradedAt` (the ordering time); the result's scores and the
exam's ranks are re-derived. If the result is family-visible (approved) and its grade changes, an
`exam_result.grade_changed` audit records before/after.

Result: `applied`, `entityId` = the result id, `data: { score, bonus, effectiveScore, totalMarks, percentage,
essayState, essaysTotal, essaysGraded, familyVisible }`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `result_not_found`, `not_an_essay`, `marks_exceed_question`.

### `exam_result.approve`

Permission: `create_exams`

Payload (strict): `{ "examId": uuid, "studentIds": [uuid, …] }` (1..200 distinct).

For each student: a result whose essays are all graded (`essaysGraded = essaysTotal`; cancelled essays count in
neither) is approved for its **current winning submission** (`approvedBy`, `approvedAt`, `essayState: "approved"`),
which can make it family-visible. A result with an ungraded essay is skipped with `essays_ungraded`; a student with
no result of this exam (including another tenant's student) is skipped with `result_not_found`. An already approved
result is listed as approved and not rewritten. If a newer submission later wins, the result needs approval again
(`essayState: "pending"`, hidden from families; `familyVisibleAt` keeps the first-visible time).

Result: `applied`, `entityId = examId`, `data: { "approved": [studentId, …], "skipped": [ { "studentId", "code" } ] }`.
Rejections: `validation_failed`, `forbidden`, `not_found` (unknown exam).

### `exam_result.set_bonus`

Permission: `grade_exams`

Payload (strict): `{ "examId": uuid, "studentId": uuid, "bonus": "3.00" }` (non-negative marks string).

Sets the result's `manualBonus`; `bonus` = earned bonus + `manualBonus`, and `effectiveScore` = score + bonus capped
to `0..totalMarks`. Scores and ranks are re-derived. The same bonus again writes nothing.

Result: `applied`, `entityId` = the result id, `data` as for `essay.grade`.
Rejections: `validation_failed`, `forbidden`, `not_found` (unknown exam), `result_not_found`.

### `profile.patch`

Permission: `manage_settings`

The teacher profile is one row per tenant; its id is the **tenant id**. Payload: `{ "fields": { ... } }`, any of:

| Field | Type |
|---|---|
| `displayName` | string, 1 to 200 |
| `honorific` | enum (see conventions) |
| `gender` | `male` or `female`; must agree with the honorific (current value is used for the one not sent) |
| `subjects` | array of strings (1 to 60 chars each), max 30 |
| `gradesTaught` | array of grade keys |
| `timezone` | IANA time zone name |
| `currency` | `"EGP"` |
| `contactPhone` | Egyptian mobile or null |
| `payWallet` | Egyptian mobile or null: the phone wallet parents transfer the fees to. **Owner only** (`forbidden` for anyone else, whatever their permissions): whoever changes it changes whose pocket the fees go to |
| `payInstapay` | null, or where InstaPay sends money: an address (`ahmed@instapay`; a bare `ahmed` is completed, stored in lower case), an Egyptian mobile, or a link `https://ipn.eg/...`. Owner only |
| `slogan` | string or null, max 200 |
| `bio` | string or null, max 2000 |
| `registrationOpen` | boolean |
| `accent` | teacher page accent: `green` (default), `blue`, `cyan`, `violet`, `pink`, `orange`, `brown`, `navy` or `slate` (the `teacherAccents` of `packages/tokens/tokens.json`); anything else is `validation_failed` |
| `pageShowSchedule` | boolean (default `true`): show group times on the public teacher page |
| `dailySummaryEnabled` | boolean (default `true`): send the daily family summary |
| `dailySummaryHour` | integer 0 to 23 (default `21`), tenant-local hour from which the daily summary is sent |
| `quietHoursStart` | integer 0 to 23 or null; push quiet hours start (tenant-local hour) |
| `quietHoursEnd` | integer 0 to 23 or null; quiet hours end (exclusive). Checked on the merged row (the stored value is used for the one not sent): both null or both set, and different, else `validation_failed`. The window may wrap past midnight; a push created inside it waits until the next local `quietHoursEnd:00` (the in-app notification is immediate) |
| `feeReminders` | boolean (default `false`): parents are reminded of unpaid fees by themselves (`docs/NOTIFICATIONS.md`, "Fee reminders") |
| `billingMode` | `monthly` or `per_session` |
| `billDay` | integer 1 to 28: the day a month's invoices come out. Up to 15 the teacher collects at the start of the month, from 16 on at its end (see `dueOn`) |
| `halfMonthThreshold` | integer 1 to 28 |
| `graceDays` | integer 0 to 27 |
| `siblingDiscountPercent` | JSON number 0 to 100 with at most 2 decimal places (more is `validation_failed`); the feed returns it as a decimal **string** with 2 places (`12.5` comes back as `"12.50"`) |
| `exemptionReasons` | array (max 50) of `{ "key": "^[a-z0-9_]{1,32}$", "label": string 1 to 100 }`, keys unique; replaces the whole list |

Note the asymmetry: billing fields are sent flat here (`billingMode`, `billDay`, ...) but the feed carries them
nested under `billing` (`billing.mode`, ...). Changing a billing field writes an audit entry, and so does `payWallet` or
`payInstapay` (`settings.pay_to_changed`).

Side effect: `siblingDiscountPercent`/`halfMonthThreshold` reprice the tenant's invoices (see Repricing). `billDay` gives the unpaid
invoices of the current month and later their new `issuedOn` and `dueOn`, and runs the monthly invoice job for the tenant.

**A title typed into `displayName` is not stored in the name.** Every surface prints `<honorific> <displayName>`, so
the server peels one leading title off (`apps/api/src/settings/teacher-name.ts`): «أ. سامي» is stored as «سامي»,
and a recognised title word also becomes the honorific when the patch sets neither `honorific` nor `gender`
(«مستر أحمد» -> `mister` + «أحمد», «أستاذة منى» -> `ustaza` + «منى», "Miss Mona" -> `miss` + "Mona"). Sign-up
applies the same rule to `teacherName`, and takes an optional `honorific` (the title chosen on the form) that
wins over a typed one. A client that edits the name must show the value the feed returns, not the text it sent.

**Direction overrides are removed from the text fields** (`displayName`, `subjects`, `slogan`, `bio`, exemption
labels): U+202A to U+202E and U+2066 to U+2069, which can make text read as something other than what is stored.
The plain marks (LRM, RLM, ALM) and the joiners are kept. Sign-up names and the public registration form follow
the same rule, and `GET /public/t/:slug` removes them from everything it returns, group names and places included.

Result: `applied`, `entityId = tenantId`.
Rejections: `validation_failed` (including honorific/gender mismatch, an incomplete or empty quiet-hours pair, and an unknown `accent`), `forbidden`, `not_found` (no profile row; should not happen).

The logo and cover are not command fields: they are uploaded over REST (see "Teacher page media"), and the
feed carries only their versions (`logoVersion`, `coverVersion`).

### `teacher_link.set`

Permission: `manage_settings`

Upsert by platform. Payload (strict): `platform` (`website`, `youtube`, `facebook`, `tiktok`, `instagram`,
`telegram`, `x`, `whatsapp`), `url` (trimmed, max 500, must start with `https://` and have a host), optional
`sortOrder` (0 to 1000; omitted keeps the current value on update, `0` on insert).

Result: `applied`, `entityId` = the link id (server-generated on first set; stable afterwards).
Rejections: `validation_failed`, `forbidden`.

### `teacher_link.delete`

Permission: `manage_settings`

Payload (strict): `{ "platform": <platform> }`. Hard delete; the feed gets an `op:"delete"` entry. Audited
(`teacher_link.deleted`, with the deleted link).

Result: `applied`, `entityId` = the deleted link id.
Rejections: `validation_failed`, `forbidden`, `not_found` (no link for that platform).

### `attendance.mark`

Permission: `mark_attendance`

Payload (strict): `studentId` (uuid), `groupId` (uuid), `date` (date), `status` (`present`/`absent`/`late`),
optional `notes` (string or null, trimmed, max 1000).

Upsert on the natural key `(studentId, groupId, date)`; the row id is the deterministic id above. Two devices
marking the same key converge on one row: the **last arrival wins** and the feed has exactly one entry.
**Notes are overwritten on every mark**: omitting `notes`, `null`, or an empty string clears existing notes (they
are not preserved). `markedBy` becomes the actor of the latest mark. A re-mark with identical status and notes by
the same actor is a no-op (no feed entry).

Constraints: `date` must be at most **tomorrow** in the tenant time zone (the profile `timezone`). The student and
the group must exist in the tenant; a **soft-deleted student and a deleted (or archived) group are both
accepted** (offline work is never lost; the row stays visible in the feed). The group need not be the student's own: one who
comes to another group's class in place of his is marked with that group, his family reads what that class was about, and a
class of his is counted once wherever he had it.

Side effect: the student's per-session invoice of `monthOf(date)` follows the attendance (see Per-session invoices); the first mark records the `attendance_taken` onboarding milestone.
A money failure never rejects the mark. The mark also notifies the student's family (`attendance_present` for
`present`/`late`, `attendance_absent` for `absent`; parent and student devices; once per row and status), except for
a soft-deleted student or a `date` more than 2 days before tenant-local today. A notification failure never rejects
the mark.

Result: `applied`, `entityId` = the natural-key id.
Rejections: `validation_failed` (including date more than one day ahead), `forbidden`, `not_found` (student or group).

### `attendance.clear`

Permission: `mark_attendance`

Payload (strict): `studentId`, `groupId`, `date`. Deletes the row matching the natural key (matched by key, not by
derived id). Clearing a key with no row is still `applied`. Same date and existence checks as `attendance.mark`.
The feed gets an `op:"delete"` entry (id = natural-key id) when a row existed.

Side effect: as `attendance.mark` (see Per-session invoices); clearing can cancel the invoice as `no_sessions`.

Result: `applied`, `entityId` = the natural-key id.
Rejections: `validation_failed`, `forbidden`, `not_found` (student or group).

### `homework.mark`

Permission: `mark_homework`

Same as `attendance.mark` (same payload, natural key, last-arrival-wins, notes overwrite, date rule) with
`kind = homework` in the id derivation and `status` one of `not_submitted`, `done`, `not_done`, `late`.

Side effect: notifies the student's family (`homework`; parent and student devices; once per row and status), with
the same exceptions as `attendance.mark` (soft-deleted student, `date` more than 2 days back). A notification failure
never rejects the mark.

Result: `applied`, `entityId` = the natural-key id.
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `homework.clear`

Permission: `mark_homework`

Same as `attendance.clear` for homework rows.

Result: `applied`, `entityId` = the natural-key id.
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `class.log`

Permission: `mark_homework`

Payload (strict): `groupId` (uuid), `date` (date), and at least one of `topic` (what was taught; string or null, trimmed, max 200)
and `homework` (the homework in words; string or null, trimmed, max 1000). An empty string is `null`.

What a class of a group was about. One row per `(groupId, date)`; its id is uuid v5 of `class|<groupId>|<date>` in the namespace of the
marks (`classDayId`). `date` is the day the class was held: for a moved class, the day it was moved to. Only the keys that are sent are
written, so two people can write the topic and the homework, and neither touches a change of plan (`class.plan`); per key the last
arrival wins. A row with no topic, no homework and no plan is deleted (`op:"delete"` in the feed).

Constraints: as `attendance.mark` (`date` at most tomorrow; an archived or deleted group is accepted).

Side effect: the first time a class has a homework, the family of every active student of the group is told (`homework_set`), unless the
class is more than 2 days back.

Result: `applied`, `entityId` = the natural-key id.
Rejections: `validation_failed`, `forbidden`, `not_found` (group).

### `class.plan`

Permission: `edit_groups`

Payload (strict): `groupId` (uuid), `date` (the day the timetable has the class, or the day of an extra one), `plan`:

| `plan` | Meaning | Also |
|---|---|---|
| `cancelled` | The class is off | optional `note` |
| `moved` | Held on `newDate` at `newTime` instead; `newDate` may be the same day | `newDate`, `newTime` (`HH:MM`) required; optional `durationMinutes` (15..480), `note` |
| `extra` | One more class than the timetable has, on `date` at `newTime` | `newTime` required; optional `durationMinutes`, `note` |
| `null` | As the timetable says (undoes any of the above) | nothing |

`note` (trimmed, max 300) is told to the families. All of these are replaced together; the topic and the homework stay. `date` and
`newDate` are at most 366 days ahead. The timetable itself (`groups.schedule`) is not touched: this is about one day. Which classes a day
has is therefore: the slots of its weekday, without the ones cancelled or moved away, with the ones moved to it and the extra ones.
Clients share one implementation of that rule: `packages/mudarris_api/lib/src/classes/classes_on.dart`.

Side effect: the family of every active student of the group is told (`class_change`) when this is not what they were last told about the
class; nothing for a class that is over.

Result: `applied`, `entityId` = the natural-key id.
Rejections: `validation_failed`, `forbidden`, `not_found` (group).

### `entity.delete`

Permission: per entity (checked by the handler; the owner passes all)

Payload (strict): `{ "entity": "group" | "student" | "lesson" | "question" | "exam", "id": uuid }`. Any other `entity` is `validation_failed`.

| `entity` | Permission | Effect | In the feed |
|---|---|---|---|
| `group` | `edit_groups` | Soft delete: `status` becomes `deleted`. Already deleted is a no-op success. | `groups` upsert with `status: "deleted"` |
| `student` | `delete_students` | Soft delete: sets `deletedAt`; the student's access codes are deactivated and their family devices signed out in the same transaction. Already deleted is a no-op success. | `students` upsert with `deletedAt` set |
| `lesson` | `create_exams` | Hard delete. `id` may be a lesson alias (see `lesson.create`); the canonical lesson is deleted. | `lessons` `op:"delete"` |
| `question` | `create_exams` | Soft delete: sets `deletedAt`. Already deleted is a no-op success. Exam snapshots are unaffected. | `question_bank` upsert with `deletedAt` set |
| `exam` | `create_exams` | Soft delete: `status` becomes `deleted`. Already deleted is a no-op success. Results and submissions are kept; its results stop being family-visible (`familyVisible: false`; scores and ranks unchanged). | `exams` upsert with `status: "deleted"`; an `exam_results` upsert for each result that was family-visible |

Every delete is audited with the entity as it was before the delete.

Result: `applied`, `entityId` = the affected id (for a lesson alias: the canonical lesson id).
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `student.erase`

Permission: `owner` (nobody else, whatever his permissions: nothing brings it back)

Payload (strict): `{ "id": uuid }`. Deletes the student like `entity.delete` and forgets who he was: his name, numbers, notes and
family, the attendance, homework, results and answers, the family's codes and devices, the guardian's consent, the notifications,
and what the audit log said about him. Works on a student deleted before; a second time is a no-op success.

What stays is money without a name: the row in `students` with a neutral `name`, a new `cardCode` and `deletedAt`, and his
invoices, payments and credit with their notes emptied. The photos he handed in are removed from the storage within a day.

In the feed: `students`, `payment_events` and `invoice_adjustments` upserts, and `op:"delete"` for each `attendance`, `homework`
and `exam_results` row. A device has nothing else to do.

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `pending_registration.dismiss`

Permission: `edit_students`

Payload (strict): `{ "id": uuid }`. Hard deletes the waiting registration (feed `op:"delete"`), audited.

Result: `applied`, `entityId = id`.
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `pending_registration.convert`

Permission: `edit_students`

Payload (strict): `{ "id": uuid, "student": { ... } }` where `student` takes the `student.create` fields; `name` is
required and `id` and `cardCode` are optional (the server generates them). The registration is deleted and a
student plus its access codes created in one step. The guardian's consent given on the form, when there is one, becomes the
student's, dated when the form was sent.

Result: `applied`, `entityId` = the **new student's id** (not the registration id).
Rejections: `validation_failed`, `forbidden`, `not_found` (registration missing, or group missing or deleted),
`already_exists` (student id taken).

Side effect: as `student.create` (the converted student counts toward the `students_added` onboarding milestone).

### `payment.record`

Permission: `collect_payments`

Payload (strict): `studentId` (uuid), `month` (`YYYY-MM`), `amount` (money string, > 0 and at most `1000000.00`), optional `method`
(`cash`/`instapay`/`wallet`/`other`, default `cash`), optional `note` (string, trimmed, max 500; empty = none).

Appends one `payment_events` row with `kind: "payment"` and **`id` = the commandId** (the event id; resending the
command replays it and never adds a second event). `clientTs` is stored as sent; the ordering time is
`effectiveTs = least(clientTs, server now + 5 minutes)`. If the `(studentId, month)` invoice does not exist it is
created first from the current billing rules with `origin: "payment"` (an unbillable month gets a `0.00` invoice).

**Money is never refused**: the payment is accepted for a cancelled, holiday, unbillable or soft-deleted-student
invoice and whatever the tenant's status or plan. Anything above the net becomes `overpaid` and the student's credit. It is
also an open `overpayment` conflict when the invoice is monthly and more than one person took its counted payments (a payment put
back counts for whoever took it): then the same month may have been collected twice. One person who takes more than what is asked
is paid in advance. A payment whose `effectiveTs` is **before the invoice's `lastReopenTs`** is stored but
does not count; unless a later reopen listed it as seen, it joins the invoice's derived `voided_payment` conflict
(see `payment.reopen`).

The invoice is then re-derived from all its events (`payment.recorded` audit with `before`/`after`). Two devices
paying the same invoice offline both count (sums are commutative); arrival order never changes the result.

Side effect: a **counted** payment notifies the student's parent devices only (`payment_recorded`, with the amount and
the remaining balance; once per payment event). A payment that does not count, or one for a soft-deleted student, is
not notified. A notification failure never rejects the payment. What is over the sum goes to the student's other open months by
itself (see Money in advance).

Constraints: `month` from `2020-01` up to the tenant's current month + 2 (profile time zone). The student must exist
in the tenant (soft-deleted students are accepted).

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }`.
Rejections: `validation_failed` (amount format, zero, above `1000000.00`, month range), `forbidden`, `not_found` (student), `already_exists` (a
payment event with this id already exists, e.g. a commandId reused across tenants), `not_billable` (defensive: no
invoice could be created; not expected in practice). A commandId reused with a different payload is
`command_id_reused` (engine).

### `payment.reopen`

Permission: `edit_invoices`

Payload (strict): `studentId` (uuid), `month` (`YYYY-MM`), `seenCollected` (money string: the `collected` the device
showed when the user reopened; audit / cross-check only), **`seenEventIds`** (required array of at most 200 uuids,
may be empty), optional `reason` (string, trimmed, max 500).

**`seenEventIds` (ruling R13)** = the ids of every `payment`/`credit` event of this invoice that the device showed as
**counted** when the user pressed reopen, built from **local state including the device's own outbox** (payments
it recorded offline and has not sent yet: their event id is their commandId). Restore events it displayed count too.
They are what the user knowingly voids. Ids are lowercased and de-duplicated and stored as sent on the event; an id
that is not an event of this invoice when the reopen arrives (another invoice's, or one this server has not received
yet) is logged, and takes full effect (time below and "seen") as soon as that event is on this invoice. A mismatch
between `seenCollected` and the sum of the seen events is logged and audited (`seenSum`), never rejected.

Appends a `kind: "reopen"` event (`id` = commandId, no amount, `seenCollected` and `seenEventIds` stored on the
event). The stored `effectiveTs` is the clamped client time `least(clientTs, server now + 5 minutes)`; the reopen's
**ordering time is derived from the event set** every time the invoice is recomputed (R15):

    reopenTs = max(stored effectiveTs, newest effectiveTs of its seen events present on this invoice + 1 ms)

so a device whose clock runs behind still voids what it saw, even when a seen event reaches the server after the
reopen. The invoice's `lastReopenTs` is the latest derived `reopenTs` (it can be later than the reopen event's own
`effectiveTs` in the feed); "counted" on the device always compares with the invoice's `lastReopenTs`. A reopen at `R` voids every payment and credit of the
invoice with `effectiveTs < R`; events at or after `R` count; only the latest reopen matters for `collected`. If the
invoice does not exist yet it is created first (`origin: "payment"`, like `payment.record`), so a reopen is never lost.

**`voided_payment` conflicts are derived per event** (R13), recomputed with the invoice from its full event set
(never raised at arrival time), so every arrival order yields the same open conflicts. A `payment` event `e`
(restore events included) is

- **voided** iff `e.effectiveTs <` the invoice's latest (derived) reopen time;
- **seen** iff some reopen `R` with `e.effectiveTs <` R's derived time lists `e` in its `seenEventIds` (every listed
  event of the invoice qualifies, since the derivation moves `R` past it);
- **restored** iff a restore event points at it (`restoresEventId = e.id`);
- **acknowledged** iff a resolved `acknowledged` voided_payment conflict of the invoice lists it.

The conflict holds every event that is voided and not seen, not restored, not acknowledged; its `amount` is their
sum and `eventIds` lists them (sorted). **Credits are never in it**: a voided credit is not missing money, it returns
to the student's credit balance. There is at most one open `voided_payment` conflict per invoice
(`paymentEventId: null`); it opens when the set becomes non-empty, follows the set while open, and is resolved
`cleared` when the set empties. A late payment older than the latest reopen joins it (unless a reopen saw it); a
restore that a later reopen voids unseen joins it as its own event. The invoice is audited `payment.reopened`
(`before`/`after`, `seenCollected`, `seenSum`, `seenEventIds`, `unknownSeenEventIds`, `voided` = what this reopen
voided when it arrived).

Constraints: same month range as `payment.record`.

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }`.
Rejections: `validation_failed` (incl. missing `seenEventIds`, more than 200, a non-uuid), `forbidden`, `not_found`
(student), `already_exists`, `not_billable` (as above).

Side effect: credit the reopen gave back while it undid a payment pays the month again by itself; credit that was all it undid stays
off that month (see Money in advance).

### `invoice.create`

Permission: `edit_invoices`

Payload (strict): `studentId` (uuid), `month` (`YYYY-MM`). Creates the invoice from the current billing rules with
`origin: "manual"`. If it already exists the command is `applied` with the existing id (idempotent across command ids).

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }`.
Rejections: `validation_failed`, `forbidden`, `not_found` (student), `not_billable` (no live group and not
private with a custom fee, or a monthly holiday month at 0%). A per-session student with no attended sessions yet
gets a `0.00` invoice. An invoice created with net `0.00` (a free student, 0 sessions, an unbillable month taking a
payment) is stored `paid` from the start (status is always derived: nothing owed), never `pending`, so it is never
overdue; the same holds for the monthly job.

Side effect: money the student has over goes to the invoice by itself (see Money in advance).

### `invoice.cancel`

Permission: `edit_invoices`

Payload (strict): `studentId`, `month`, optional `reason` (trimmed, max 200; audit only). Sets `status: "cancelled"`
(`cancelReason: "manual"`) and supersedes the invoice's open repricing proposal. Refused with `invoice_has_payments` while anything is collected (`payment.reopen` first).
Already cancelled is `applied` with no write. Audited `invoice.cancelled`.

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }` (`remaining` `"0.00"`).
Rejections: `validation_failed`, `forbidden`, `not_found` (student or invoice), `invoice_has_payments`.

### `invoice.uncancel`

Permission: `edit_invoices`

Payload (strict): `studentId`, `month`. Clears the cancellation and re-derives the invoice (payments taken while it was
cancelled count again; their overpayment and credit clear). Not cancelled is `applied` with no write. Audited
`invoice.uncancelled` (`cancelReason`: the previous `manual`/`holiday`/`no_sessions`, `before`/`after`).

Side effect: money the student has over goes to the invoice by itself (see Money in advance).

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }`.
Rejections: `validation_failed`, `forbidden`, `not_found`.

### `invoice.adjust`

Permission: `edit_invoices`

Payload (strict): `studentId`, `month`, `delta` (signed money string, not zero, `|delta|` at most `1000000.00`),
`reason` (trimmed, 1..200). Adds `delta` to the invoice's `adjustmentsTotal` and re-derives it. A result with net
below zero is rejected `net_would_be_negative`.
Audited `invoice.adjusted` (`delta`, `reason`, `before`/`after`). Also records an `invoice_adjustments` row
`{ kind: "manual", reason: "manual", note: <reason>, status: "confirmed" }` (feed entity; informational, the amount
is already in `adjustmentsTotal`).

Side effect: money the student has over goes to the invoice by itself (see Money in advance).

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `net_would_be_negative`.

### `invoice.add_extra`

Permission: `edit_invoices`

Payload (strict): `studentId`, `month`, `title` (trimmed, 1..60), `amount` (positive money string, at most `1000000.00`).
A booklet, a book, a revision class on top of the month: `amount` is added to the invoice's `adjustmentsTotal`, and an
`invoice_adjustments` row `{ kind: "manual", reason: "manual", title, delta: amount, note: null, status: "confirmed" }` is
recorded **with the command id as its `id`**, so a device can show it before the command is sent. The `title` is read by the
family (`GET /family/money` `extras`); the `reason` of `invoice.adjust` never is.

- No invoice yet: it is created as by `invoice.create`, also for a student-month nothing else is billed for (a free student,
  no group, a holiday): the extra is then all that is owed.
- An invoice the server cancelled by itself (`cancelReason` `holiday` or `no_sessions`) comes back `pending` with only the
  extra on it. One cancelled by hand is `invoice_cancelled`: `invoice.uncancel` first, or use another month.
- While `adjustmentsTotal` is above zero an unpaid invoice is not cancelled by a holiday or by its last class being cleared:
  its own amount goes to `0.00` and the extra stays owed.

Audited `invoice.extra_added` (`title`, `amount`, `extraId`, `before`/`after`).

Side effect: the student's parent devices are told (`invoice_extra`, with the title, the amount and what is owed now); see
`docs/NOTIFICATIONS.md`. Money he has over goes to it by itself (see Money in advance).

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid, extraId }`.
Rejections: `validation_failed`, `forbidden`, `not_found` (student), `invoice_cancelled`.

### `invoice.remove_extra`

Permission: `edit_invoices`

Payload (strict): `{ "id": uuid }`, the extra's id. Takes `delta` out of `adjustmentsTotal` again and sets the row's `status`
to `dismissed`; the family no longer sees it. What was paid for it is overpaid, so it becomes credit. One that is off already
is `applied` with no write. Audited `invoice.extra_removed`.

Side effect: that credit goes to the student's other open months by itself (see Money in advance).

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid }`.
Rejections: `validation_failed`, `forbidden`, `not_found` (unknown id, or an adjustment without a title),
`net_would_be_negative` (a discount by `invoice.adjust` on top of it).

### Monthly invoice job (server-side)

Not a command. The server creates the month's invoices on its own (hourly, and for one tenant about two seconds after a
`student.create`, a `pending_registration.convert` or a `student.patch` of a billing field or the status; `origin: "job"`,
audited `invoice.generated` with `actorType: "system"`); clients see them through the `invoices` feed. Per tenant, with
`today` = the tenant-local date (teacher `timezone`, DST-aware):

- months = the previous month, plus the current month once `day(today) >= billDay`;
- students: `status: "active"`, not deleted, join month (or the local creation date when `joinDate` is unset) on or
  before the month; tenant status (trial/suspended/...) does not matter;
- each `(studentId, month)` is created from the current billing rules exactly like `invoice.create`, except that an
  unbillable month (a monthly holiday at 0 %, or no group and no private fee) and a per-session month with no sessions get **no** invoice;
- an existing invoice (any origin, cancelled included) is never touched: a payment, attendance or `invoice.create`
  that got there first keeps its `origin`, and the job adds nothing. Reruns and concurrent runs create each invoice once.

A late joiner is caught up: on `2026-12-03` a student who joined `2026-11-20` gets a November invoice (half month by
the threshold rule) and no December one before the bill day.

Every run then spends the credit of whoever has an open month (next section), so a family that paid ahead is never asked again.

### Money in advance (server-side)

Not a command. Whatever a family pays over is the student's credit, and the server spends it on what comes next (`kind: "credit"`
events, audited `credit.spent`): after every command that may leave money over or an invoice asking for more (their `Side effect:`
lines say so) and after the monthly job.

- The student's `pending`/`partial` invoices, the oldest month first. A monthly one takes what it asks and no more.
- A per-session invoice of the student's newest month takes **all that is left** in one event: it is then `overpaid`, and the classes
  to come eat from it. So a new month adds one line to the family's list, not one for each class.
- An invoice whose credit somebody took off by hand (a `payment.reopen` that showed credit and no payment) is left alone from then on:
  the staff meant to hand the money back (`credit.refund`), or will use `credit.apply`.
- While an `overpayment` conflict of the student is open, none of his credit is spent: two people may have written the same money down,
  and then it is not there. Resolving the conflict, by itself or with a refund, spends what is left.
- The event's `clientTs` = `effectiveTs` = server now (raised to the invoice's `lastReopenTs` if that is later); `actorId` is whoever's
  command brought it, or the owner in the monthly job.

The credit balance never changes by it: what was over in one month is over, or spent, in another. A mark corrected in a month whose
money was already spent can leave the balance below zero: that is the `credit_overdrawn` conflict of `credit.refund` below.

### Repricing (side effect of billing edits)

Not a command: these edits reprice existing invoices **in the same command**. The repricing runs in its own nested
savepoint (M3): if it would be rejected (anything the engine stores as a rejection), only the repricing is rolled
back, an `invoice.refresh_skipped` audit `{ ...scope, trigger, code }` is written and **the edit still applies**
(`billing_calendar.set` then returns `refreshSkipped: true`); a transient failure makes the whole command `retry`:

| Edit | When | Invoices | `reason` |
|---|---|---|---|
| `student.patch` | `fields` has `groupId`, `discountType`, `discountValue`, `discountIsPercent`, `isPrivate`, `customMonthlyFee` or `joinDate` | the student's, month >= tenant current month | `student_changed` |
| `group.patch` | `fields` has `billingMode`, `pricePerMonth`, `pricePerSession` or `chargeAbsence` | billed to the group or of its current students, month >= current | `group_changed` |
| `profile.patch` | `fields` has `siblingDiscountPercent` or `halfMonthThreshold` | all, month >= current | `rules_changed` |
| `billing_calendar.set` | always | exactly that month, past months included (the window does not apply) | `calendar_changed` |

Per invoice, with `fresh` = the current rules for that student-month:

- **Cancelled**: only a `holiday`/`no_sessions` cancellation whose month now bills a net above `0.00` comes back
  (`pending`, new amounts; audited `invoice.uncancelled`). Others are left alone.
- **Nothing collected**: rewritten in place (`invoice.repriced`, `before`/`after`); a monthly invoice whose month
  became a **0%** holiday is cancelled with `cancelReason: "holiday"` (only at 0%: an invoice unbillable for another
  reason, e.g. no group, is left as is). Any open proposal is `superseded`.
- **Never below zero**: `net = gross - discount + adjustmentsTotal` must stay >= 0. When the new amounts would take it
  below zero with the invoice's manual adjustments (`invoice.adjust`), nothing is written in place: the invoice keeps
  its amounts and gets a proposal (as below), even if nothing is collected. A restore that would go negative is not
  done (the invoice stays cancelled). Repricing never rejects the edit that triggered it.
- **Money collected**: the billed amount stays (a per-session invoice still follows its attendance count). If the
  rules give a different net, an `invoice_adjustments` row `{ kind: "rules", status: "proposed", delta,
  proposedGross, proposedDiscount }` is raised (audited `adjustment.proposed`); a previous open proposal becomes
  `superseded` (at most one open per invoice). No proposal is raised when the open one already proposes the same
  amounts, or when the latest **dismissed** one did (a dismissal is not re-proposed). A net back at the billed amount
  supersedes the open proposal.
- **Per-session (ruling R11)**: when both the invoice and the rules are per-session, the proposal is keyed on the
  **pricing** (mode, unit price, whether absences count, and the *effective* discount: the sibling percent only for a `sibling`
  discount, value/isPercent only for a `custom` one), not on the net delta. Editing a discount field that does not apply raises
  nothing. A snapshot that differs from the rules always has
  one open proposal, even at 0 sessions (then `delta: "0.00"`, e.g. a prepaid month before any session); it is
  superseded only when the rules return to the snapshot pricing, and attendance keeps it at the current count. A
  dismissal suppresses re-proposing that same pricing (a new price is proposed again).

Clients see the outcome through the feed (`invoices`, `invoice_adjustments`).

**Accepted behaviour in 2b (ruling R14, revisit in 2c):** whether an invoice is repriced **in place** or gets a
**proposal** depends on what the server has when the edit arrives (`collected` = 0 or not). A fee change that
arrives before an offline payment reprices in place; the same change arriving after it raises a proposal. Both are
correct money (nothing lost or created; the teacher decides on proposals), but the end state of the same set of
commands can differ by arrival order. Clients must show proposals and not assume either outcome.

Every kept-amount rewrite (a per-session count change on an invoice with money on it) is audited
`invoice.repriced` with `kept: true`, `sessionCount` and `before`/`after`.

### Per-session invoices (side effect of attendance)

Not a command: `attendance.mark` and `attendance.clear` refresh the student's invoice of `monthOf(date)` **in the
same command**. Sessions = the student's `present`/`late` attendance rows in that month across **all** groups, an integer
count (homework never counts). `absent` rows count too when his group charges for absence (`pricing.absences: true` in the
snapshot; an invoice keeps to its own). Gross = `pricing.unitPrice` x sessions.

It runs only when the student bills per session now (the current pricing mode: a group with `billingMode:
"per_session"` and no private custom fee) or that month's invoice already has `mode: "per_session"`. A monthly
student's attendance never creates or touches an invoice.

- **No invoice**: created with `origin: "attendance"` (audited `invoice.created`, actor = the marking staff) once the
  month has at least one session, and only for a month inside the money window (`2020-01` .. tenant current month
  + 2); outside it, or on a clear, nothing is created (no error).
- **Current month or later**: repriced exactly as in Repricing (`reason` in audit data: `attendance`), except:
  - an **unpaid** invoice whose count drops to **0** is cancelled with `cancelReason: "no_sessions"` (audited
    `invoice.cancelled`); the next session restores it (`pending`, audited `invoice.uncancelled`);
  - an invoice **with money on it** follows the count in place (`kept`; e.g. `150.00` paid on 3 x `75.00` →
    `net 225.00`, `partial`); a prepayment is `overpaid` until the sessions catch up, in this month or in the next one (see Money
    in advance), and never a conflict;
  - a count change is not a rule change: an open proposal (from a `pricePerSession` change, say) is refreshed to
    the new count (superseded by one with the same `reason` and the new `delta`), and stays open at 0 sessions.
    For a per-session invoice whose snapshot pricing differs from the rules with no open proposal (and not
    dismissed), attendance raises it (R11). For a monthly/mode-switch invoice attendance only refreshes an open one.
- **An earlier month**: counted at the invoice's **own pricing snapshot** (never the current rules; repricing
  windows never reach the past): an unpaid one is rewritten in place at that snapshot, one with money on it follows
  the count as `kept`. Its proposals are left alone (neither raised, refreshed nor superseded; an open one keeps its
  old `delta` and is priced at the current count only when confirmed), except that a `no_sessions` cancellation
  (unpaid, count 0) supersedes them as `invoice.cancel` does. A past monthly invoice is never touched.

R10 (never lose attendance): if the refresh would be rejected (anything the engine stores as a rejection: a
`CommandRejection`, a 4xx error, or a Postgres error that maps to one), its writes are rolled back on their own, an
`invoice.refresh_skipped` audit `{ studentId, month, trigger, code }` is written in the same transaction, and the mark/clear
still applies; the invoice catches up on the next mark of that month. A transient failure (connection, serialization) makes the whole command `retry`, as usual.

### `invoice_adjustment.confirm`

Permission: `edit_invoices`

Payload (strict): `{ "id": uuid }` (an `invoice_adjustments` id). Only a `proposed` adjustment of a non-cancelled
invoice (`invoice.cancel` supersedes the invoice's open proposal): copies its proposed
pricing, `gross` and `discount` into the invoice, marks it `confirmed` and re-derives the invoice (a lower net over
what was collected becomes `overpaid` and credit). A **per-session** proposal is priced at
confirm time from the current session count (`gross = unitPrice x sessionCount`, `sessionCount` written with it), so
the invoice never holds a gross that disagrees with its count. Audited `adjustment.confirmed` (`before`/`after`,
`proposedGross`, `appliedGross`, `sessionCount`).

Side effect: money the student has over goes to the invoice by itself (see Money in advance).

Result: `applied`, `entityId` = the adjustment id, `data: { invoiceId, status, collected, remaining, overpaid }`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `adjustment_not_open` (confirmed, dismissed or superseded,
or its invoice is cancelled), `net_would_be_negative` (proposed gross − discount, per-session as priced at confirm time, + the invoice's `adjustmentsTotal`
would be below zero: adjust the invoice first, or dismiss).

### `invoice_adjustment.dismiss`

Permission: `edit_invoices`

Payload (strict): `{ "id": uuid }`. Marks a `proposed` adjustment `dismissed`; the invoice is unchanged and the same
proposed amounts are never proposed again. Audited `adjustment.dismissed`.

Result: `applied`, `entityId` = the adjustment id, `data: { invoiceId, status, collected, remaining, overpaid }`.
Rejections: `validation_failed`, `forbidden`, `not_found`, `adjustment_not_open`.

### `credit.apply`

Permission: `edit_invoices`

Payload (strict): `studentId` (uuid), `month` (`YYYY-MM`, same range as `payment.record`), `amount` (money string,
> 0, at most `1000000.00`). The server spends credit by itself (see Money in advance); this is for a month whose credit was taken off
by hand, or one that has no invoice yet.

Ensures the `(studentId, month)` invoice (`origin: "manual"` if created; an unbillable month is `not_billable`),
then appends one `payment_events` row with `kind: "credit"`, `id` = the commandId, `effectiveTs` as for
`payment.record`. A credit event counts toward its invoice exactly like a payment (a later reopen voids it) and,
while counted, is subtracted from the student's credit. The invoice is re-derived and audited `credit.applied`
(`creditEventId`, `amount`, `balanceBefore`/`balanceAfter`, `counted`, invoice `before`/`after`).

Like a payment it is ordered by its (clamped) `clientTs` (M1): a credit.apply whose `effectiveTs` is **before the
invoice's `lastReopenTs`** (e.g. queued offline before a reopen another device sent first) is stored but voided at
once: it spends no credit and pays nothing, and since a credit is never a `voided_payment` the balance simply keeps
it. The result says so with **`counted: false`** (M2); the device should tell the user and may apply it again.

Result: `applied`, `entityId` = the invoice id, `data: { status, collected, remaining, overpaid, counted }`.
Rejections: `validation_failed`, `forbidden`, `not_found` (student), `not_billable`, `insufficient_credit` (`amount`
is above the student's credit balance), `exceeds_remaining` (`amount` is above the invoice's `remaining`; a cancelled
invoice has none), `already_exists`.

### `credit.refund`

Permission: `edit_invoices`

Payload (strict): `studentId` (uuid), `amount` (money string, > 0, at most `1000000.00`), optional `note` (string,
trimmed, max 500; empty = none). Cash handed back to the family: appends a student-level `kind: "refund"` event (`invoiceId` and `month`
null, `id` = commandId) and re-derives the credit balance. Audited `credit.refunded` (entity `student`). The student's open
`overpayment` conflicts that `amount` covers, or all of them when nothing is left, are `acknowledged` with it.

    balance = Σ invoices.overpaid − Σ counted credit events − Σ refunds

A negative balance (credit spent, then its source payment reopened) opens the student's `credit_overdrawn`
conflict for the deficit.

Side effect: with no such conflict left, the rest of his credit goes to his open months by itself (see Money in advance).

Result: `applied`, `entityId` = the student id, `data: { balance }`.
Rejections: `validation_failed`, `forbidden`, `not_found` (student), `insufficient_credit` (`amount` above the
balance), `already_exists`.

### `money_conflict.resolve`

Permission: `edit_invoices`

Payload (strict): `id` (uuid, a `money_conflicts` id), `action` (`acknowledge` | `restore_payment`).

All conflict kinds are derived state (recomputed from the events). Resolving one sets `status: "resolved"`,
`resolution` (`acknowledged` / `payment_restored` / `cleared`), `resolvedBy`, `resolvedAt`. Audited
`money_conflict.resolved` (`amount`, `eventIds`, `restoredAmount`, `restoredPaymentEventIds` and the invoice
`before`/`after` `{gross, discount, net, collected, status}`; equal for an acknowledgement, null for
`credit_overdrawn`).

**`overpayment` / `credit_overdrawn`** (amount kinds, R9): `acknowledge` stores **`acknowledgedAmount`** = the
conflict's amount. Afterwards, while no conflict of that kind is open for the same invoice (student for
`credit_overdrawn`), a derived amount up to `acknowledgedAmount` stays resolved; a smaller amount lowers it (money
that vanishes and comes back is flagged again); growth beyond it sets the old row's `acknowledgedAmount` to `0.00`
and opens a **new** conflict for the full derived amount. `restore_payment` on them is `validation_failed`.

**`voided_payment`** (per event, R13; `acknowledgedAmount` stays null). The events acted on are the conflict's
`eventIds` that still qualify (voided, not seen, not restored, not acknowledged: re-derived at that moment). If none
do, the conflict is resolved `cleared` and nothing is written.

- `acknowledge` stores **`acknowledgedEventIds`** = those ids. "Acknowledged" means **accepted as lost or settled
  outside the system** (e.g. the cash was recorded again by hand): those events are never flagged again and can no
  longer be restored. A later newly voided event opens a new conflict holding **only that event**.
- `restore_payment` appends **one restore event per event**, never editing the voided one (payment events are
  append-only): `kind: "payment"`, **`method: "restore"`** (clients never send it; it marks re-added cash, not new
  cash), **`restoresEventId`** = the voided event, `amount` = exactly that event's amount, **`id` = uuid v5 of
  `<commandId>|<eventId>`** (namespace `MONEY_ID_NAMESPACE`, see Ids), `clientTs` = `effectiveTs` = **server now**
  (raised to the invoice's `lastReopenTs` if that is later, so it always counts; the only server-stamped money
  event), `note: "restored <conflict id>"`. The database allows one restore per event (unique `restoresEventId`), so
  a replay, a retry or a second conflict can never restore the same event twice. Voided credit is never in a
  conflict, so it is never turned into cash. A restore that a later reopen voids without seeing it becomes its own
  `voided_payment` event and can be restored once in turn.

Side effect: what a restored payment leaves over, or an `overpayment` that is acknowledged, goes to the student's other open months by
itself (see Money in advance).

Result: `applied`, `entityId` = the conflict id, `data: { status: "resolved", resolution, invoiceId (null for
credit_overdrawn), restoredPaymentEventIds (the appended restore event ids; empty unless restore_payment) }`.
Rejections: `validation_failed` (bad action, or `restore_payment` on a kind other than `voided_payment`),
`forbidden`, `not_found` (unknown or another tenant's conflict), `conflict_not_open` (already resolved).

### `billing_calendar.set`

Permission: `manage_settings`

Payload (strict): `month` (`YYYY-MM`, same range as `payment.record`), `percent` (JSON integer 0..100). `100` (a full
month) deletes the month's row (feed `op: "delete"`); anything else upserts the row with `id = calendarRowId(month)`.
A monthly fee is billed at `percent`, rounded half-up to a whole pound; `0` is a holiday (not billable). Then that
month's invoices are repriced (see Repricing). Audited `billing_calendar.changed` (`before`/`after` percent) when the
percent changes.

Side effect: a month that asks for less leaves money over, and it goes to the open months by itself (see Money in advance).

Result: `applied`, `entityId` = `calendarRowId(month)`, `data: { percent, repriced, proposed, cancelled, restored,
refreshSkipped }` (invoice counts; `refreshSkipped: true` when the month's repricing was rejected and rolled back,
see Repricing; the counts are then 0).
Rejections: `validation_failed`, `forbidden`.

### `expense.save`

Permission: `view_reports`

Payload (strict): `id` (uuid, made on the device), `date` (at most 31 days ahead), `category` (`rent`/`staff`/`printing`/`transport`/
`other`), `amount` (money string, more than zero, at most `1000000.00`), optional `note` (string or null, trimmed, max 200). Writes the
whole expense, new or corrected; the last arrival wins. It touches no invoice and no family sees it. Audited `expense.saved`
(`before`, `after`).

Result: `applied`, `entityId` = `id`.
Rejections: `validation_failed`, `forbidden`, `already_exists` (the id belongs to somebody else).

### `expense.delete`

Permission: `view_reports`

Payload (strict): `id`. Deletes it (`op:"delete"` in the feed); one that is not there is `applied`. Audited `expense.deleted`.

Result: `applied`, `entityId` = `id`.
Rejections: `validation_failed`, `forbidden`.

## Money

Phase 2b: invoices, payments, student credit, repricing proposals, the billing calendar and conflicts. Command
details are under "Commands"; this section holds the rules that span them.

### Ids

- Invoice id = uuid v5 of `invoice|<studentId lowercase>|<YYYY-MM>`; billing calendar row id = uuid v5 of
  `billing_calendar|<YYYY-MM>`. Both use the namespace `MONEY_ID_NAMESPACE = 3c9a5e0f-8d27-4b6e-a1f4-52e07b9d6c13`
  (use verbatim in Dart). Reference: `invoiceId` / `calendarRowId` in `apps/api/src/money/money-ids.ts`. A device that
  creates an invoice offline and the server job converge on the same id.
- A payment event's id is the `commandId` of the command that created it, so replays never add a second event. A
  restore event's id is uuid v5 of `<commandId>|<restored event id>` (both lowercase) with the same namespace
  (`restoreEventId` in `money-ids.ts`).

### Ordering and `clientTs`

Money is the one place the device clock matters. `payment.record`, `credit.apply`, `credit.refund` and
`payment.reopen` order by `effectiveTs = least(clientTs, server now + 5 minutes)`: a clock running ahead cannot place
an event in the future beyond five minutes. A reopen is also raised to 1 ms after the newest event it saw, derived
from the event set (a clock running behind still voids what it saw; see `payment.reopen`). Restore events (`money_conflict.resolve`) are the exception: they are
server-stamped (server now, or the latest reopen if later). A reopen at `R` voids the invoice's payment and credit events with `effectiveTs < R`; events
at or after `R` count; only the latest reopen matters. Payments among themselves are sums and commute, so the
invoice state is a pure function of its event set, whatever the arrival order.

### Deriving state on the device

The `invoices` row already carries the derived money (`collected`, `overpaid`, `remaining`, `status`); never
recompute it from events. Two things are derived locally:

- **`counted`** (per `payment_events` row, for display): a `payment`/`credit` event counts iff the invoice's
  `lastReopenTs` is null or `effectiveTs >= lastReopenTs`. `reopen` and `refund` events are never summed.
- **`overdue`** (per invoice): never stored and never in the feed, because a time-based flip would produce no feed
  entry. An invoice is overdue iff `status` is `pending` or `partial` and tenant-local today
  `> dueOn + billing.graceDays` (`graceDays` from `teacher_profiles`). `dueOn` is on the row: the last day of the month, or for a
  monthly invoice of a teacher whose `billDay` is 15 or less, that day of the month (the student's `joinDate` when later). Cancelled
  and paid invoices are never overdue. The server derives it the same way for `GET /reports/money`.

### Rules every client must follow

- **A payment is always a delta**: send the amount just collected, never a running total or "new collected". Two
  devices collecting offline then both count. To correct a mistake use `payment.reopen`, not a smaller payment.
- **`seenEventIds`** on `payment.reopen` lists every counted payment/credit event the device displayed for that
  invoice when the user pressed reopen, **including its own unsent outbox payments**; `seenCollected` is the
  `collected` it displayed (audit only). Details: `payment.reopen`. Cash recorded by any device that this reopen voids
  without having listed it, and late payments older than the reopen, become the invoice's `voided_payment` conflict
  (per event, `eventIds`); the teacher acknowledges (accepted as lost / settled outside) or restores it
  (`money_conflict.resolve`). Never send a reopen whose `seenEventIds` you cannot build: an empty list flags
  everything it voids.
- **One command carries at most `1000000.00`** (`payment.record`, `credit.apply`, `credit.refund`, `invoice.add_extra`, `|delta|`
  of `invoice.adjust`); above that is `validation_failed`.
- **Never refuse money**: a payment is accepted for a cancelled, holiday, unbillable or soft-deleted-student
  invoice, and whatever the tenant's status (`trial`/`past_due`/`suspended`) or plan limits. The excess becomes
  student credit, and an `overpayment` conflict when two people may have collected the same month. A client must never block or drop
  a queued payment locally.
- Credit pays for what comes next by itself (see Money in advance); it is returned (`credit.refund`), or put on a month it was taken
  off (`credit.apply`), only by explicit command. Check `counted` in the
  `credit.apply` result: `false` means it landed before a reopen and spent nothing. A reopen may take the
  balance negative, which raises a `credit_overdrawn` conflict instead of refusing the reopen.
- Paid invoices keep their pricing snapshot; fee/discount changes on them arrive as `invoice_adjustments` with
  `status: "proposed"` for the teacher to confirm or dismiss.

### Rejection codes added by money

`not_billable` (nothing can be billed for that student/month), `invoice_has_payments` (cancel while cash is
collected), `adjustment_not_open` (confirm/dismiss a decided or superseded proposal), `insufficient_credit`,
`exceeds_remaining` (`credit.apply` above the invoice's remaining), `conflict_not_open`, `net_would_be_negative`
(`invoice_adjustment.confirm` / `invoice.adjust` / `invoice.remove_extra` would take the net below zero), `invoice_cancelled`
(`invoice.add_extra` on an invoice cancelled by hand).

Permissions note: a role that has `edit_invoices` (reopen, resolve conflicts) also needs `view_payments` to see the
`payment_events` and `money_conflicts` it acts on (and to build `seenEventIds`). The built-in preset that includes
`edit_invoices` (`cashier`; the `assistant` only looks at money) includes `view_payments`; custom permission sets should
be granted both. Money commands are never rejected for tenant status or plan.

### Server-side behaviour

Invoices are also created by the monthly job (see "Monthly invoice job") and repriced by billing edits and
attendance (see "Repricing" and "Per-session invoices"); all of it reaches devices through the feed.

### Month report: GET /reports/money?month=YYYY-MM

Permission: `view_reports`. REST read (not a command, not in the feed) for the teacher home screen. `month` may be
any `YYYY-MM` with a year 1900..2999 (it is **not** limited to the money-command range `2020-01` .. current + 2; a
month without invoices reports zeros); a malformed month or a year outside 1900..2999 is `400 validation_failed`.
For what was voided or seen by reopens, read the `payment_events` feed (`seenEventIds`, `seenCollected`) and the
`money_conflicts` feed (`eventIds`); the report only sums invoices.

```json
{ "month": "2026-11", "expected": "600.00", "collected": "350.00", "outstanding": "250.00",
  "overdueOutstanding": "100.00", "creditTotal": "50.00",
  "counts": { "invoices": 4, "paid": 1, "partial": 1, "pending": 1, "overdue": 1, "cancelled": 1 } }
```

All money values are strings. Over the month's non-cancelled invoices: `expected` = Σ `net`; `collected` =
Σ `min(collected, net)` (overpayment is credit, not month collection); `outstanding` = Σ `max(0, net − collected)`;
so `expected = collected + outstanding` always. `overdueOutstanding` is `outstanding` restricted to overdue
invoices. `creditTotal` = Σ positive student credit balances of the whole tenant (not month-specific). `counts`:
`invoices` = non-cancelled; `paid`, `partial`, `pending` and `overdue` partition them (an overdue invoice counts only
as `overdue`); `cancelled` is counted separately.

## Exams

### Overview

- **Ids.** Exam questions and results use natural-key uuid v5 ids under the namespace
  `a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54` (see "Natural-key ids"): `examQuestionId(examId, bankQuestionId)` =
  `uuidV5("exam_question|<examId lc>|<bankQuestionId lc>")`, `examResultId(examId, studentId)` =
  `uuidV5("exam_result|<examId lc>|<studentId lc>")`. A submission id and an essay-grade event id are the `commandId`
  of the command that created them.
- **Where things live.** The question bank (`question_bank`, `create_exams` only), exams (`exams`) and results
  (`exam_results`) are feed entities. An exam's frozen questions are **never** in the feed: devices fetch them as
  content-addressed JSON files (see "Exam question files"); the `exams` row carries only `questionsHash`/`essaysHash`,
  and a device refetches a file exactly when that hash changes.
- **Never refuse student work.** `exam_result.submit` and `essay.grade` apply for any tenant status (suspended
  included), any exam status (draft, locked or deleted included) and a student outside the exam's group and
  participants (flagged `offRoster: true`). They are rejected only for an unknown or other-tenant exam or student
  (`not_found`), a schema failure or a missing permission. This is the exam twin of "never refuse money".
- **Families** read results only through the family API (`docs/FAMILY_API.md`, `GET /family/exams`), and only results
  with `familyVisible: true` (see "Results").

### Per-student question set

Each student's questions are a deterministic function of the exam settings, the frozen questions, the student id and
the `attempt`, so the LAN server, the student's device and the API compute the same set offline. Reference:
`studentQuestionSet` in `apps/api/src/exams/question-set.ts`; portable vectors (21 cases, `algorithmVersion: 1`):
**`apps/api/src/exams/question-set.vectors.json`**. A port must reproduce every vector exactly.

- Lowercase every uuid input first (exam, student, question ids, `smartStudents[].studentId`, `bonusStudentIds`).
- **Printed models.** An exam that is photocopied has a few models (أ, ب, ج, د) instead of one paper for each student.
  Model `n` (from 1) is the set of a student who does not exist: `studentQuestionSet(settings, questions,
  paperModelSeed(examId, n), 0)`, where `paperModelSeed` = `H("paper-model", examId, n)` cut to 32 hex digits and
  written as a uuid (vectors: `paperModelSeeds` in the same file). Only for an exam where every student gets the same
  questions (`sameQuestionsForAll`): a model changes the order, never the questions.
- `H(parts…)` = lowercase hex SHA-256 of the UTF-8 parts joined by `|`. `seedKey` = `studentId` for attempt 0, else
  `studentId#<attempt>`. Sorting by key = ascending `H(<purpose>, examId, seedKey, questionId)`, compared by code
  unit; "by position" = `position`, then id.
- Auto-graded (non-bonus MCQ/numeric) questions: with `questionsPerStudent` `n` below their count, take the first `n`
  by `H("subset", …)`; a smart student first takes `hardCount` hard questions (`hardCount` null or 0 means
  `floor(n / 5)`), capped at `n`; every student fills the rest from the non-hard questions (key order), then from the
  remaining hard ones. Without a limit every auto-graded question is taken. Ordered by
  `H("order", …)` when `shuffleQuestions`, else by position.
- Essays come last: the first `essaysPerStudent` by `H("essays", …)` (all of them by position when not limited and
  not shuffled). Bonus questions go to everyone when `bonusStudentIds` is empty, else only to the listed students.
- `optionOrder` (only with `shuffleOptions`): for each shown MCQ without `optionsInImage`, option indexes sorted by
  `H("options", examId, seedKey, questionId, "<i>")`. Options inside an image are never shuffled.
- `modelNumber` = `100 + parseInt(H("model", examId, studentId)[0..8], 16) % 900` (printed on paper; ignores the
  attempt).

### Submissions, attempts and revisions

- The LAN exam server stamps `revision`, never the API: it is the only clock that knows snapshot order. It starts at
  0 for a student's first snapshot of an attempt and adds 1 per later snapshot of that student. A retake is a new
  `attempt` (a new question set) and starts again at revision 0.
- Every distinct payload is stored append-only under its command id. The winner is the max of (online over paper,
  `attempt`, `revision`, payload hash), so a stale snapshot never regresses a result in any arrival order.
- **Draft try-outs:** each submission records the exam's status when it was received. Submissions received while the
  exam was `draft` count only while the exam is still `draft`; once it leaves `draft` they are ignored (a result
  with nothing else reads empty: `status: null`, zero marks), so a teacher testing a draft on a real student's
  device never pollutes the real run, whatever its revision.
- **Duplicate:** the same payload resent under another command id is `applied` with `data: { "duplicate": true }`, adds
  no feed entry and changes nothing. Two **different** payloads with the same `attempt` and `revision` are both
  stored; the larger payload hash wins and an `exam_result.divergent_submission` audit is written.
- **Paper:** `exam_result.record_paper` never overwrites an online result (`result_is_online`); an online submit
  always beats a paper entry. Among paper entries the last arrival wins.
- **Essay grades** are a ledger too: per (result, question) the grade with the latest
  `least(clientTs, server now + 5 minutes)` wins (an equal time: the larger event id), the same clamp as money.
- **Approval** (`exam_result.approve`, `create_exams`) is bound to the winning submission; a newer winning submission
  returns the result to `essayState: "pending"` (hidden from families) until approved again.
- **Regrade** (`exam.regrade`) fixes a key or cancels/restores a question, re-derives every result and re-ranks in one
  command, with one `exam.regraded` audit.

### LAN proof

The LAN server proves it belongs to the tenant with `hex(HMAC-SHA256(secret, "mudarris-exam|v<version>|<nonce>"))`
(see "LAN exam secret"); a rotated-out secret stays valid for a 24 h grace window. It is an app proof, not
authentication.

### Signed URLs

| Use | Method | TTL | Limits and headers |
|---|---|---|---|
| Question/essay files, question images, staff answer-photo reads | GET | 300 s | fetch right away |
| Bank images, answer photos (upload) | PUT | 600 s | `image/jpeg`, `image/png` or `image/webp`; bank image ≤ 2 097 152 bytes, answer photo ≤ 5 242 880 bytes; `Content-Type` and `Content-Length` are signed: send exactly the returned `headers` with a body of exactly `bytes` |
| Answer photos in family bodies | GET | until the end of the current UTC hour + 300 s | signed at the start of the hour so the URL (and the family ETag) is stable within the hour; a URL already handed out stays valid up to 1 h + 300 s after the result stops being family-visible |

### Results summary

`GET /exams/:id/results/summary` (permission `view_results`) → `200`:

```json
{ "examId": "<uuid>", "participants": 4, "absent": 1, "inProgress": 0, "submitted": 3, "timedOut": 0, "blocked": 1,
  "pendingEssays": 0, "average": "80.00", "highest": "90.00", "lowest": "70.00",
  "ranking": [ { "studentId": "<uuid>", "rank": 1, "effectiveScore": "9.00", "totalMarks": "10.00",
                 "percentage": "90.00", "status": "submitted", "essayState": "none", "offRoster": false } ] }
```

- `participants` = the exam's `participantStudentIds` or, when that is empty, the group's active non-deleted
  students; `absent` = participants with no result.
- The status counts, `pendingEssays` (`essayState: "pending"`) and `ranking` cover **every** result, off-roster ones
  included (`offRoster` is the stored flag).
- `average`, `highest`, `lowest` are percentages over the rankable results (status `submitted`/`timed_out`, no essay
  pending); `null` when there are none. `average` is rounded half-up at 0.01 on hundredths.
- `ranking` is sorted by `rank` (nulls last), then `studentId`.
- An unknown or other-tenant exam (or a malformed id) is `404 not_found`, identical in every case.

### Rejection codes added by exams

`exam_locked` (question set or selection settings changed after the exam left `draft`/`ready`),
`invalid_transition` (`exam.set_status` move not allowed), `result_not_found` (no result for that exam and student),
`not_an_essay`, `marks_exceed_question` (`essay.grade`), `result_is_online`, `typed_score_with_essays`,
`marks_exceed_exam` (`exam_result.record_paper`). A deleted exam is the generic `entity_deleted` in `exam.patch`,
`exam.set_questions`, `exam.set_status` and `exam.regrade`. `exam.regrade` uses only the generic codes (`validation_failed` for a key that does not
fit the question type). `exam_result.approve` reports `essays_ungraded` and
`result_not_found` per student in `data.skipped`, not as a rejection.

### Results

An `exam_results` row is a server-derived cache: devices never write it directly. Every grade field is
re-derived from the result's stored submissions, the exam's frozen questions, the essay grades and the manual bonus,
so the same inputs give the same row in any arrival order, and a re-derivation that changes nothing adds no feed
entry.

- `essayState`: `none` when the student's set has no (non-cancelled) essay; `approved` when the result was approved
  for the current winning submission and every (non-cancelled) essay is graded; else `pending`.
- `familyVisible` = status `submitted`/`timed_out`, `essayState` not `pending`, the exam `finished`, and
  `totalMarks` > 0. An early finisher's result stays hidden while the exam runs (classmates must not learn the
  answers from a family), and a teacher trying a draft exam on a real student's device never publishes to the
  family. The same rule is re-applied when the exam's status changes or it is deleted: `finished → running` hides
  the results again. `familyVisibleAt` is the first time it became visible and is kept afterwards.
- **Per-answer correctness is redacted in the feed until the exam is `finished`:** while the exam is in any other
  status, every non-essay answer in `exam_results.answers` carries `isCorrect: null`, `awardedMarks: null` and
  `numericMarkedCorrect: null` (graders hold `view_results` during a run). Essay grades and every total (`score`,
  `autoScore`, `percentage`, `rank`, …) are unchanged. Moving into or out of `finished` re-sends every result.
- Families only ever see `familyVisible` results (and their answer photos); a result with essays therefore reaches
  the family only after `exam_result.approve`.
- When a family-visible result's grade changes, an `exam_result.grade_changed` audit records `reason`, before/after
  (`score`, `bonus`, `effectiveScore`, `totalMarks`, `percentage`, `essayState`; no `rank`, which is re-ranked after
  the audit) and `familyVisible` (the after-state; notify a family only when it is `true`).

### Exam question files

Exam questions (content and answer keys) are **never** in the change feed. Devices fetch them as JSON files through
short-lived signed URLs. Files are content-addressed: the object key is
`t/<tenantId>/exams/<examId>/questions-<sha256>.json` (or `essays-<sha256>.json`), so the same content always has
the same key; a device can cache a file by its hash and refetch only when the feed's `questionsHash`/`essaysHash`
changes.

File body (canonical JSON, keys sorted):

```json
{ "examId": "<uuid>", "set": "questions", "hash": "<sha256 hex>",
  "questions": [ { "id": "<examQuestionId>", "position": 0, "type": "mcq", "isBonus": false, "marks": "1.00",
                   "difficulty": "easy", "text": "...", "textAr": null, "imageId": null, "optionCount": 4,
                   "options": ["..."], "optionsAr": null, "optionsInImage": false, "explanation": null,
                   "explanationImageId": null, "correctOptions": [1], "acceptedAnswers": null, "cancelled": false } ] }
```

`hash` = sha256 hex of the canonical JSON of the file **without** `hash` (`{examId, set, questions}`) and equals the
exam's `questionsHash`/`essaysHash`. The `essays` file keeps only `type: "essay"` questions and has no
`correctOptions`/`acceptedAnswers` keys. Questions are in `position` order.

| Route | Permission | Response |
|---|---|---|
| `GET /exams/:id/questions-url` | any of `run_exams`, `create_exams` | `200 { "url", "expiresAt", "hash", "bytes" }` |
| `GET /exams/:id/essays-url` | any of `grade_exams`, `run_exams`, `create_exams`; with `grade_exams` alone only once the exam is `finished` (else `403 forbidden`) | same |
| `POST /exams/:id/image-urls?set=questions\|essays` body `{ "imageIds": [uuid, …] }` (1..300) | as the matching file route | `200 { "items": [ { "imageId", "url", "expiresAt" } ], "unknown": [uuid, …] }` |

- The URL is a signed GET valid for **300 s**; fetch it right away. `bytes` is the file size.
- `image-urls` signs only image ids (question or explanation images) referenced by that set's file; any other
  requested id is listed in `unknown`.
- An unknown, other-tenant or deleted exam, and an exam with no questions (or no essays, for `essays`), is
  `404 not_found` (identical for every case).
- `500 exam_file_out_of_date` means the stored hash no longer matches the frozen questions (a server bug: every
  write to an exam's questions, including `exam.regrade`, rebuilds the hashes). The server logs
  `exam_file_out_of_date examId=… set=…`; retry later.

### Answer photos

Photos of a student's answers live at `t/<tenantId>/exams/<examId>/answers/<studentId>/<photoId>` and are reached
only through signed URLs. A device uploads the photo, then lists its id in that answer's `photoIds` on
`exam_result.submit`.

| Route | Permission | Response |
|---|---|---|
| `POST /exams/:id/answer-photos/upload-urls` body `{ "photos": [ { "studentId", "photoId", "contentType", "bytes" } ] }` (1..50) | any of `run_exams`, `grade_exams` | `200 { "items": [ { "studentId", "photoId", "url", "expiresAt", "headers" } ] }` |
| `POST /exams/:id/answer-photos/read-urls` body `{ "items": [ { "studentId", "photoId" } ] }` (1..200) | any of `grade_exams`, `view_results` | `200 { "items": [ { "studentId", "photoId", "url", "expiresAt" } ], "unknown": [ { "studentId", "photoId" } ] }` |

- Upload: `contentType` is `image/jpeg`, `image/png` or `image/webp`; `bytes` is 1..5242880. Anything else is
  `400 validation_failed`. The signed PUT (valid **600 s**) signs `Content-Type` and `Content-Length`: send exactly the
  returned `headers`.
- Read: URLs (signed GET, **300 s**) only for photo ids present in that student's result `answers[].photoIds`; any
  other requested pair is listed in `unknown`.
- An unknown or other-tenant exam, or (upload) student, is `404 not_found`, identical either way. Soft-deleted exams
  and students are accepted.

### LAN exam secret

Each tenant has a rotatable HMAC secret that the teacher's LAN exam server uses to prove to student devices that
it belongs to the tenant. It is not in the change feed (table `exam_lan_secrets`, stored AES-256-GCM encrypted).

| Route | Permission | Response |
|---|---|---|
| `GET /exams/lan-secret` | `run_exams` | `200 { "current": { "version", "secret" }, "previous": { "version", "secret", "validUntil" } \| null }` |
| `POST /exams/lan-secret/rotate` | `manage_settings` | `200`, same shape (after rotation); without `run_exams` (and not the owner) the `secret` keys are omitted: `{ "current": { "version" }, "previous": { "version", "validUntil" } \| null }` |

- `secret` is 32 random bytes as base64url (43 chars, no padding). Version 1 is created on the first `GET`.
- Student devices never see the secret: `GET /family/exam-lan/credentials` (`docs/FAMILY_API.md`) returns per-student tickets derived from it (`mudarris-exam-login|v<version>|<studentId>`) and pre-signed challenges.
- Rotation retires the current version and creates `version + 1` atomically; concurrent rotations serialise
  (2, then 3). It writes an `exam_lan_secret.rotated` audit `{fromVersion, toVersion}` (never the secret).
- `previous` is the latest rotated-out version while `now < validUntil` (rotation time + **24 h**), else `null`. During
  that window the LAN server should accept proofs from either version.
- Both responses carry `Cache-Control: no-store`; devices keep the secret only in secure storage.
- Least privilege: only `run_exams` holders (and the owner) ever receive a secret. A settings manager without
  `run_exams` rotates blind; the teacher app then re-reads it with `GET /exams/lan-secret`.
- Proof: `hex(HMAC-SHA256(key, "mudarris-exam|v<version>|<nonce>"))`, lowercase hex, where `key` is the **32 decoded
  bytes** (not the base64url text). The API never verifies proofs; the LAN server does. Test vector: secret
  `AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8` (bytes 0..31), version `1`, nonce `n-123` →
  `4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e` (reference: `src/exams/lan-proof.ts`).

## Change feed

`GET /sync/changes?after=<seq>&limit=<n>`

- `after`: non-negative integer, default `0`. `limit`: 1 to 1000, default 500. Bad values are `400 validation_failed`.
- Response:

  ```json
  { "changes": [ { "seq": 17, "entity": "students", "id": "<uuid>", "op": "upsert", "data": { } },
                 { "seq": 18, "entity": "attendance", "id": "<uuid>", "op": "delete", "data": null } ],
    "next": 18, "hasMore": false, "permsKey": "a1b2c3d4e5f60718" }
  ```

- The feed is **compacted**: one entry per entity, at that entity's latest `seq`. Entries are ordered by `seq`.
  `seq` is a per-tenant, gapless, commit-ordered JSON number; the cursor is always a server seq, never a clock.
  A feed read from `0` is the device's initial load.
- An entity's `id` never changes (the database refuses it), so `(entity, id)` is a stable local key.
- `op:"upsert"`: `data` is the full current view (camelCase), replace your local row. `op:"delete"`: `data` is
  `null`; remove the local row. Tombstones are kept indefinitely. Soft-deleted entities (groups, students) arrive
  as upserts carrying their deleted marker.
- `next`/`hasMore`: when `hasMore` is true, `next` is the last returned `seq`; request again with `after=next`.
  When false, `next` is the tenant head (use it as the cursor even if `changes` is empty or entities were
  filtered out). Store the cursor **after** applying the page to local storage, atomically with it.
- Only entities the user may view are returned (see table). Hence `permsKey`.
- `permsKey`: opaque string identifying the user's role and permission set. Store it next to the cursor. **If
  the returned `permsKey` differs from the stored one, reset the cursor to `0` and re-pull**, dropping local data
  of entities that are no longer visible, so a user whose permissions changed gets a consistent view.
- `409 cursor_ahead`: `after` is greater than the server head (device restored from another server, or the
  database was reset). **Reset the cursor to `0`** and re-pull from scratch (discard local synced data).
- Pull when: the app starts, after a command batch, on a WebSocket `hello`/`changes` frame with `seq` greater than
  your cursor, and periodically as a fallback (a lost nudge only delays; the feed is authoritative).

## Feed entities

Entity names are table names. "View permission": the permission the user needs to receive the entity (`any staff`
= every authenticated staff user; the owner always receives everything).

| Entity | View permission | Id column | Key fields in `data` |
|---|---|---|---|
| `students` | `view_students` | `id` | `id`, `name`, `cardCode`, `phone`, `parentName`, `parentPhone`, `groupId`, `discountType`, `discountValue` (money string), `discountIsPercent`, `exemptionReason`, `familyId`, `isPrivate`, `customMonthlyFee` (money string or null), `privateSchedule`, `status`, `notes`, `joinDate`, `deletedAt` (ISO or null), `overLimitAt` (ISO or null: created or re-activated past the plan limit, never cleared), `updatedAt` |
| `groups` | `view_groups` | `id` | `id`, `name`, `subject`, `stage`, `gradeYear`, `schedule`, `maxStudents` (null: no limit), `billingMode`, `pricePerMonth`, `pricePerSession` (money strings), `sessionsPerPayment`, `chargeAbsence`, `isOnline`, `color`, `sortOrder`, `status` (includes `deleted`) |
| `lessons` | `view_exams` | `id` | `id`, `subject`, `stage`, `gradeYear`, `term`, `name`, `sortOrder` |
| `question_bank` | `create_exams` | `id` | `id`, `subject`, `stage`, `gradeYear`, `term`, `lessonId`, `type`, `text`, `textAr`, `imageId`, `optionCount`, `options`, `optionsAr`, `optionsInImage`, `correctOptions`, `acceptedAnswers` (the answer key: only `create_exams` holders receive this entity), `explanation`, `explanationImageId`, `difficulty`, `tags`, `defaultMarks` (marks string), `timesUsed`, `deletedAt` (ISO or null), `updatedAt` |
| `exams` | `view_exams` | `id` | `id`, `groupId`, `kind`, `title`, `subject`, `term`, `examDate`, `durationMinutes`, `shuffleQuestions`, `shuffleOptions`, `allowBack`, `questionsPerStudent`, `essaysPerStudent`, `participantStudentIds`, `smartStudents`, `bonusStudentIds`, `showWrongAnswersStudentIds`, `essayGraders`, `status` (`draft`/`ready`/`running`/`paused`/`finished`/`deleted`), `questionsHash`, `essaysHash` (sha256 hex or null; see "Exam question files"), `questionCount`, `essayCount`, `bonusCount`, `marksPool` (marks string), `paperTotal` (marks string or null: the typed total of a paper exam without questions), `createdAt`, `updatedAt`. Never question content or answer keys |
| `exam_results` | `view_results` | natural-key id (`examResultId`) | `id`, `examId`, `studentId`, the winning submission's `source` (`online`/`paper`), `attempt`, `revision`, `status` (`in_progress`/`submitted`/`timed_out`/`blocked`), `answers` (in `questionId` order, each answer as sent plus `isCorrect`, `awardedMarks` (marks string), `feedback`, `gradedBy`, `gradedAt`; null for an answer outside the student's set; for a non-essay answer `isCorrect`, `awardedMarks` and `numericMarkedCorrect` are null until the exam is `finished`), `unknownAnswerIds`, `startedAt`, `submittedAt`, `timeTakenSeconds`, `blockedReason`, `tabSwitches`, `tabSwitchCount`, `paperModel` (the printed model a paper was entered for, from 1, or null), `offRoster`, `totalMarks`, `autoScore`, `essayScore`, `score`, `bonusEarned`, `manualBonus`, `bonus`, `effectiveScore` (marks strings; `effectiveScore` = score + bonus capped to 0..totalMarks), `percentage` (string `0.00`..`100.00`), `rank` (int or null), `essayState` (`none`/`pending`/`approved`), `essaysTotal`, `essaysGraded`, `approvedBy`, `approvedAt`, `familyVisible`, `familyVisibleAt` (first time visible), `updatedAt`. Never answer keys |
| `teacher_profiles` | any staff | tenant id | `id`, `displayName`, `honorific`, `gender`, `subjects`, `gradesTaught`, `timezone`, `currency`, `contactPhone`, `payWallet`, `payInstapay` (strings or null), `slogan`, `bio`, `registrationOpen`, `accent`, `pageShowSchedule`, `logoVersion`, `coverVersion` (16 lowercase hex, the `v` of the public media URL, or null when unset), `dailySummaryEnabled`, `dailySummaryHour`, `quietHoursStart`, `quietHoursEnd` (int or null), `feeReminders`, `billing` { `mode`, `billDay`, `halfMonthThreshold`, `graceDays`, `siblingDiscountPercent` (decimal string, 2 places), `exemptionReasons` }, plus `id` (= the tenant id, same as the entry's `id`) |
| `teacher_links` | any staff | `id` | `id`, `platform`, `url`, `sortOrder` |
| `attendance` | `view_attendance` | natural-key id | `id`, `studentId`, `groupId`, `date`, `status`, `notes`, `markedBy` |
| `homework` | `view_homework` | natural-key id | `id`, `studentId`, `groupId`, `date`, `status`, `notes`, `markedBy` |
| `class_days` | `view_groups` | natural-key id (`classDayId`) | `id`, `groupId`, `date`, `topic`, `homework`, `plan` (`cancelled`/`moved`/`extra` or null), `newDate`, `newTime`, `durationMinutes`, `note` (null when not given; see `class.plan`), `updatedBy` |
| `pending_registrations` | `view_students` | `id` | `id`, `name`, `gradeYear`, `phone`, `parentPhone`, `areaName`, `exemptionReason`, `groupId` (the group asked for on the form; null: any), `guardianName` (who agreed to the data being kept; null when nobody was asked), `submittedAt` |
| `invoices` | `view_invoices` | natural-key id (`invoiceId`) | `id`, `studentId`, `month`, `groupId`, `mode`, `sessionCount`, `pricing` (snapshot object), `gross`, `discount`, `adjustmentsTotal`, `net`, `collected`, `overpaid`, `remaining` (money strings; `remaining` is `"0.00"` when cancelled), `status` (`pending`/`partial`/`paid`/`cancelled`; overdue is never stored), `lastReopenTs` (ISO or null), `issuedOn`, `dueOn`, `origin`, `cancelledAt`, `cancelReason`, `updatedAt` |
| `invoice_adjustments` | `view_invoices` | `id` | `id`, `invoiceId`, `studentId`, `month`, `kind` (`rules`/`manual`), `delta` (signed money string), `proposedGross`, `proposedDiscount` (money strings; null for `manual`), `reason` (`student_changed`/`group_changed`/`rules_changed`/`calendar_changed`/`manual`), `note`, `title` (an extra of `invoice.add_extra`; else null), `status` (`proposed`/`confirmed`/`dismissed`/`superseded`), `createdBy` (null = system), `decidedBy`, `decidedAt`, `createdAt`. At most one `proposed` per invoice; an extra taken off is `dismissed` |
| `billing_calendar` | `view_invoices` | natural-key id (`calendarRowId`) | `id`, `month`, `percent` (integer 0..100; a full month has no row) |
| `payment_events` | `view_payments` | `id` (= commandId) | `id`, `studentId`, `invoiceId`, `month`, `kind` (`payment`/`credit`/`reopen`/`refund`), `amount` (money string; null for `reopen`), `method` (`cash`/`instapay`/`wallet`/`other`; `restore` on a payment appended by `money_conflict.resolve` `restore_payment`; null for credit/reopen/refund), `note`, `seenCollected` (money string on `reopen` only, else null), `seenEventIds` (uuid array on `reopen` only, else null; R13), `restoresEventId` (on a `restore` payment: the voided event it re-adds, else null), `clientTs`, `effectiveTs`, `receivedAt`, `actorId`. Append-only. An event counts toward its invoice iff `effectiveTs >= invoice.lastReopenTs` (or `lastReopenTs` is null) |
| `student_credits` | `view_payments` | student id | `studentId`, `balance` (signed money string) |
| `money_conflicts` | `view_payments` | `id` | `id`, `studentId`, `invoiceId`, `kind` (`overpayment`/`voided_payment`/`credit_overdrawn`), `amount`, `paymentEventId`, `status` (`open`/`resolved`), `resolution` (`acknowledged`/`payment_restored`/`cleared`), `resolvedBy`, `resolvedAt`, `acknowledgedAmount` (money string on staff-resolved `overpayment`/`credit_overdrawn` rows, else null), `eventIds` (`voided_payment` only: the payment event ids it covers, `amount` = their sum; else null), `acknowledgedEventIds` (`voided_payment` resolved `acknowledged` only, else null); see `money_conflict.resolve`, `createdAt` |
| `expenses` | `view_reports` | `id` | `id`, `date`, `category` (`rent`/`staff`/`printing`/`transport`/`other`), `amount` (money string), `note`, `createdBy` |
| `tenant_billing_summary` | any staff | `id` (= tenant id) | `id`, `planCode`, `planName` (Arabic; the platform admin names the plans, so show this and never the code), `status` (`trial`/`active`/`past_due`/`suspended`/`cancelled`), `trialEndsAt`, `currentPeriodEnd`, `cancelAtPeriodEnd`, `pastDueSince` (ISO timestamps or null), `maxStudents` (null = unlimited), `maxAssistants`; no usage (see `GET /billing/subscription`) |

A cashier without `view_attendance` never receives attendance rows; if their permissions later grow, `permsKey`
changes and the client re-pulls from 0.

## WebSocket `/sync/ws`

A pure "pull now" channel. Connect to `wss://<host>/sync/ws` (no query string, no headers needed).

1. Within **5 seconds** of connecting, the first client frame must be text JSON
   `{"type":"auth","token":"<staff access token>"}`. The token travels in the frame, not the URL, to keep it out
   of proxy logs.
2. Server replies `{"type":"hello","seq":N}` where `N` is the tenant head. If `N` is greater than your cursor,
   pull.
3. Whenever the tenant's head advances (any device, any API process), the server sends `{"type":"changes","seq":N}`.
   Pull the feed; do not trust `seq` as data.
   A `changes` frame can arrive **before** `hello` (a write committed while the server was answering your auth);
   treat both the same way: pull if `seq` is greater than your cursor.
4. Frames from the client after the auth frame are ignored. Do not send anything else.
5. Heartbeat: the server sends a WebSocket ping every 30 seconds and terminates a socket that has not answered
   the previous ping with a pong (standard WebSocket libraries answer automatically). Clients may also send their
   own pings to detect a dead connection sooner.

Close codes:

| Code | Meaning | Client action |
|---|---|---|
| `4401` | Missing/late first frame, binary or non-JSON frame, wrong frame shape, invalid or expired token, user or membership no longer matching the token, **user must still change their password**, or the **access token reached its expiry** (the server closes at the token's `exp`). The 5 s timer runs until `hello` is sent, so a slow server can also produce `4401` for a valid token. | Refresh the access token (or send the user to password change), reconnect and re-auth. Only drop the stored credentials if the refresh itself fails; a `4401` alone is not proof the session is gone. |
| `1009` | A frame larger than 4096 bytes was sent (message too big). | Client bug; do not send large frames. |
| `1011` | Internal error while authenticating (Redis/DB hiccup); the credentials were not judged. | Reconnect with backoff using the same token; never drop credentials for this. |
| `1006` | Abnormal close, including the server terminating a socket that missed a heartbeat pong. | Reconnect with backoff, then pull. |
| normal / abnormal close | Network or server restart. | Reconnect with backoff, then pull. |

Nudges are best effort. After every (re)connect, pull from your cursor; never depend on receiving a nudge.

## Registration endpoints (public, unauthenticated)

Used by the teacher's public page (`mudarris.online/<slug>`), not by the Flutter apps; the resulting rows reach
the teacher through the `pending_registrations` feed entity.

`GET /public/t/:slug/registration-form` returns
`{ "formToken": "...", "gradeYears": [grade keys offered], "exemptionReasons": [{key,label}], "turnstileSiteKeyRequired": bool, "consent": {version, text} | null, "groups": [...] }`.
`groups` are the `schedule` of the public page (below), always fresh: what the visitor can ask for; `[]` while the teacher hides it.
`404 not_found` if the slug is unknown, `registrationOpen` is false or the tenant is suspended (both routes; the
answer is the same, so a suspension is not visible from outside).

`POST /public/t/:slug/registrations` (HTTP **202**, `{ "status": "received" }`) with body:

| Field | Rules |
|---|---|
| `name` | 5 to 80 chars after whitespace collapse |
| `gradeYear` | grade key; must be one of the teacher's `gradesTaught` when that list is non-empty |
| `phone` | optional Egyptian mobile; `""` or `null` means none (unlike commands, where `""` is rejected) |
| `parentPhone` | required Egyptian mobile |
| `areaName` | 2 to 60 chars |
| `exemptionReason` | optional; must be one of the teacher's reason keys |
| `groupId` | optional uuid: the group asked for. Kept while the page shows it and it is of `gradeYear`; otherwise the request is taken without it (never refused over it) |
| `formToken` | the token from the form endpoint (HMAC bound to the tenant) |
| `website` | honeypot, must be empty |
| `turnstileToken` | required only when Turnstile is enabled |
| `guardianName`, `consentVersion` | required while the form carries a `consent`: who agrees (2 to 80 chars), and the `version` he read. Another version than the one asked for now is `409 consent_changed`: load the form again and let him read the new text |

Anti-abuse:

- Form token: valid HMAC for this tenant, **at least 4 s** after issue and at most **2 h** old. Invalid or expired
  is `400 validation_failed`. Submitted too fast, or with a non-empty `website`, answers the same `202
  {status:"received"}` as a real submission but stores nothing (bots are not told which check they failed).
- Rate limits: 5 submissions per 10 minutes per client IP (all tenants), 60 created registrations per hour per
  tenant (`429 rate_limited`). At most **5 waiting registrations per parent phone** per tenant
  (`422 too_many_pending`). A duplicate (same parent phone and same name, case-insensitive) answers 202 and is not
  stored again; when it asks for a group, that wish and its grade replace the earlier ones.
- `403 captcha_failed` when Turnstile is enabled and the token fails verification.

Env (server side): `FORM_TOKEN_SECRET` (at least 32 chars, required), `TURNSTILE_ENABLED` (default `false`),
`TURNSTILE_SECRET` (required when enabled). See `docs/RUNBOOK.md`.

## Guardian's consent (REST)

Egypt's data law asks for the guardian's consent to a child's data being kept. The text and the switch are the platform's
(`/admin/consent`, `docs/RUNBOOK.md`); **while `asked` is false show nothing about it anywhere.** A consent comes from the form
above, the link in a teacher's message, the family app (both in `docs/FAMILY_API.md`) or a signed paper the teacher marks here.
Records are only ever added; the last one of a student is where he stands. Online only, never in the feed.

| Route | Permission | Answer |
|---|---|---|
| `GET /students/:id/consent` | `view_students` | `{asked, status, at, source, guardianName}`. `status` is `none`, `given` or `withdrawn` (`none` also when the consent was to a text that no longer counts); `source` is `registration`, `link`, `family_app`, `paper` or null |
| `POST /students/:id/consent` | `edit_students` | body `{decision: "given" \| "withdrawn", guardianName?}`: the teacher holds a signed paper (`given`), or was asked to take a consent back. The same answer; saying what already stands changes nothing |
| `GET /consents/missing` | `view_students` | `{asked, total, missing: [student ids]}`: the active students without a consent that counts, out of `total` |
| `GET /public/consent` | none | `{version, text}`, for the sheet to print and sign (`mudarris.online/consent`); `404` while nobody is asked |

## Teacher page media (logo and cover)

REST, not commands: the bytes go over HTTP and the feed carries only a version. `kind` is `logo` or `cover`
(anything else is `404 not_found`).

`POST /profile/media/:kind` (`manage_settings`): the body is the raw image with `Content-Type` `image/png`,
`image/jpeg` or `image/webp` (a body over 1536 KB is `413 payload_too_large`). Checks, in order:

1. The magic bytes must be PNG, JPEG or WebP **and** equal the declared `Content-Type`, else
   `415 unsupported_media` (SVG, HTML, GIF and mislabelled files never get in).
2. Size and pixel dimensions, else `400 validation_failed`:

| Kind | Max bytes | Dimensions |
|---|---|---|
| `logo` | 524288 (512 KB) | each side 128 to 4096 px |
| `cover` | 1572864 (1.5 MB) | width at least 960, height at least 320, each side at most 6000 px |

On success the object is stored under the tenant's prefix by its sha256, the profile row is updated through
the change feed (`teacher_profiles` gets a new `logoVersion`/`coverVersion`), the change is audited
(`settings.media_changed {kind, before, after}` with sha256 values) and the replaced object is deleted.
Response `200 { "kind": "logo", "version": "<16 hex>" }`. The same bytes again change nothing.

`DELETE /profile/media/:kind` (`manage_settings`): clears it (feed bump, audit, object deleted), `204`;
`404 not_found` when none is set.

`GET /public/t/:slug/media/:kind?v=<version>` (public): the image of the tenant whose **current** slug is
`slug` (an old slug is not followed; `404` for an unknown slug or no media). Headers: the stored
`Content-Type`, `X-Content-Type-Options: nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`,
`Cross-Origin-Resource-Policy: cross-origin`, and `Cache-Control: public, max-age=31536000, immutable` when `v`
equals the current version, else `public, max-age=60`. Build the URL from the feed's `logoVersion`/`coverVersion`.

## Who did what (the teacher's activity log)

`GET /activity?before=<id>&limit=<1..50, default 30>&actor=<staff id>&topic=<money|students|exams|settings>`
(`manage_employees`; the owner has every permission). Online only: it is read from the server's audit log, never synced.

```json
{
  "items": [
    {
      "id": "0193a1b2-0000-7000-8000-000000000c01",
      "at": "2026-12-20T17:30:00.000Z",
      "action": "payment.reopened",
      "topic": "money",
      "actor": { "id": "0193a1b2-0000-7000-8000-000000000801", "name": "منى" },
      "about": { "kind": "student", "id": "0193a1b2-0000-7000-8000-000000000101", "name": "أحمد سمير" },
      "exam": null,
      "month": "2026-12",
      "amount": "200.00",
      "from": null,
      "to": null,
      "note": "المبلغ غلط",
      "detail": null,
      "terms": null
    }
  ],
  "next": null
}
```

Newest first; send `next` back as `before`. It holds only what a person of this account decided and somebody may ask about later:
payments undone, invoices cancelled, brought back or changed by hand, booklets, expenses, discounts and prices, deletions,
registrations, codes and family phones, exams opened, closed, deleted or regraded, bonus marks, assistants, the page. The list is
`ACTIVITY` in `apps/api/src/activity/activity.service.ts`. The daily work is not in it (payments, marks and absences are on their
own screens), nor is what the server does by itself (an invoice cancelled because its month has no classes). `topic: money` needs
`view_payments` as well: without it those entries are left out, not refused.

- `about`: who or what it was done to (`kind` `student`, `group`, `exam` or `staff`). `id` is `null` once that is deleted (nothing
  to open) and the name stays; an erased student has the name the erasing left. `null` when the entry is about nobody.
- `exam`: the title of the exam a mark belongs to.
- `month` (`YYYY-MM`), `amount`, `note` (words a person typed with it), `detail` (an expense's category, a code's scope, a
  picture's kind, a link's platform, how a conflict was settled), `from`/`to` (a sum, a mark, a percentage, a role, a state, an
  address): `null` where the action has none.
- `terms`: for `student.terms_changed` and `group.terms_changed`, `{ "before": {...} | null, "after": {...} }` with `discountType`,
  `discountValue`, `discountIsPercent`, `exemptionReason` and `customMonthlyFee`, or `billingMode`, `pricePerMonth`,
  `pricePerSession` and `chargeAbsence`. `before` is `null` for a new student who starts with a discount. What the audit kept beyond these fields is
  never sent.

## Public teacher page and sitemap (public, unauthenticated)

Read by the web app (`mudarris.online`), not by the Flutter apps. Slugs match `^[a-z0-9][a-z0-9-]{1,30}[a-z0-9]$`;
the web lowercases before calling (the API never redirects).

`GET /public/slug-available?slug=<s>` returns `{ "slug": "<s>", "available": bool, "reason": null | "invalid" |
"reserved" | "taken" }`. `invalid`: fails the format (uppercase included); `reserved`: in
`apps/api/src/settings/reserved-slugs.json`; `taken`: another tenant's current slug, or an old slug still held for
its previous owner (90 days after a rename). 30 checks per minute per client IP (`429 rate_limited`).

`GET /public/t/:slug` (no IP limit; the web's ISR cache fronts it). A slug failing the format is `404 not_found`
without a database read. Otherwise:

- the tenant's **current** slug: `200` with
  `{ "kind": "page", slug, displayName, honorific, gender, subjects, gradesTaught, slogan, bio, contactPhone,
  accent, logoUrl, coverUrl, links: [{platform, url}], registrationOpen, schedule, updatedAt }`;
  - `logoUrl` / `coverUrl`: the site-relative `/api/public/t/<slug>/media/<kind>?v=<version>`, or `null`;
  - `registrationOpen`: the profile's `registrationOpen` and the tenant is not suspended (a suspended tenant's
    page is still served);
  - `schedule`: `[]` when `pageShowSchedule` is false; else the `active` groups by `sortOrder`, then `name`, each
    `{ id, name, subject, gradeYear, isOnline, full, slots }` where `slots` are the group's stored schedule items
    `{ day, time, durationMinutes, location? }` (an item without a valid day, time and duration is left out), `id` is what the
    registration form takes as `groupId`, and `full` says the active students reached the group's `maxStudents`. No prices,
    limits or counts;
  - `updatedAt`: ISO time of the latest `updated_at` of the profile, its links and its groups;
- an **old** slug (in the slug history, any age) of a tenant that still has a current slug:
  `200 { "kind": "moved", "slug": "<current>" }` (the web answers a 308);
- anything else: `404 not_found`.

`GET /public/t/:slug/registration-form`, `POST /public/t/:slug/registrations` and
`GET /public/t/:slug/media/:kind` are separate routes (above) and resolve the current slug only.

`GET /public/sitemap` returns `{ "pages": [{ "slug", "updatedAt" }] }`: every tenant with a slug whose status
is not `suspended`, ordered by slug, at most 50 000 entries. `updatedAt` is the page's `updatedAt`. The API
serves a copy built at most 10 minutes earlier (one shared build for concurrent callers), so a new or renamed
page can take up to 10 minutes to appear. 10 calls per minute per client IP (`429 rate_limited`).

## Quick reference for implementers

- Every write is a command; never write rows over REST (REST reads exist only for web/admin).
- Money: strings. Dates: `YYYY-MM-DD`. Phones: canonical `01xxxxxxxxx`.
- Attendance/homework/class ids: derive with uuid v5; send commands in the order the user acted.
- After a rejected command (any code, including unknown ones), drop it from the outbox and show the reason; after
  `retry`, stop and back off. On 401 refresh and resend the identical batch; on 5xx/timeout resend it; on 413 split it.
- Cursor: advance with `next`; on `cursor_ahead` or a `permsKey` change reset to `0`.
