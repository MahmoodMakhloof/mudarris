# LAN exam protocol

The contract between the teacher app's LAN exam server (Phase 3, Task 30) and the Family kiosk (Phase 4). The teacher's phone or tablet runs a small HTTP server on its hotspot; students' phones find it, check that it belongs to the right teacher, log in and sit the exam without the internet.

The LAN is **plain HTTP on a hotspot**: anyone on it can read every request. So nothing secret is ever sent to the LAN server (see "Student login").

Status: every part is final. The beacon, the server proof and the login were fixed by Task 29; the routes below are implemented by Task 30 (`apps/teacher/lib/features/exam_server/data/exam_server*.dart`) and this doc matches that code.

## Secrets, tickets and the shared helpers

- Each tenant has a rotatable 32-byte secret (`GET /exams/lan-secret`, docs/SYNC_PROTOCOL.md "LAN exam secret"). Only the teacher's app holds it, in secure storage under `lan_secret_<tenantId>` as `{current:{version,secret}, previous:{version,secret,validUntil}|null}`. `previous` is the rotated-out version, valid for 24 h after the rotation.
- **Revoking access means rotating the secret** (`POST /exams/lan-secret/rotate`, `manage_settings`). Tickets and proofs of the old version stop working 24 h later at the latest, and the teacher's app drops the old version when `now >= validUntil`. Rotate before the exam if a device or code must lose access at once; students re-fetch their credentials (`GET /family/exam-lan/credentials`) while online.
- All HMAC keys below are **bytes**, never text. `secret_v` is the 32 bytes the base64url secret decodes to. The ticket key is the 32 bytes the 64-char hex ticket decodes to.
- Helpers in `packages/mudarris_api` (`lib/src/exams/lan_proof.dart`), reused by the teacher app and the Family app:
  - `lanProof(secretB64url, version, nonce)` = `hex(HMAC-SHA256(secret_v, "mudarris-exam|v<version>|<nonce>"))`
  - `lanTicket(secretB64url, version, studentId)` = `hex(HMAC-SHA256(secret_v, "mudarris-exam-login|v<version>|<studentId lowercase>"))`. A ticket is a per-student derived key, not a bearer token.
  - `lanAuthResponse(ticketHex, examId, nonce, deviceId)` = `hex(HMAC-SHA256(hex-decode(ticket), "mudarris-exam-auth|<examId>|<nonce>|<deviceId>"))`
  - `constantTimeEquals(a, b)`
- All hex is lowercase.

## Discovery: the beacon

The server broadcasts a UDP datagram to port `45454` every 1 s:

```json
{"app":"mudarris-exam/1","port":8080,"tenantId":"<uuid>","examId":"<uuid>"}
```

The HTTP port is `8080`, or the next free one up to `8090`. The kiosk ignores a beacon whose `app` it does not know, or whose `tenantId` or `examId` is not the one it expects. A beacon proves nothing: always check the server proof.

## Server proof

`GET /api/lan-proof?nonce=<1..64 chars of [A-Za-z0-9_-]>&version=<int>` answers

```json
{"tenantId":"<uuid>","version":1,"proof":"<64 hex>"}
```

where `proof = lanProof(secret_v, v, nonce)`.

- The server answers for the current version and for the previous version while `now < validUntil`.
- Any other version: `404 {"error":"unknown_version"}`.
- The kiosk takes a nonce and its matching `proof` from `GET /family/exam-lan/credentials` (`challenges`, fetched over HTTPS while online), sends the nonce, and accepts the server only if the proof is equal (constant time). Each credentials nonce is used once. A server without the tenant secret cannot produce the proof.

## Student login

Two steps, and the ticket never leaves the phone.

### 1. `GET /auth/challenge`

`200 {"nonce":"<22 chars>"}`: 16 random bytes, base64url without padding.

