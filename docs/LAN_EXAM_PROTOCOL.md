# LAN exam protocol

The contract between the teacher app's LAN exam server (Phase 3, Task 30) and the Family kiosk (Phase 4). The teacher's phone or tablet runs a small HTTP server on its hotspot; students' phones find it, check that it belongs to the right teacher, log in and sit the exam without the internet.

The LAN is **plain HTTP on a hotspot**: anyone on it can read every request. So nothing secret is ever sent to the LAN server (see "Student login").

Status of each part: the beacon, the server proof and the student login are final (Task 29). Routes marked "filled in by Task 30" keep Badawy's paths; their request and response bodies are written in this doc when Task 30 lands.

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
| `200` | `{"session":"<token>","examUrl":"/exam?s=<token>"}` | logged in |
| `202` | `{"status":"awaiting_approval","pollAfterMs":2000}` | waiting for the teacher; the kiosk or browser polls again after `pollAfterMs` (the polling request is set by Task 30) |
| `401` | `{"error":"bad_ticket"}` | wrong response, unknown student/version, or bad/expired/reused nonce |
| `403` | `{"error":"exam_not_running"}` | the exam is not `running` |
| `429` | (set by Task 30) | lockout |

Lockout: 5 failures per IP per 10 minutes.

## Routes (filled in by Task 30)

These keep Badawy's paths. Each takes `?s=<session>`. The request and response bodies are written here when Task 30 implements `exam_server_service.dart`.

| Route | Purpose |
|---|---|
| `GET /exam` | the exam page (browser) |
| `GET /api/exam-data` | the student's questions, in their own order |
| `POST /api/answer` | save one answer |
| `POST /api/submit` | finish the exam |
| `POST /api/heartbeat` | liveness and time left |
| `POST /api/presence` | kiosk signals (below) |
| `POST /api/answer-photo` | upload an answer photo |
| `GET /api/my-corrections` | the student's corrected answers after approval |
| `/admin/*` | teacher-side controls |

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