- A nonce is **single use**, expires **60 s** after it was issued, and at most **200** are outstanding (the oldest is evicted for the 201st).
- **Rate limit:** at most **10** challenges per IP per **10 s** (so one device cannot flood the nonce store and evict other students' nonces). Above that: `429 {"error":"rate_limited","retryAfter":<seconds>}` with a `Retry-After` header. A kiosk asks for one challenge per login attempt and stays far below this.

### 2. `POST /auth`

Family app body:

```json
{"studentId":"<uuid>","ticketVersion":1,"deviceId":"<string>","nonce":"<from step 1>","response":"<64 hex>"}
```

with `response = lanAuthResponse(ticket_v, examId, nonce, deviceId)`; `examId` is the exam of the beacon. The server recomputes the ticket from its secret for `ticketVersion` (current, or previous while `now < validUntil`) and compares with `constantTimeEquals`. The **nonce is consumed on any outcome**, success or failure; an unknown, expired or reused nonce is `401 {"error":"bad_ticket"}`. On a failure the kiosk asks for a new challenge.

The student must be a participant: a member of the exam's group, or listed in `participantStudentIds`. A correct response for a student who is not on the roster goes to the teacher's approval queue (`202`).

Browser body (a student without the app):

```json
{"cardCode":"<student card code>"}
```

A browser login always waits for the teacher's approval. The browser has no ticket and takes the step-1 nonce for nothing; it sends no nonce.

Responses:

| Status | Body | Meaning |
|---|---|---|
| `200` | `{"session":"<token>","examUrl":"/exam?s=<token>","studentName":"<name>"}` | logged in |
| `202` | `{"status":"awaiting_approval","pollAfterMs":2000}` | waiting for the teacher. **Polling is the same `POST /auth` again** after `pollAfterMs`: the browser re-sends `{cardCode}`; the kiosk asks for a fresh challenge and re-sends a new signed body (a nonce is single use). It gets `200` once approved. Every repeat carries `"waiting":true` in the body: after a refusal it gets `403 rejected`, while a login without it is a new request and asks the teacher again |
| `400` | `{"error":"bad_request"}` | malformed body |
| `401` | `{"error":"bad_ticket"}` | wrong response, unknown student/version, or bad/expired/reused nonce. Counts as a failure |
| `403` | `{"error":"exam_not_running"}` | the exam is not `running` or `paused` |
| `403` | `{"error":"on_paper"}` | the teacher marked this student as sitting on paper |
| `403` | `{"error":"blocked"}` | the student is blocked |
| `403` | `{"error":"already_submitted"}` | the student already finished |
| `403` | `{"error":"already_in_exam"}` | another device holds the session. The teacher is shown a request («عايز يكمّل من موبايل تاني») and can allow it (`/admin/allow-new-device`), which rotates the token. The login page and the kiosk wait: they ask again every 3 s, with `"waiting":true` |
| `403` | `{"error":"rejected"}` | the teacher said no to the request this device was waiting for (only to a repeat with `"waiting":true`) |
| `404` | `{"error":"student_not_found"}` | (browser) no active student has that card code. Counts as a failure |
| `429` | `{"error":"too_many_attempts","retryAfter":<seconds>}` + `Retry-After` | lockout |

Lockout: 5 failures (`401`, unknown card code) per IP per 10 minutes. While locked out even a correct response is refused with `429`. The card code is normalised (upper-case, `-` and spaces dropped, `I`/`L` read as `1`, `O` as `0`).

## Routes

Student routes take `?s=<session>`, `?t=<session>` (the form the page uses for `<img>` URLs) or `Authorization: Bearer <session>`. An unknown or replaced session is `401 {"error":"unauthorized"}`; `GET /api/status` also answers `{"rejected":true,"error":"rejected"}` to a session the teacher rejected. All bodies are JSON (max 64 KB; photo bodies 5 MB). A larger body is `413 {"error":"too_large"}`. Question and option ids are matched case-insensitively.

Which questions a student gets, and in which option order, comes from the shared algorithm `studentQuestionSet(settings, questions, studentId, attempt)` (`packages/mudarris_api`). Option indexes the student sends are the **displayed** positions; the server maps them back to the original indexes before saving a snapshot, so the API grades by original indexes.

`GET /api/exam-data`, `POST /api/answer`, `POST /api/answer-photo`, `POST /api/submit` and `GET /api/question-image/<id>` answer `403 {"error":"exam_not_running"}` once the exam is not `running` or `paused`. A student who already finished (submitted or timed out) may still resend `POST /api/submit`, and a timed-out student may still save within the 30 s late-answer grace.

### Pages and data

| Route | Response |
|---|---|
| `GET /` | the login page (HTML, Arabic) |
| `GET /font/400`, `GET /font/700` | the app's font for the pages (`font/woff2`, cached for a week): the students' phones have no internet on this Wi-Fi |
| `GET /api/brand` | `{"displayName","title","subject","logoUrl":null}`: the teacher's name, title word and subject; never a logo |
| `GET /exam` | the exam page (HTML). Needs no session to load; the page itself checks the token. See "Kiosk entry and exit" for `?s=` |
| `GET /done` | the kiosk's exit page (HTML, Arabic). See "Kiosk entry and exit" |
| `GET /api/exam-data` | while waiting: `{"waiting":true,"pendingApproval"?:true,"examTitle","status","examStarted":false}`. When started: `{"examTitle","subject","totalMarks","durationSeconds","allowBack","questions":[{"id","questionText","hasImage","hasExplanationImage":false,"options":[...],"choicesInImage","marks","type":"mcq"|"numeric"|"essay"}],"savedAnswers":{"<questionId>":<displayed option>|"<text>"},"savedPhotos":{"<questionId>":["<photoId>"]},"isPaused","status","examStarted":true,"watermark":{"studentId","studentName","seed","generatedAt"}}`. Never an answer key. Blocked: `403 {"error":"blocked","blocked":true,"blockedReason"}`; finished: `403 {"alreadySubmitted":true}` |
| `GET /api/question-image/<questionId>` | the question image bytes (`image/*`), `404` if none |
| `GET /api/status` | `{"status","isPaused","remainingSeconds","studentCount","examStarted","validToken"?,"pendingApproval"?}` |

### Kiosk entry and exit

The Family kiosk logs in itself (`POST /auth`) and then opens the exam page in a webview. Two small additions let it do that without the browser login page and know when to close:

1. **Entry: `GET /exam?s=<token>`.** `<token>` is the `session` of the `200` from `POST /auth`. The page stores it as its own `examToken` (`localStorage`), removes it from the address with `history.replaceState` and goes on without bouncing to the login page. It also remembers, for the tab (`sessionStorage.examKiosk`), that it was opened this way. Without `?s=` the page behaves as before (it reads `examToken`, and goes to `/` when it has none).
2. **Exit: `GET /done?s=<token>&reason=submitted|timed_out|blocked|ended`.** When the student's attempt becomes final, a page that was opened by the kiosk navigates (`location.replace`) to this address. The kiosk watches the webview's URL and closes on a path of `/done`. Final means:

   | `reason` | When |
   |---|---|
   | `submitted` | the submit was accepted (also a teacher force-submit, and a reload of an already submitted exam) |
   | `timed_out` | the time ran out and the page submitted for the student |
   | `blocked` | the teacher blocked the student (wins over any other reason) |
   | `ended` | the teacher ended the exam |

   The first reason set wins, except `blocked`. A page that was **not** opened with `?s=` (a browser student) does not navigate: it keeps the received/corrections screen it always had.
3. **`/done` page.** `GET /done` answers `200` with a small fixed Arabic page headed «تم إنهاء الامتحان» and one reason line chosen from the four reasons (any other value gets the plain «الامتحان خلص.»). It needs no valid session, never reads or echoes `s` or `reason` except as that choice, contains no script, and shows nothing about the exam, the student or the teacher (`Cache-Control: no-store`, `Referrer-Policy: no-referrer`). When the teacher ends the exam the server stops shortly after, so the kiosk should react to the URL change, not to the page loading.

### Answers

`POST /api/answer`: body `{"questionId","selectedOption":<displayed index or null>}` for an MCQ, or `{"questionId","text":"<answer>"}` for a numeric or essay question (numeric max 40 chars, essay max 5000; longer is cut).

- `200 {"saved":true,"questionId"}`
- `400 {"error":"invalid_answer"}` (option out of range, text for an MCQ, unknown question) or `400 {"error":"no_back","noBack":true}` (the exam forbids going back and a later question is already answered)
- `403 {"error":"cannot_save"}` (blocked or finished), `403 {"error":"time_up","timeUp":true}`
- `409 {"error":"pending_approval","pendingApproval":true}`, `409 {"error":"paused","paused":true}`

`POST /api/answer-photo`: body `{"questionId","data":"<base64, optionally a data: URL>","mime":"image/jpeg"|"image/png"|"image/webp"}`; essay questions only, at most 3 photos per question, at most 3 MB each. `200 {"saved":true,"photoId","count"}`; `400 invalid_question | invalid_photo | too_many_photos`; `413 photo_too_large`; the write refusals above. The photo is stored on the phone and uploaded later through the photo queue; its id goes into the snapshot's `photoIds`.

`POST /api/answer-photo/delete`: body `{"questionId","photoId"}` -> `200 {"deleted":true}`, `404 {"error":"not_found"}`, `403 {"error":"cannot_change"}` once finished. `GET /api/answer-photo/<photoId>` returns the student's own photo bytes (`404` for anyone else's).

### Submit: received, never a score

`POST /api/submit`: body `{"answers"?:{"<questionId>":<displayed option>|"<text>"},"tabSwitchCount"?:n,"screenshotAttempts"?:n}`.

`200 {"submitted":true,"received":true,"studentName","studentId","examTitle","submittedAt","answerReview":[...]}`. **The LAN never shows a grade**: the server grades after the teacher approves. `answerReview` is empty unless the teacher allowed this student to see wrong answers (`showWrongAnswersStudentIds`); then it lists the student's wrong or unanswered MCQ and numeric questions (`questionId`, `questionText`, `options`, `selectedOption`, `correctOptionIndex`, `extraCorrectOptionIndexes`, `isCorrect:false`, `marks`; numeric: `type:"numeric"`, `textAnswer`). Calling it again answers the same and enqueues nothing new while the final state is unchanged. Errors: `403 {"error":"blocked","blockedReason"}`, `409 pending_approval | not_started`, `503 {"error":"saving_failed","retry":true}` (retry the same call).

`GET /api/my-corrections` -> `{"showWrongAnswers":bool,"answerReview":[...]}` (same items, re-read from the exam so a teacher's toggle shows at once; only after the student finished).

### Heartbeat, presence, hand

`POST /api/heartbeat`: body `{"tabSwitchCount"?,"away"?:bool,"lastMessageId"?:n}` -> `{"ok":true,"isPaused","remainingSeconds","reviewMode","examStatus","examStarted","blocked","blockedReason"?,"forceSubmitted"?,"timeVersion","handRaised"?,"handAnswered"?,"messages":[{"id","text","at"}]}`. Send it about every 5 s.

`POST /api/raise-hand`: body `{"note"?:"<max 200>"}` -> `{"ok":true}`; `403 not_in_exam` once finished.

`POST /api/presence`: see "Kiosk signals" below; the browser page also sends `{"away":bool,"tabSwitchCount":n}`. Both answer `{"ok":true}`; an unknown `event` is `400 {"error":"bad_request"}`.

### Teacher controls (`/admin/*`)

Need the admin token (`X-Admin-Token` header or `?admin_token=`), which the teacher's app holds; without it `403`. Bodies are JSON, answers `{"ok":true}` unless noted. `POST begin`, `pause`, `resume`, `end`; `POST extend {"minutes"?:10,"studentId"?}` (`400 bad_request` for a non-positive value); `POST block {"studentId","reason"?}`; `POST unblock {"studentId","newQuestions"?:bool}` (new questions = a new attempt); `POST submit {"studentId"}`; `POST allow-reenter {"studentId"}` (the student re-enters as a new attempt); `POST allow-new-device {"studentId"}`; `POST broadcast {"message","studentId"?}`; `POST approve {"studentId"}`; `POST approve-all` -> `{"ok":true,"approved":n}`; `POST reject {"studentId"}`; `GET results` -> `{"results":[{"studentId","studentName","status","attempt","pendingApproval","answeredCount","totalQuestions","tabSwitchCount"}]}` (counts only, never graded); `GET ws` is a WebSocket of live events (`connected`, `student_submitted`, `tab_switch_alert`, `student_left`, `student_returned`, `hand_raised`, ...).

### Snapshots and the outbox

The server never talks to the API. Every student state is saved as an `exam_result.submit` command in the teacher's outbox, which syncs when the phone is online. `attempt` is 0 for the first sitting and +1 each time the teacher gives a new attempt (unblock with new questions, allow re-enter); `revision` counts up from 0 within one `(studentId, attempt)`, persisted in `lan_exam_state` so it survives an app restart. `status` is `in_progress`, `submitted`, `timed_out` or `blocked`. A final snapshot (`submitted`, `timed_out`, `blocked`) identical to the last final one of the same student and attempt (same status, same answers) is not enqueued again; a different one (for example a late-grace answer change) is, with the next revision. In-progress snapshots are throttled to one per 60 s per student and skipped when the answers did not change; a newer snapshot replaces older unsent ones of the same student and attempt. `startedAt` is always set. Photo ids in a snapshot wait in the photo queue until the photos are uploaded.

### Kiosk signals

`POST /api/presence {"event":"hidden"|"visible"|"multi_window"|"left_app"}`: the kiosk reports that the exam screen was hidden, came back, was split into multiple windows, or the app was left.

## Test vectors

Asserted by `apps/teacher/test/features/exam_server/lan_auth_test.dart` and `packages/mudarris_api/test/ids/lan_proof_test.dart`. Reproduce each with `openssl dgst -sha256 -mac HMAC -macopt hexkey:<key hex>`.

- Secret (base64url, bytes `00 01 02 ... 1f`): `AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8`
- Key hex: `000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f`
- Proof, version `1`, nonce `n-123`, message `mudarris-exam|v1|n-123`:
  `4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e`
- Ticket, version `1`, studentId `35fb7514-0876-43c2-b873-091ac91b1a3a`, message `mudarris-exam-login|v1|35fb7514-0876-43c2-b873-091ac91b1a3a`:
  `4ed4fc2a5fe52b58230ae1fd196392ba390d72b04a4d75c30e9d9a0bc2cceecd`
- Login response with that ticket as the key (hex-decoded), examId `8a1f2c3d-0000-4000-8000-0000000000e1`, nonce `Zm9vYmFyYmF6cXV4MTIzNA`, deviceId `device-7f3a`, message `mudarris-exam-auth|8a1f2c3d-0000-4000-8000-0000000000e1|Zm9vYmFyYmF6cXV4MTIzNA|device-7f3a`:
  `3935eafd48858c7ee2cc76c6bc2191e1839bd9d7f1973e61c107085f5df77b42`
