# Mudarris Phase 3: Teacher App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A signed, downloadable release APK of the «مدرّس» teacher app, `apps/teacher`. It is ported from Badawy's `tutoring_app` with these changes:
- Supabase is gone.
- Staff sign in with email and password.
- Every write is a command in a local outbox.
- Reads come from the change feed, pulled on a WebSocket nudge.
- The local database is encrypted.
- Every Badawy hard-code is now teacher config.
- The onyx and champagne design system is on every screen.
- The LAN exam server proves itself with the per-tenant HMAC secret.

**Architecture:** Two new Dart packages are shared with the Family app (Phase 4):
- `packages/mudarris_api` is pure Dart. It holds the HTTP and WebSocket clients, the wire models, the deterministic ids, the question-set port, the LAN proof, and an in-memory fake API for tests.
- `packages/mudarris_kit` is Flutter. It holds the few shared widgets that need `mudarris_api` types: amounts, digit-normalising controllers, status pills and the teacher accent mapping. It sits on Phase 0's `packages/mudarris_design`, which owns the tokens, fonts, themes and core widgets.

The app is offline-first:
- The local SQLite database (SQLCipher, one file per tenant) mirrors the feed entities.
- Every user action does three things: it is written to the `outbox` table, it is applied locally as an idempotent projection, and it is sent in batches by a `SyncEngine`.
- The `FeedApplier` pulls `GET /sync/changes`, upserts the authoritative rows, stores the cursor in the same transaction, and then re-applies the projections of the still-pending outbox commands. Pending edits therefore never flicker back.
- Presentation is ported from Badawy feature by feature and keeps the bloc pattern. The data layer under it is new.

**Tech Stack:**
- Flutter 3.38.9 (stable) with Dart `^3.10.0`, the same as Phase 0.
- flutter_bloc 9, go_router 17 and get_it, wired by hand without codegen.
- sqflite_sqlcipher on device, with sqflite_common_ffi in tests, and flutter_secure_storage.
- http and web_socket_channel.
- shelf, shelf_router and shelf_web_socket for the LAN exam server, plus flutter_foreground_task.
- mobile_scanner, pdf and printing, share_plus and url_launcher.
- firebase_messaging, optional at build time.
- Tests use flutter_test, mocktail and bloc_test.

**Depends on:**
- Phase 2 (API), which is done.
- Phase 0 (`2026-12-02-mudarris-phase0-brand-tokens.md`): Tasks 1–5 (tokens, `MdTheme`, widgets) before Task 8 here, and Task 9 (PNG exports) before Task 9 here.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md`, specifically:
- §3.1: staff sessions, a long-lived refresh token, the optional local PIN, and password reset by email.
- §3.2: card code and access codes.
- §3.3: Teacher app.
- §4.4: permissions; the UI hides what the API refuses.
- §5: sync, outbox, money ordering, and the encrypted local DB.
- §7: config replacing hard-codes, and the LAN secret.
- §8b: brand and UI.

Contracts, which are authoritative over this plan:
- `docs/SYNC_PROTOCOL.md`
- `docs/NOTIFICATIONS.md`
- `docs/RUNBOOK.md`
- auth routes in `apps/api/src/auth/auth.controller.ts`, `password-reset.controller.ts` and `staff/staff.controller.ts`
- `access-codes/access-codes.controller.ts`
- `settings/profile.controller.ts`

Port reference, read-only: `~/Projects/DM/apps/tutoring_app` on branch `feat/exam-integrity`. Inventory: `docs/research/2026-11-29-badawy-inventory.md`.

## Global Constraints

**Layout**
- The Flutter code lives in the monorepo:
  - `apps/teacher` (this plan)
  - `apps/family` (Phase 4)
  - `packages/mudarris_api`
  - `packages/mudarris_kit`
  - `packages/mudarris_design` (Phase 0)
- `pnpm-workspace.yaml` (`apps/*`) ignores them because they have no `package.json`. Do not add one.

**Identity and build configuration**
- Package id is `online.mudarris.teacher` (the Kotlin package and the `namespace` too). The app label is `مدرّس`.
- `minSdk` is 24, and `targetSdk` and `compileSdk` are the Flutter defaults. The build is Android only, but keep the Dart code iOS-clean: no `dart:io` `Platform` checks outside `lib/platform/`.
- **No Supabase anywhere.** A test greps `apps/teacher` for `supabase` (case-insensitive) and expects 0 hits.
- **No secret in the APK.** The only build inputs are `--dart-define`s:

  | Define | Value |
  |---|---|
  | `API_BASE_URL` | default `https://api.mudarris.online` |
  | `WEB_BASE_URL` | default `https://mudarris.online` |
  | `FCM_API_KEY`, `FCM_APP_ID`, `FCM_PROJECT_ID`, `FCM_SENDER_ID` | all default empty; empty means push is disabled |

  Firebase client config is not secret. There is no `google-services.json` and no Google Services Gradle plugin.
- A release build whose `API_BASE_URL` is not `https://` throws `StateError('API_BASE_URL must be https in release')` at startup.
- **Never copy from Badawy:**
  - `google-services.json`, `makefile`, `.env*`, keystores;
  - the `com.mr.badawy` sources;
  - `assets/images` brand art and `AhmedBadawiLogoAsset`;
  - the `Tajawal` font.

**Wire format**
- Money is decimal strings on the wire and `Money` (int piastres) in Dart. Never a `double`.
- Marks are strings on the wire and `Marks` (int hundredths) in Dart.
- Ids are lowercase uuid strings. Client-created entities use uuid v7 (`Uuid().v7()`).
- Natural-key ids come only from `mudarris_api` `ids.dart`:
  - `SESSION_NS = 6f1d7c1e-2a9b-4c55-9a51-3f0d6f2b8e10`
  - `MONEY_ID_NAMESPACE = 3c9a5e0f-8d27-4b6e-a1f4-52e07b9d6c13`
  - `EXAM_ID_NAMESPACE = a8e2c4d1-5b7f-4e93-8c16-2d9f0b3e7a54`
- Phones are canonicalised before any command to `^01[0125][0-9]{8}$`:
  - accept Arabic-Indic and Persian digits, spaces, dashes, dots, parentheses, and `+20` / `0020` / `20` prefixes;
  - "no phone" is `null`, never `""`.
- **Every input field that takes numbers accepts Arabic-Indic digits** (`٠١٢٣٤٥٦٧٨٩`) and Persian digits (`۰۱۲۳۴۵۶۷۸۹`) and normalises them to ASCII. Money fields also accept the Arabic decimal separator `٫` and the Arabic comma `،`.

**Outbox rules** (`SYNC_PROTOCOL.md` "Client outbox rules", exact):
- Persist before send.
- Send in order, 1..100 commands per batch, body ≤ 512 KB.
- Stop at the first `retry`.
- Never regenerate a `commandId`, and never edit the payload of a command once it has been sent.
- On `401`, refresh and resend the identical batch.
- On `5xx` or timeout, resend the identical batch.
- On `413`, split the batch.
- On a whole-batch `400`, quarantine the batch.
- On `429`, back off.
- Unsent commands older than **90 days** are dropped and listed as expired. An old command is never sent.
- `clientTs` is the device time with seconds and its offset, for example `2026-12-01T09:30:00+02:00`.
- A payment is always a delta. A queued payment is never blocked or dropped locally, whatever the tenant status.

**Feed rules**
- The cursor and `permsKey` are stored atomically with each applied page.
- If `permsKey` changes, or the server answers `409 cursor_ahead`, reset to cursor 0. That drops the synced rows and keeps the outbox.
- An unknown feed entity name is skipped, and the cursor still advances.

**WebSocket** (`wss://<api host>/sync/ws`)
- Send the auth frame `{"type":"auth","token":"<access>"}` within 5 s.
- On close `4401`, refresh and reconnect.
- On `1006`, `1011` or any other close, reconnect with backoff: 1, 2, 4 … 60 s with jitter.
- After every connect, pull.
- As a fallback, pull every **60 s** while the app is in the foreground, and on resume.

**Auth**
- Access TTL is 15 min. The access token is kept in memory only.
- The refresh token (60 days, rotating) is in secure storage. A refresh is **single-flight**, and the new refresh token is persisted before the new access token is used.
- `token_reused` or `invalid_token` on refresh means re-login. The outbox is kept.
- Logout sends `pushToken`. After a change-password, re-register the push token.

**One database per tenant**
- The file is `mudarris_<tenantId>.db`.
- The SQLCipher key is 32 random bytes in flutter_secure_storage under `db_key_<tenantId>`.
- A different tenant on the same phone opens a different file. A data leak between tenants on a shared phone is impossible by construction.

**Permissions**
- The UI shows an action only when `perms` from `GET /auth/me` contains its permission, or the role is `owner`.
- `PermissionSet.has(String)` is the only check. Names are exactly those in `apps/api/src/permissions/permission.enum.ts`.

**Language and digits**
- Arabic-first: the default locale is `ar`, laid out RTL. `en` ARB strings are kept but may lag.
- Numbers are shown with Western digits, using locale `ar` rather than `ar_EG`, so that codes, phones and money copy cleanly.
- Currency is shown as `ج.م`.

**Design**
- Only `mudarris_design` (Phase 0) and `mudarris_kit` widgets and tokens. A test greps `apps/teacher/lib` for `Color(0x` and `Colors.` and expects 0 hits outside `lib/platform/`.
- Both light and dark themes follow the system setting.
- RTL-safe layout, as in Phase 0: the design guard test also fails on `EdgeInsets.only(left|right`, `Alignment.centerLeft|centerRight` and `TextAlign.left|right` in `apps/teacher/lib`.
- Fonts are bundled, not fetched: `El Messiri` for headings and big numbers, and `IBM Plex Sans Arabic` for the UI.

**No Badawy copy**
- A test greps `apps/teacher/lib` and `apps/teacher/assets` for each of these, case-insensitively, and expects 0 hits:
  - `badawy`
  - `بدوي`
  - `01124409013`
  - `ahmed-badawy`
  - `المستر`
  - `com.mr.`
- Gendered copy goes through `TeacherCopy`.

**Logging:** never log access or refresh tokens, access codes, the LAN secret, LAN tickets or passwords. `redact()` in `mudarris_api` masks them in `ApiException.toString()`.

**Machine limits:** about 6 GB of free disk.
- Build one app at a time, with `--target-platform android-arm64`.
- Share `~/.gradle` and `~/.pub-cache` (the defaults; never set `GRADLE_USER_HOME` or `PUB_CACHE` per app).
- Set `org.gradle.jvmargs=-Xmx2g` in `android/gradle.properties`.
- No emulator images; test on a real device over adb.
- No Docker image builds.

**Testing**
- Tests run on the host:
  - `dart test` for `mudarris_api`;
  - `flutter test` for the UI package and the app.
- Tests never touch the network. The fake API (`package:mudarris_api/testing.dart`) is the server.

**Commits:** conventional commits, scoped `teacher`, `api-dart` or `ui`, one per task, on the branch the executor is given.

## Review Focus

These are the five input classes most likely to hurt a real user that no single feature test covers. Each line names the task whose tests pin it.

1. **An offline payment survives everything that can happen to the session.** The cases:
   - the app is killed;
   - the access token expires mid-batch;
   - a refresh comes back `token_reused`, then the user logs in again;
   - a *different* staff user tries to log in on the same phone while commands are still queued.

   Expected:
   - The outbox is kept and resent byte for byte under its original `commandId`.
   - A different user is refused with `يوجد عمليات لم تُرسل بعد لحساب <name>. سجّل الدخول بنفس الحساب أولاً.`
   - Logout is blocked while the outbox is non-empty. The user can still force it after typing `حذف` in a confirmation; the dropped commands are listed in that dialog.

   Pinned in Task 12 and Task 13.
2. **A feed page arrives while the user has unsent edits.** Device B renames student X while device A, offline, has queued a phone change for X. After A pulls, X shows B's name *and* A's pending phone, and the row is marked pending. Once A's command applies and is pulled, X shows both changes, not pending. Pinned in Task 14.
3. **Arabic-Indic digits in numeric fields.**
   - `٢٥٠٫٥٠` in the collect-payment field sends `"250.50"`.
   - `٠١٠ ١٢٣٤ ٥٦٧٨` in a phone field sends `"01012345678"`.
   - `+٢٠١٠١٢٣٤٥٦٧٨` canonicalises the same way.
   - An empty phone sends `null`.

   Pinned in Task 1 (normalisers), Task 19 (student form) and Task 22 (collect).
4. **A LAN exam on a hotspot with no internet.** Expected:
   - The exam cannot be started on the LAN until it has been *prepared* online: the questions file with a matching hash, every image, and the LAN secret in secure storage. The button says why.
   - Once prepared, it runs fully offline.
   - A secret rotated to v2 while the phone still holds v1 is handled with v1 inside the 24 h grace.
   - Results queued during the exam reach the API once online, even if the app was killed mid-exam.

   Pinned in Task 29 and Task 30.
5. **The encrypted DB cannot be opened.** This happens when the key is gone from secure storage, for example after restoring the app from a backup. Expected:
   - The app does not crash or loop.
   - It renames the unreadable file to `*.unreadable-<epoch>`, opens a fresh DB, re-pulls from cursor 0, and shows a one-time notice.
   - The notice says that unsent operations from that DB could not be recovered, and gives their count when the outbox table is readable (it is not, when the key is gone, so the count is "غير معروف").

   Pinned in Task 11.

---

## File Structure

```
packages/mudarris_api/                 pure Dart (no Flutter)
  lib/mudarris_api.dart                exports
  lib/testing.dart                     exports src/testing/** (fakes)
  lib/src/core/{money,marks,phone,digits,dates,redact}.dart
  lib/src/ids/{ids,codes}.dart         uuid v5 ids, access/card code formats
  lib/src/exams/{question_set,lan_proof}.dart
  lib/src/http/{api_client,api_exception,token_provider}.dart
  lib/src/auth/{staff_auth_api,auth_models}.dart
  lib/src/sync/{sync_api,command,command_result,changes_page,sync_socket}.dart
  lib/src/feed/{entities,profile,student,group,attendance,homework,invoice,payment_event,exam,exam_result,...}.dart
  lib/src/staff/{staff_api,access_codes_api,alerts_api,reports_api,exam_files_api,devices_api}.dart
  lib/src/testing/{fake_api,fake_sync_server,fake_socket_server}.dart
  test/fixtures/{question-set.vectors.json,id_vectors.json}
packages/mudarris_design/              Flutter, owned by Phase 0 (tokens.g.dart, MdTheme, Md* widgets, fonts)
packages/mudarris_kit/                 Flutter, this plan's Task 8 (widgets that need mudarris_api types)
  lib/src/{amount_text,normalizing_controller,status_pills,stale_banner,skeleton,accent}.dart
tool/flutter/apply_brand_icons.sh      Task 9
apps/teacher/
  lib/main.dart  lib/app/{app,router,di,env}.dart
  lib/platform/                        Android-only glue (foreground task, notifications channels)
  lib/data/db/{db_opener,schema,tables}.dart
  lib/data/sync/{outbox,command_specs,sync_engine,feed_applier,sync_coordinator,photo_upload_queue}.dart
  lib/data/session/{session_store,token_manager,pin_lock}.dart
  lib/data/repos/<feature>_repository.dart
  lib/features/<feature>/...           presentation (ported), blocs
  lib/l10n/app_ar.arb app_en.arb
  test/...                             mirrors lib/
docs/LAN_EXAM_PROTOCOL.md              teacher LAN server ↔ family kiosk contract (Task 29)
.github/workflows/flutter.yml
```

---

## Part A: Shared packages

### Task 1: `mudarris_api` skeleton, value types and input normalisers

**Files:**
- Create: `packages/mudarris_api/{pubspec.yaml,analysis_options.yaml,lib/mudarris_api.dart}`
- Create: `packages/mudarris_api/lib/src/core/{money,marks,phone,digits,dates,redact}.dart`
- Create: `.github/workflows/flutter.yml`
- Modify: `.gitignore`. Add `**/.dart_tool/`, `**/build/`, `*.jks`, `*.keystore`, `**/android/key.properties`, `**/google-services.json`, `**/android/local.properties` and `dist/`.
- Test: `packages/mudarris_api/test/core/{money,marks,phone,digits,dates}_test.dart`

**Interfaces:**
- Produces:
  - `String normalizeDigits(String s)`
  - `class Money { final int piastres; static Money parse(String wire); static Money? tryParseInput(String userText); String toWire(); String display(); Money operator +(Money o); Money operator -(Money o); bool get isNegative; }`. `toWire()` always has 2 decimals.
  - `class Marks { final int hundredths; static Marks parse(String); String toWire(); }`
  - `String? canonicalPhone(String? input)`. Returns `null` for null, blank, or anything invalid.
  - `bool isValidPhoneInput(String input)`
  - `String ymd(DateTime)`, `String ym(DateTime)`
  - `String clientTs(DateTime local)`. The format is ISO with seconds and the local offset `+HH:MM`.
  - `String redact(String s)`. Masks bearer tokens, `Family <token>`, `refreshToken` values, 12-char codes and 43-char base64url secrets.

- [ ] **Step 1: Write failing tests.** Key assertions:

```dart
expect(normalizeDigits('٢٥٠٫٥٠'), '250.50');
expect(Money.tryParseInput('٢٥٠٫٥٠')!.toWire(), '250.50');
expect(Money.tryParseInput('1,250')!.toWire(), '1250.00');
expect(Money.tryParseInput('12.345'), isNull);
expect(Money.parse('250').toWire(), '250.00');
expect(Money.parse('-10.50').piastres, -1050);
expect(() => Money.parse('1.5e3'), throwsFormatException);
expect(canonicalPhone('٠١٠ ١٢٣٤ ٥٦٧٨'), '01012345678');
expect(canonicalPhone('+20 10 1234 5678'), '01012345678');
expect(canonicalPhone('0020-1012345678'), '01012345678');
expect(canonicalPhone(''), isNull);
expect(canonicalPhone('0131234567'), isNull);
expect(clientTs(DateTime(2026,12,1,9,30)), matches(r'^2026-12-01T09:30:00[+-]\d\d:\d\d$'));
expect(redact('Authorization: Bearer abc.def.ghi'), isNot(contains('abc.def.ghi')));
```

- [ ] **Step 2:** `cd packages/mudarris_api && dart test`, expecting FAIL (missing files).
- [ ] **Step 3:** Implement. `Money` rejects more than 10 integer digits or more than 2 decimals, and never goes through `double`. `canonicalPhone` strips `+20` / `0020` / `20`, then prefixes `0` when there are 10 digits starting with `1`.
- [ ] **Step 4:** `dart test`, expecting PASS.
- [ ] **Step 5:** Write the CI workflow `flutter.yml`. It runs on `push` and `pull_request` with `subosito/flutter-action@v2` (`flutter-version: 3.38.9`) and has these jobs:
  - `api-dart`: `dart analyze && dart test`;
  - `kit`: `flutter analyze && flutter test` in `packages/mudarris_kit` (Phase 0's `design.yml` covers `mudarris_design`);
  - `teacher`: `flutter analyze && flutter test`;
  - `family`: `flutter analyze && flutter test`.

  Each job does `working-directory` plus `if: hashFiles('<dir>/pubspec.yaml') != ''`.
- [ ] **Step 6:** Commit `feat(api-dart): mudarris_api package with money, marks, phone and digit normalisers`.

### Task 2: Deterministic ids, code formats and the LAN proof

**Files:**
- Create: `packages/mudarris_api/lib/src/ids/{ids,codes}.dart`, `lib/src/exams/lan_proof.dart`
- Create: `packages/mudarris_api/test/fixtures/id_vectors.json`
- Create: `packages/mudarris_api/tool/gen_id_vectors.mjs`. Run it once from `apps/api` with node and the API's `uuid` dependency. It writes the fixture.
- Test: `test/ids/{ids,codes,lan_proof}_test.dart`

**Interfaces:**
- Produces:
  - `String sessionRowId(SessionKind kind, String studentId, String groupId, String date)`, where `enum SessionKind { attendance, homework }`
  - `String invoiceId(String studentId, String month)`
  - `String calendarRowId(String month)`
  - `String restoreEventId(String commandId, String restoredEventId)`
  - `String examQuestionId(String examId, String bankQuestionId)`
  - `String examResultId(String examId, String studentId)`
  - `String newId()`, which is v7
  - `String? normalizeAccessCode(String input)`. It mirrors `apps/api/src/access-codes/codes.ts` `normalizeCode`: uppercase, strip `-` and whitespace, `I`/`L` become `1`, `O` becomes `0`, and the result must be 12 chars from the alphabet `0123456789ABCDEFGHJKMNPQRSTVWXYZ`.
  - `String formatAccessCode(String c)` gives `XXXX-XXXX-XXXX`.
  - `String? accessCodeFromQr(String payload)` accepts:
    - `https://mudarris.online/k/<code>`, with or without dashes, in any case, ignoring a trailing slash or query;
    - a bare formatted code;
    - a bare raw code.
  - `String accessCodeQrPayload(String code)` gives `https://mudarris.online/k/XXXX-XXXX-XXXX`.
  - `String newCardCode()` gives 8 chars of the same alphabet, using `Random.secure()`.
  - `bool isCardCode(String s)`
  - `String lanProof({required String secretB64url, required int version, required String nonce})`
  - `String lanTicket({required String secretB64url, required int version, required String studentId})` computes `hex(HMAC-SHA256(key, "mudarris-exam-login|v<version>|<studentId lowercase>"))`.
  - `bool constantTimeEquals(String a, String b)`

- [ ] **Step 1: Generate the vectors.**
  - From `apps/api`, run `node ../../packages/mudarris_api/tool/gen_id_vectors.mjs > ../../packages/mudarris_api/test/fixtures/id_vectors.json`.
  - The script imports `uuid`'s `v5` and the namespace constants. It emits 3 cases per id function, using mixed-case inputs, as `{fn, args, expected}`.
- [ ] **Step 2: Write failing tests.**
  - Every vector matches, and upper-case inputs give the same id.
  - `lanProof(secretB64url: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8', version: 1, nonce: 'n-123')` equals `'4b6d19136e131003c9548a6864acdf20594e4f60d2e541e8cc2960adecc4986e'`.
  - `normalizeAccessCode('k7m2-qx9p-abcd')` equals `'K7M2QX9PABCD'`.
  - `normalizeAccessCode('K7M2-QX9P-ABC')` is null.
  - `accessCodeFromQr('https://mudarris.online/k/K7M2-QX9P-ABCD?x=1')` equals `'K7M2QX9PABCD'`.
  - `isCardCode(newCardCode())` holds 1000 times.
  - For `lanTicket`, pin one vector computed with `openssl dgst -sha256 -mac HMAC -macopt hexkey:000102…1f` on `mudarris-exam-login|v1|35fb7514-0876-43c2-b873-091ac91b1a3a`, and record the command in the test comment.
- [ ] **Step 3:** Run, expecting FAIL. **Step 4:** Implement with `package:uuid` v5 and `package:crypto`. The key is the **32 decoded bytes** of the base64url secret (pad before decoding). **Step 5:** Run, expecting PASS.
- [ ] **Step 6:** Commit `feat(api-dart): natural-key ids, access/card code formats, LAN proof and ticket`.

### Task 3: Per-student question set (Dart port with golden vectors)

**Files:**
- Create: `packages/mudarris_api/lib/src/exams/question_set.dart`
- Copy: `apps/api/src/exams/question-set.vectors.json` to `packages/mudarris_api/test/fixtures/question-set.vectors.json`, byte for byte.
- Test: `test/exams/question_set_test.dart`

**Interfaces:**
- Produces `QuestionSet studentQuestionSet({required ExamSettings settings, required List<FrozenQuestion> questions, required String studentId, required int attempt})`, where:
  - `QuestionSet { List<String> questionIds; Map<String, List<int>> optionOrder; int modelNumber; }`
  - `FrozenQuestion { String id; int position; String type; bool isBonus; String difficulty; bool optionsInImage; int optionCount; }`
  - `ExamSettings` mirrors the `exams` feed settings keys: `shuffleQuestions`, `shuffleOptions`, `questionsPerStudent`, `essaysPerStudent`, `smartStudents`, `bonusStudentIds`.
  - `const questionSetAlgorithmVersion = 1;`

- [ ] **Step 1: Write the failing test.**
  - It loads the fixture, asserts `algorithmVersion == 1`, and checks that every case's `expected` equals the output. `optionOrder` is compared as a map, so key order does not matter.
  - A second test, `fixture is identical to the API copy`, runs only when `../../apps/api/src/exams/question-set.vectors.json` exists. It compares bytes, so a drift fails CI.
- [ ] **Step 2:** Run, expecting FAIL. **Step 3:** Implement exactly the rules in `SYNC_PROTOCOL.md` "Per-student question set", using lowercase inputs, `H(parts…)` = sha256 hex of the parts joined by `|`, and comparing by code unit. **Step 4:** Run, expecting PASS (21 cases).
- [ ] **Step 5:** Commit `feat(api-dart): portable per-student question set (21 golden vectors)`.

### Task 4: HTTP core and staff auth client

**Files:**
- Create: `packages/mudarris_api/lib/src/http/{api_client,api_exception,token_provider}.dart`, `lib/src/auth/{staff_auth_api,auth_models}.dart`
- Test: `test/http/api_client_test.dart`, `test/auth/staff_auth_api_test.dart`, using `package:http/testing.dart` `MockClient`.

**Interfaces:**
- Produces:
  - `class ApiException implements Exception { final int status; final String code; final String message; }`. A non-JSON error body gives `code: 'http_<status>'`. A network failure throws `NetworkException`.
  - `abstract class TokenProvider { Future<String?> accessToken(); Future<String?> refreshAfter401(); }`
  - `class ApiClient { ApiClient({required Uri baseUrl, required http.Client http, TokenProvider? tokens, Duration timeout = const Duration(seconds: 20)}); Future<ApiResponse> send(String method, String path, {Object? json, Map<String,String>? query, Map<String,String>? headers, AuthMode auth = AuthMode.staff}); }`
    - `enum AuthMode { none, staff, family }`.
    - On a staff `401` it calls `tokens.refreshAfter401()` once and retries the identical request once.
  - `class StaffAuthApi`:
    - `Future<StaffSession> login(String email, String password, {String? deviceName})`
    - `Future<StaffSession> signup({email, password, displayName, teacherName})`
    - `Future<TokenPair> refresh(String refreshToken)`
    - `Future<void> logout(String refreshToken, {String? pushToken})`
    - `Future<void> changePassword({current, next, refreshToken})`
    - `Future<Claims> me()`
    - `Future<void> requestPasswordReset(String email)`
  - `StaffSession { TokenPair tokens; StaffUser user; TenantRef tenant; bool mustChangePassword; }`
  - `Claims { String userId; String tenantId; String role; List<String> perms; }`. These map from the `sub`, `tid`, `role` and `perms` fields of `GET /auth/me`.
  - `PermissionSet.fromClaims(Claims).has(String perm)`. It is true for every perm when `role == 'owner'`.

- [ ] **Step 1: Failing tests.**
  - `login` posts `{email, password, deviceName}` to `/auth/login` and parses `{accessToken, refreshToken, user:{id,email,displayName}, tenant:{id,displayName}, mustChangePassword}`.
  - A `401 invalid_credentials` throws `ApiException(code: 'invalid_credentials')`.
  - On a 401 the client refreshes once, then retries with the new bearer token.
  - A second 401 propagates and does not loop.
  - A `403 must_change_password` surfaces as `ApiException(code: 'must_change_password')`.
  - `requestPasswordReset` accepts `202`.
  - `toString()` of an exception carrying a token redacts it.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(api-dart): API client with single-retry refresh and staff auth routes`.

### Task 5: Sync wire models, the feed entity decoders, and the staff REST clients

**Files:**
- Create: `packages/mudarris_api/lib/src/sync/{sync_api,command,command_result,changes_page}.dart`
- Create: `lib/src/feed/*.dart` (one per entity in `SYNC_PROTOCOL.md` "Feed entities")
- Create: `lib/src/staff/{staff_api,access_codes_api,alerts_api,reports_api,exam_files_api,devices_api,profile_api}.dart`
- Test: `test/sync/{sync_api,feed_decoders}_test.dart`, `test/staff/staff_rest_test.dart`, `test/fixtures/feed/*.json` (one hand-written realistic `data` object per entity, taken from the doc table)

**Interfaces:**
- Produces:
  - `Command { String commandId; String type; Object payload; String clientTs; Map toJson(); }`
  - `CommandResult { String commandId; CommandStatus status; String? entityId; Map? data; bool replayed; String? code; String? message; }`, where `enum CommandStatus { applied, rejected, retry }`
  - `SyncApi.postCommands(List<Command>) → Future<CommandBatchResult{List<CommandResult> results; int seq}>`
  - `SyncApi.changes({required int after, int limit = 500}) → Future<ChangesPage{List<Change> changes; int next; bool hasMore; String permsKey}>`. A `409 cursor_ahead` throws `CursorAheadException`.
  - `Change { int seq; String entity; String id; ChangeOp op; Map<String,dynamic>? data; }`
  - Typed views, built with `X.fromJson(Map)`:
    - `StudentRow`, `GroupRow`, `LessonRow`, `QuestionRow`, `ExamRow`, `ExamResultRow`;
    - `TeacherProfileRow` (with `billing`), `TeacherLinkRow`;
    - `AttendanceRow`, `HomeworkRow`, `PendingRegistrationRow`;
    - `InvoiceRow`, `InvoiceAdjustmentRow`, `BillingCalendarRow`, `PaymentEventRow`, `StudentCreditRow`, `MoneyConflictRow`.

    Each one keeps `raw`, the original map. Enum fields decode to Dart enums with an `unknown` member and never throw on a new value.
  - REST:
    - `StaffApi.list()/create({email, displayName, role, permissions})/update(id, {role, permissions, status})`. `create` returns `{id, email, initialPassword}`.
    - `AccessCodesApi.show(studentId) → {parent, student}`, `.rotate(studentId, scope) → code`, `.devices(studentId)`, `.revokeDevice(studentId, deviceId)`
    - `AlertsApi.list({before, limit})/seen(upTo)`
    - `ReportsApi.money(month)`
    - `ExamFilesApi.questionsUrl(examId)/essaysUrl(examId)/imageUrls(examId, set, ids)/answerPhotoUploadUrls(examId, photos)/answerPhotoReadUrls(examId, items)/bankImageUploadUrls(...)/bankImageReadUrls(...)/lanSecret()/rotateLanSecret()/resultsSummary(examId)`
    - `DevicesApi.putPushToken(token, {deviceName})/deletePushToken(token)`
    - `ProfileApi.get()/setSlug(slug)`

- [ ] **Step 1: Failing tests.**
  - The command envelope serialises `{"commands":[{"commandId","type","payload","clientTs"}]}`.
  - Results parse all 3 statuses, `replayed`, and an unknown rejection `code: 'foo_bar'`, which stays `rejected`.
  - Each feed fixture decodes, and `InvoiceRow.collected` is `Money`.
  - `ExamRow.status` given `"archived_v9"` gives `ExamStatus.unknown`.
  - `changes(after: 7)` hits `/sync/changes?after=7&limit=500`.
  - A 409 with `{"error":{"code":"cursor_ahead"}}` throws `CursorAheadException`.
  - `rotateLanSecret` without `secret` keys parses with `secret == null`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(api-dart): sync, feed and staff REST wire models`.

### Task 6: `SyncSocket`, the WebSocket nudge client

**Files:**
- Create: `packages/mudarris_api/lib/src/sync/sync_socket.dart`, `lib/src/testing/fake_socket_server.dart` (a `dart:io` `HttpServer` on port 0 that speaks the protocol)
- Test: `test/sync/sync_socket_test.dart`

**Interfaces:**
- Produces:
  - `class SyncSocket { SyncSocket({required Uri wsUrl, required Future<String?> Function() accessToken, required Future<bool> Function() refresh, Duration authTimeout = const Duration(seconds: 5)}); Stream<int> get heads; Future<void> start(); Future<void> stop(); }`
    - `heads` emits `seq` from every `hello` and `changes` frame.
    - A reconnect emits `-1`, meaning "pull now".
  - `FakeSocketServer { Uri get url; void pushChanges(int seq); void closeWith(int code); int authFrames; }`

- [ ] **Step 1: Failing tests.**
  - The first frame is exactly `{"type":"auth","token":"t1"}`.
  - `hello` 5 and then `changes` 9 emit 5 and 9.
  - A `changes` frame before `hello` is still emitted.
  - Close `4401` calls `refresh()` once, reconnects and re-auths with the new token.
  - Close `1011` reconnects with the same token and without refreshing.
  - The backoff sequence for repeated failures is 1, 2, 4, 8, 16, 32, 60, 60 s. Test it through an injectable `Duration Function(int attempt)`, with jitter disabled.
  - The client never sends a second frame after auth.
  - `stop()` closes and does not reconnect.
- [ ] **Step 2:** FAIL. **Step 3:** Implement with `web_socket_channel` `IOWebSocketChannel`. The ping interval is 25 s. **Step 4:** PASS. **Step 5:** Commit `feat(api-dart): sync WebSocket nudge client`.

### Task 7: The in-memory fake staff API, for app tests

**Files:**
- Create: `packages/mudarris_api/lib/src/testing/fake_api.dart`, `fake_sync_server.dart`, and `lib/testing.dart`
- Test: `test/testing/fake_api_test.dart`

**Interfaces:**
- Produces `class FakeApi`. It exposes `http.Client get client` (a `MockClient`) and a `FakeSocketServer`, and implements:
  - `/auth/login|refresh|logout|change-password|me|password-reset/request`. Refresh tokens rotate, and a reused token answers `401 token_reused`.
  - `/sync/commands`: an in-memory store with idempotency by `commandId`, plus `command_id_reused`. It applies these types:
    - `student.create/patch`, `group.create/patch`
    - `attendance.mark/clear`, `homework.mark/clear`
    - `payment.record`, `payment.reopen` (state as a pure function of the event set, counted by `effectiveTs >= lastReopenTs`)
    - `entity.delete`, `profile.patch`, `teacher_link.set/delete`
    - `exam.create/set_status`, `exam_result.submit` (stores and bumps)

    Any other type is `rejected unknown_command`.
  - `/sync/changes`: a compacted feed with `permsKey`. It also has switches:
    - `failNextCommands(int status)`
    - `retryFromIndex(int i)`
    - `setPermsKey(String)`
    - `resetServer()`, which makes the next pull with `after > 0` answer `409 cursor_ahead`
    - `seedEntity(String entity, Map data)`
  - `/students/:id/access-codes`, `/staff`, `/alerts`, `/exams/lan-secret` (+`rotate`), `/exams/:id/questions-url` (it serves the file through a fake signed URL handled by the same client).

  Every route checks `Authorization: Bearer <current access>`, and the fake can expire access tokens with `expireAccess()`.

- [ ] **Step 1: Failing tests.**
  - The same `commandId` with the same payload is `replayed: true`.
  - With a different payload it is `command_id_reused`.
  - `retryFromIndex(1)` gives `[applied, retry, retry]`.
  - Two `payment.record` of `"100.00"` against a net of `"150.00"` give `collected "200.00"`, `overpaid "50.00"` and `status paid`.
  - The feed is compacted: two patches of one student give one entry at the latest seq.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. Keep the fake small: money is only what the teacher tests need, and other commands are recorded but not modelled. **Step 4:** PASS. **Step 5:** Commit `test(api-dart): in-memory fake API for app tests`.

### Task 8: `mudarris_kit`, app-level widgets on top of Phase 0's `mudarris_design`

Phase 0 (`docs/superpowers/plans/2026-12-02-mudarris-phase0-brand-tokens.md`) owns the tokens, the fonts, `MdTheme`, `MdColors`, `MdAccent` and the core widgets: `MdButton`, `MdTextField`, `MdCard`, `MdStatCard`, `MdGoldText`, `MdListRow`, `MdPill`, `MdBottomNav`, `showMdDialog`, `MdEmptyState` and `MdShaddaMark`. **Do not re-create any of them.** This task adds only the widgets that need `mudarris_api` types, which `mudarris_design` must not depend on.

**Files:**
- Create: `packages/mudarris_kit/{pubspec.yaml,analysis_options.yaml,lib/mudarris_kit.dart}`. Its dependencies are `flutter`, plus `mudarris_design` and `mudarris_api` by path.
- Create: `packages/mudarris_kit/lib/src/{amount_text,normalizing_controller,status_pills,stale_banner,skeleton,accent}.dart`
- Test: `packages/mudarris_kit/test/*_test.dart`, plus `test/gallery_test.dart`. The gallery pumps every kit widget under `MdTheme.light()` and `MdTheme.dark()`, RTL `ar`, and expects no overflow and no exception.

**Interfaces:**
- Consumes `MdTheme`, `MdColors`, `MdType`, `MdGoldText`, `MdPill`, `MdPillTone` and `MdAccent` from Phase 0 Tasks 3–5, and `Money` and `normalizeDigits` from Task 1.
- Produces:
  - `AmountText(Money m, {AmountSize size = AmountSize.body, bool hidden = false})`. It renders `m.display()` plus ` ج.م`. `AmountSize.hero` uses `MdGoldText` at `MdType.displayL`, and `hidden` renders `•••`.
  - `NormalizingController.digits()`, `.phone()` and `.money()`. Each is a `TextEditingController` that runs `normalizeDigits` on every change, keeps the caret in place, and for `money` maps `٫` and `،` to `.` and `,`. Pass it to `MdTextField(controller:)`.
  - `invoiceTone(String status) → MdPillTone`:

    | `status` | `MdPillTone` |
    |---|---|
    | `paid` | `ok` |
    | `partial` | `gold` |
    | `pending` | `neutral` |
    | `overdue` | `warn` |
    | `cancelled` | `neutral` |
    | anything else | `neutral` |

  - `attendanceTone`: `present` is `ok`, `late` is `gold`, `absent` is `warn`.
  - `StaleBanner(DateTime? fetchedAt, {String? error})` shows `آخر تحديث: منذ <n> دقيقة` and the error line.
  - `KitSkeleton.line/box`.
  - `MdAccent? accentFromBranding(String? value)`:
    - a value that equals an `MdAccent` name, such as `sapphire`, returns that accent;
    - a `#RRGGBB` value returns the nearest `MdAccent` by RGB distance, which keeps Phase 0's contrast guarantee;
    - null or anything else returns null, which means champagne.

- [ ] **Step 1: Failing tests.**
  - `NormalizingController.money()` given `٢٥٠٫٥` has text `250.5`.
  - `.phone()` given `٠١٠ ١٢٣` has text `010 123`.
  - `AmountText(Money.parse('48250'), hidden: true)` shows no digit.
  - `accentFromBranding('sapphire')` is `MdAccent.sapphire`.
  - `accentFromBranding('#2B4C8D')` is `MdAccent.sapphire`.
  - `accentFromBranding('bogus')` is null.
  - The gallery test reports no overflow.
- [ ] **Step 2:** `cd packages/mudarris_kit && flutter test`, expecting FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(kit): app widgets on mudarris_design (amounts, digit-normalising fields, accents)`.

### Task 9: Brand launcher icons for both apps

**Files:**
- Create: `tool/flutter/apply_brand_icons.sh`
- Test: `tool/flutter/apply_brand_icons.sh --check`

**Interfaces:**
- Consumes the Phase 0 Task 9 exports: `packages/brand/assets/png/icon-1024.png` and `adaptive-{foreground,background,monochrome}-432.png`.
- Produces `apply_brand_icons.sh <app_dir> [--variant teacher|family] [--check]`, which works like this:
  1. It copies the PNGs into `<app_dir>/assets/icon/`.
  2. It writes the `flutter_launcher_icons` section of the app's pubspec:
     - `android: true`, `ios: false`, `min_sdk_android: 24`;
     - `image_path: assets/icon/icon-1024.png`;
     - `adaptive_icon_foreground: assets/icon/adaptive-foreground-432.png`;
     - `adaptive_icon_background: assets/icon/adaptive-background-432.png`;
     - `adaptive_icon_monochrome: assets/icon/adaptive-monochrome-432.png`.
  3. It runs `dart run flutter_launcher_icons`.

  The `family` variant uses the same mark. The two apps are told apart by label only in v1.
  - `--check` exits 0 when every source exists with the right size (`sips -g pixelWidth` gives 1024 or 432), and exits 1 with `Phase 0 brand exports missing: <file>` otherwise.
  - **Interim fallback**, used only when the exports are missing: render `MdShaddaMark` to a 1024 PNG with a small Flutter test-harness script (`tool/flutter/render_interim_icon_test.dart`, using `RepaintBoundary.toImage`) on an `#0A0A0B` background. Replace it as soon as Phase 0 Task 9 lands.

- [ ] **Step 1:** Run `--check` on a tree without the exports: it exits 1 with the message. **Step 2:** Implement. **Step 3:** With the exports present (or the interim render), `--check` exits 0. **Step 4:** Commit `build: shared brand launcher icon script`.

---

## Part B: Teacher app foundation

### Task 10: Scaffold `apps/teacher` (ids, label, icon, env, l10n, RTL, guard tests)

**Files:**
- Create: `apps/teacher` with `flutter create --org online.mudarris --project-name mudarris_teacher --platforms android apps/teacher`, then rename the application id to `online.mudarris.teacher`.
- Modify: `apps/teacher/android/app/build.gradle.kts`:
  - `namespace` and `applicationId` become `online.mudarris.teacher`;
  - `minSdk` becomes 24;
  - the release `signingConfig` reads `android/key.properties`. If that file is missing, a release build **fails** with `GradleException("android/key.properties missing: see docs/RUNBOOK.md#android-signing")`. It never falls back to debug signing.
- Modify: `android/gradle.properties` (`org.gradle.jvmargs=-Xmx2g`) and `AndroidManifest.xml` (`android:label="مدرّس"`, the `INTERNET` permission).
- Create:
  - `lib/app/env.dart`;
  - `lib/app/app.dart` (MaterialApp.router, `locale: Locale('ar')`, `theme: MdTheme.light()`, `darkTheme: MdTheme.dark()`, `themeMode: ThemeMode.system`);
  - `lib/l10n/app_ar.arb` and `app_en.arb`;
  - `l10n.yaml`.
- Run: `tool/flutter/apply_brand_icons.sh apps/teacher --variant teacher` (Task 9). `flutter_launcher_icons` is a dev dependency.
- Test:
  - `test/guards/no_supabase_test.dart`
  - `test/guards/no_badawy_copy_test.dart`
  - `test/guards/no_raw_colors_test.dart`
  - `test/app/env_test.dart`

**Interfaces:**
- Produces `class Env { static const apiBaseUrl; static const webBaseUrl; static const fcmApiKey/fcmAppId/fcmProjectId/fcmSenderId; static bool get pushConfigured; static Uri get wsUrl; static void assertReleaseSafe({required bool isRelease}); }`.
  - `wsUrl` is the API URL with the scheme changed from `https` to `wss` and the path `/sync/ws`.
  - `assertReleaseSafe` throws when `isRelease` is true and the URL is not https.
- The pubspec depends on `mudarris_api`, `mudarris_design` and `mudarris_kit` by `path: ../../packages/...`, plus the Tech Stack packages. For the floors, use the parent_app and student_exam_app versions: flutter_bloc ^9.1.1, go_router ^17.5.0, mobile_scanner ^7.5.0, share_plus ^13.3.1, url_launcher ^6.3.2, firebase_core ^4.15.0, firebase_messaging ^16.7.0, flutter_local_notifications ^22.3.1, fl_chart ^1.2.0. Commit `pubspec.lock`.

- [ ] **Step 1: Failing tests.**
  - The guard tests walk `lib/` and `assets/` with the exact patterns from Global Constraints.
  - `Env.wsUrl` for `https://api.mudarris.online` equals `wss://api.mudarris.online/sync/ws`.
  - `assertReleaseSafe(isRelease: true)` with `http://x` throws.
- [ ] **Step 2:** `cd apps/teacher && flutter test`, expecting FAIL. **Step 3:** Implement. **Step 4:** PASS, then `flutter analyze` is clean.
- [ ] **Step 5:** Commit `feat(teacher): scaffold app (online.mudarris.teacher, RTL Arabic, brand theme, guard tests)`.

### Task 11: Encrypted local DB, one file per tenant

**Files:**
- Create: `apps/teacher/lib/data/db/{db_opener,schema,tables}.dart`
- Test: `test/data/db/{schema,db_opener}_test.dart`, using `sqflite_common_ffi` `inMemoryDatabasePath` through the injectable opener.

**Interfaces:**
- Produces:
  - `abstract class DbOpener { Future<Database> open(String tenantId); }`
    - `SqlCipherDbOpener(SecureKeyStore keys)` is the device implementation. It uses `sqflite_sqlcipher` with `password: hex(key)` and the key from `keys.getOrCreate('db_key_<tenantId>')`, 32 bytes from `Random.secure()`.
    - `FfiDbOpener()` is the test implementation.
  - `Future<DbOpenResult> openTenantDb(DbOpener o, String tenantId)`, where `DbOpenResult { Database db; bool recoveredFromUnreadable; int? lostOutboxCount; }`.
  - `const schemaVersion = 1;`
  - Every feed table stores the full feed `data` as JSON in `data TEXT NOT NULL`, next to `id TEXT PRIMARY KEY` and the listed index columns:

    | Table | Index columns |
    |---|---|
    | `students` | `group_id, name, card_code, status, deleted_at, family_id` |
    | `groups` | `status, sort_order` |
    | `lessons` | (none) |
    | `question_bank` | `lesson_id, deleted_at` |
    | `exams` | `group_id, status` |
    | `exam_results` | `exam_id, student_id` |
    | `teacher_profiles` | (none) |
    | `teacher_links` | `platform` |
    | `attendance` | `student_id, group_id, date` |
    | `homework` | `student_id, group_id, date` |
    | `pending_registrations` | `submitted_at` |
    | `invoices` | `student_id, month, status` |
    | `invoice_adjustments` | `invoice_id, status` |
    | `billing_calendar` | `month` |
    | `payment_events` | `invoice_id, student_id, kind, effective_ts` |
    | `student_credits` | (none) |
    | `money_conflicts` | `student_id, status` |

    Every feed table also has `pending INTEGER NOT NULL DEFAULT 0`. `pending = 1` marks a local projection that the server has not confirmed.
  - Local-only tables:
    - `outbox(seq INTEGER PRIMARY KEY AUTOINCREMENT, command_id TEXT UNIQUE NOT NULL, type TEXT, payload TEXT, client_ts TEXT, created_at INTEGER, sent_at INTEGER NULL, attempts INTEGER DEFAULT 0, quarantined INTEGER DEFAULT 0)`
    - `command_log(command_id PRIMARY KEY, type, payload, status, code, message, at, acknowledged INTEGER DEFAULT 0)`, which holds rejections and expiries for the UI
    - `sync_state(key PRIMARY KEY, value)`, with the keys `cursor`, `perms_key`, `user_id`, `tenant_id`, `last_pull_at`
    - `exam_files(hash PRIMARY KEY, exam_id, set_name, body, fetched_at)`
    - `exam_images(exam_id, image_id, bytes BLOB, PRIMARY KEY(exam_id, image_id))`
    - `lan_exam_state(exam_id PRIMARY KEY, data)`
    - `answer_photos(photo_id PRIMARY KEY, exam_id, student_id, bytes BLOB, content_type, uploaded INTEGER DEFAULT 0)`
    - `whatsapp_templates(id PRIMARY KEY, data)`
    - `local_prefs(key PRIMARY KEY, value)`

- [ ] **Step 1: Failing tests.**
  - The schema creates every table and index.
  - `openTenantDb('t1')` and `openTenantDb('t2')` give different files.
  - A file that throws `file is not a database` on open is renamed `*.unreadable-<epoch>`, a fresh DB is created, and `recoveredFromUnreadable` is true. This covers Review Focus 5. The test simulates it with an opener that throws `DatabaseException('file is not a database')` on the first call.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): encrypted per-tenant SQLite schema v1`.

### Task 12: Session, token manager, login screens and the PIN lock

**Files:**
- Create: `apps/teacher/lib/data/session/{session_store,token_manager,pin_lock}.dart`
- Create: `lib/features/auth/{login_page,signup_page,change_password_page,forgot_password_page,pin_lock_page}.dart`, `lib/features/auth/auth_cubit.dart`
- Test: `test/data/session/{token_manager,session_store,pin_lock}_test.dart`, `test/features/auth/auth_cubit_test.dart` (against `FakeApi`)

**Interfaces:**
- Consumes `StaffAuthApi`, `TokenProvider`, `openTenantDb` and `Outbox.count()` (Task 13; stub it until then).
- Produces:
  - `SessionStore` keeps `refreshToken`, `user`, `tenant` and `pushToken` in secure storage under the prefix `session_`.
  - `class TokenManager implements TokenProvider`. Concurrent `refreshAfter401()` callers share one in-flight future. It persists the new refresh token before it returns the access token. On `token_reused` or `invalid_token` it emits `SessionExpired` on `Stream<AuthEvent> events`.
  - `AuthCubit` has the states `signedOut`, `mustChangePassword`, `locked`, `ready(Claims, StaffUser, TenantRef)` and `expired(reason)`, and these methods:
    - `login(email, password)`;
    - `signup(...)`;
    - `logout({bool force = false})`, which throws `OutboxNotEmpty(count)` unless `force`;
    - `changePassword`;
    - `requestReset`.
  - Login with a non-empty outbox for a different `user_id` in the same tenant DB is refused with `AuthFailure.otherUserPending(displayName)`, before any token is stored.
  - `PinLock`:
    - `set(String pin)`, for 4–6 digits;
    - `verify(String) → PinResult {ok, wrong(remaining), lockedOut}`;
    - 5 wrong tries mean `lockedOut`, which requires a password login;
    - the PIN is stored as `sha256(salt + pin)` with a 16-byte random salt;
    - the lock screen shows on resume after 5 min in the background, only when a PIN is set.
  - The device name sent at login is `"<manufacturer> <model>"`, from `device_info_plus`.

- [ ] **Step 1: Failing tests.**
  - Two concurrent 401s make exactly 1 refresh call.
  - The refresh token is persisted before the access token is returned (the store records the write order).
  - `token_reused` emits `SessionExpired` and leaves the outbox untouched.
  - `logout()` with an outbox of 2 throws `OutboxNotEmpty(2)`, and `force: true` succeeds and sends `pushToken`.
  - A different user's login with a pending outbox is refused (Review Focus 1).
  - `mustChangePassword: true` routes to change-password, and after the change the push token is re-registered.
  - The pin lockout comes after 5 tries.
- [ ] **Step 2:** FAIL. **Step 3:** Implement, then port the login UI layout from `~/Projects/DM/apps/tutoring_app/lib/features/auth/` onto `mudarris_design` widgets. The forgot-password screen only posts the request and then shows `إذا كان البريد مسجلاً، ستصلك رسالة لإعادة تعيين كلمة المرور.` **Step 4:** PASS. **Step 5:** Commit `feat(teacher): staff login, single-flight refresh, PIN app lock`.

### Task 13: Outbox and `SyncEngine` (the send side)

**Files:**
- Create: `apps/teacher/lib/data/sync/{outbox,command_specs,sync_engine,photo_upload_queue}.dart`
- Test: `test/data/sync/{outbox,sync_engine}_test.dart`

**Interfaces:**
- Consumes `SyncApi`, `Database` and `TokenManager`.
- Produces:
  - `class CommandSpec { final String type; final String? permission; final Future<void> Function(Transaction tx, Map<String, dynamic> payload, String commandId) applyLocal; }`. `applyLocal` must be idempotent. The `kCommandSpecs` registry lists every type the app sends; each feature task adds its own.
  - `class Outbox`:
    - `Future<String> enqueue(String type, Map<String,dynamic> payload, {DateTime? now})`. In one transaction it inserts the outbox row, runs `applyLocal`, and returns the `commandId`.
    - `Future<int> count()`
    - `Future<List<OutboxEntry>> pending()`
    - `Future<void> supersedeUnsent(bool Function(OutboxEntry) match)`. This deletes only rows with `sent_at IS NULL`. It is used only for LAN `in_progress` snapshots (Task 30).
  - `class SyncEngine { Future<SendReport> flush(); }`. It takes batches of up to 100 entries whose JSON body stays under 450 000 bytes, setting `sent_at` before the POST. Then:
    - `applied` or `rejected`: delete the outbox row and write `command_log`. Rejected entries show in the UI.
    - `retry`: stop, keep that row and every later one, and back off 2^n s up to a 300 s cap.
    - `401`, after the client's single retry: stop, and wait for re-login.
    - `5xx`, timeout or `429`: resend the identical batch after backoff.
    - `413`: split the batch in half, recursively.
    - `400`: mark the batch `quarantined = 1`, log it, and continue with the next entries.
    - Rows with `created_at` older than 90 days and `sent_at IS NULL` go to `command_log` with status `expired` and are deleted before sending.
    - A command whose payload lists `photoIds` that are not uploaded yet stops the batch at that command, until `PhotoUploadQueue.drain()` uploads them.
  - `Stream<SyncStatus> status`, with `{pending, sending, lastError, rejectedUnacknowledged}`.
  - `class PhotoUploadQueue { Future<int> drain(); Future<bool> isUploaded(String photoId); }`. `drain` uploads every `answer_photos` row with `uploaded = 0`: it asks `answerPhotoUploadUrls` for at most 50 at a time, PUTs each with exactly the returned headers, and then sets `uploaded = 1`. A failed PUT leaves the row for the next drain.

- [ ] **Step 1: Failing tests** against `FakeApi`:
  - 3 queued commands are sent in order, the outbox empties, and their `applyLocal` effects are visible.
  - `retryFromIndex(1)` keeps entries 2 and 3 with the same `commandId`s, and the resend is byte-identical (compare JSON).
  - A 500 followed by success resends the same batch: the fake sees one application and one replay.
  - A 413 splits the batch.
  - A 400 quarantines.
  - An entry 91 days old expires and is never sent.
  - A rejected `forbidden` lands in `command_log`.
  - `supersedeUnsent` never deletes a row with `sent_at` set.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): command outbox and sync engine (protocol outbox rules)`.

### Task 14: `FeedApplier` and `SyncCoordinator` (the pull side and the nudge)

**Files:**
- Create: `apps/teacher/lib/data/sync/{feed_applier,sync_coordinator}.dart`
- Test: `test/data/sync/{feed_applier,sync_coordinator}_test.dart`

**Interfaces:**
- Consumes `SyncApi.changes`, `SyncSocket`, `kCommandSpecs` and `Outbox`.
- Produces:
  - `class FeedApplier { Future<PullReport> pullAll(); }`. For each page, in one transaction:
    - upsert or delete the rows, mapping index columns from the entity spec and setting `pending = 0`;
    - store `cursor = next` and `perms_key`;
    - then re-run `applyLocal` for every outbox entry in `seq` order.

    It loops while `hasMore`. If `permsKey` differs from the stored value, or the server answers `CursorAheadException`, it deletes every feed table's rows, sets the cursor to 0 and pulls again; the outbox is kept and re-projected. Unknown entities are skipped.
  - `const kFeedTables = <String, FeedTableSpec>{...}`, one per entity in the Task 11 table.
  - `class SyncCoordinator`:
    - `start()`: socket heads greater than the cursor, or `-1`, trigger `pullAll()`; a 60 s timer and app resume do too. After every `flush()` it pulls.
    - `stop()`
    - `syncNow()`
    - `Stream<SyncStatus>`
    - It runs only one `flush` or pull at a time, and coalesces triggers.

- [ ] **Step 1: Failing tests.**
  - Review Focus 2, end to end against `FakeApi`: device B's patch, then device A's pending patch, then A pulls. The row shows both changes and `pending = 1`. After A's flush and pull, `pending = 0`.
  - A `permsKey` change wipes the feed rows and keeps the outbox.
  - `cursor_ahead` resets the cursor.
  - An unknown entity `"widgets"` is skipped and the cursor advances.
  - A socket `changes 12` with cursor 10 triggers exactly one pull, even when 3 frames arrive within 100 ms.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): feed applier with pending re-projection, WebSocket-nudged pulls`.

### Task 15: App shell, navigation, sync status and the permission-aware UI

**Files:**
- Create:
  - `apps/teacher/lib/app/{router,di}.dart`
  - `lib/features/shell/shell_page.dart`, which hosts `MdBottomNav` with the tabs الرئيسية · الطلاب · المجموعات · الحسابات · المزيد
  - `lib/features/sync/{sync_status_page,sync_badge}.dart`
  - `lib/app/permission_gate.dart`
- Test: `test/features/sync/sync_status_page_test.dart`, `test/app/permission_gate_test.dart`

**Interfaces:**
- Produces:
  - `PermissionGate(perm: 'collect_payments', child: …)`, which renders nothing without the permission.
  - A `context.can(String perm)` extension.
  - The `SyncBadge` app-bar indicator:
    - gold dot: sending;
    - brick dot: unacknowledged rejections;
    - a number: pending count.
  - `SyncStatusPage` lists:
    - pending commands, by Arabic action label from `commandLabelAr(type)`;
    - rejected and expired commands with `rejectionMessageAr(code)`. Unknown codes fall back to `تعذّر تنفيذ العملية (<code>)`;
    - an "acknowledge" button per entry;
    - the last pull time;
    - a "sync now" button.
- The rejection messages are fixed:

  | Code | Message |
  |---|---|
  | `forbidden` | ليس لديك صلاحية لهذه العملية |
  | `not_found` | العنصر غير موجود أو تم حذفه |
  | `entity_deleted` | تم حذف هذا العنصر |
  | `validation_failed` | بيانات غير صالحة |
  | `already_exists` | موجود بالفعل |
  | `invalid_transition` | لا يمكن تغيير الحالة بهذا الشكل |
  | `invoice_has_payments` | لا يمكن إلغاء فاتورة عليها مدفوعات |
  | `insufficient_credit` | الرصيد غير كافٍ |
  | `exceeds_remaining` | المبلغ أكبر من المتبقي |
  | `net_would_be_negative` | الصافي سيصبح بالسالب |
  | `adjustment_not_open` | تم البت في هذا التعديل بالفعل |
  | `conflict_not_open` | تم حل هذا التعارض بالفعل |
  | `not_billable` | لا يوجد ما يُحاسب عليه لهذا الشهر |

- [ ] **Step 1: Failing widget tests.**
  - A rejected `payment.record` with code `forbidden` shows `ليس لديك صلاحية لهذه العملية`.
  - An unknown code `zzz` shows the fallback with `zzz`.
  - A cashier's claims hide the exams tab entry under المزيد.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): app shell, permission gate, sync status page`.

### Task 16: Teacher profile as config, and `TeacherCopy`

**Files:**
- Create: `apps/teacher/lib/data/repos/profile_repository.dart`, `lib/core/teacher_copy.dart`, `lib/core/egypt_defaults.dart`
- Test: `test/core/teacher_copy_test.dart`, `test/data/repos/profile_repository_test.dart`

**Interfaces:**
- Produces:
  - `ProfileRepository.watch() → Stream<TeacherProfileRow?>`
  - `ProfileRepository.patch(Map<String,dynamic> fields)`. It enqueues `profile.patch` with the fields flat, as the contract asks, including `billingMode`, `billDay` and the other billing fields. Its `applyLocal` merges them, nesting billing keys under `billing`.
  - `ProfileRepository.setLink(platform, url)` and `.deleteLink(platform)`, which enqueue `teacher_link.set` and `teacher_link.delete`.
  - `ProfileRepository.setSlug(slug)` calls REST `PUT /profile/slug`. It needs to be online.
  - `class TeacherCopy { TeacherCopy(TeacherProfileRow p); String get title; String get titleWithName; String get the; }`:

    | Honorific | `title` |
    |---|---|
    | `mister` | `مستر` |
    | `ustaz` | `أستاذ` |
    | `miss` | `مس` |
    | `ustaza` | `أستاذة` |

    `the` is the definite form: `المستر`, `الأستاذ`, `المس`, `الأستاذة`. It is the only place these strings exist.
  - `EgyptDefaults`:
    - `stages`: `primary`, `preparatory`, `secondary`;
    - `grades`: the 12 keys in contract order, with these labels:

      | Key | Label |
      |---|---|
      | `1st_primary` | الصف الأول الابتدائي |
      | … | … |
      | `3rd_secondary` | الصف الثالث الثانوي |

    - `terms`: `term1` is الترم الأول, `term2` is الترم الثاني;
    - `timezone`: `Africa/Cairo`;
    - `currencyLabel`: `ج.م`.

- [ ] **Step 1: Failing tests.**
  - `TeacherCopy` with `ustaza` gives `the == 'الأستاذة'`.
  - `patch({'billDay': 25})` enqueues a `profile.patch` with payload `{"fields":{"billDay":25}}`, and the local row's `billing.billDay` is 25 before any sync.
  - Every grade key ends with `_<stage>`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): teacher profile config and honorific-aware copy`.

### Task 17: Settings screens and first-run onboarding

**Files:**
- Create: `apps/teacher/lib/features/settings/{settings_page,profile_settings_page,teaching_settings_page,billing_rules_page,exemption_reasons_page,notifications_settings_page,links_page,lan_exam_settings_page,staff_settings_entry}.dart`, `lib/features/onboarding/onboarding_flow.dart`
- Port layout from: `~/Projects/DM/apps/tutoring_app/lib/features/settings/presentation/pages/{settings_page,teacher_links_page,billing_calendar_page}.dart`, dropping the Badawy hard-codes, the "load demo data" button and the Telegram section.
- Test: `test/features/settings/*_test.dart`, `test/features/onboarding/onboarding_flow_test.dart`

**Interfaces:**
- Consumes `ProfileRepository`, `TeacherCopy`, `EgyptDefaults` and `ExamFilesApi.rotateLanSecret`.
- Produces:
  - Screens that edit exactly the `profile.patch` fields:
    - `displayName`, `honorific` (choosing it also sets `gender`), `subjects` (chips, max 30), `gradesTaught`;
    - `contactPhone`, `slogan`, `bio`, `registrationOpen`;
    - `dailySummaryEnabled` / `dailySummaryHour`;
    - quiet hours: both or none, and different;
    - billing (`billingMode`, `billDay` 1..28, `halfMonthThreshold` 1..28, `graceDays` 0..27, `siblingDiscountPercent` 0..100 with ≤ 2 decimals);
    - `exemptionReasons`: key `^[a-z0-9_]{1,32}$`, generated from the label as `reason_<n>` when the label is Arabic, and label 1..100.
  - The slug editor is online-only.
  - The LAN secret page shows the current version and a rotate button, with `manage_settings`.
  - Onboarding: the owner's first login, when `profile.subjects` is empty, walks through 3 steps:
    1. name and honorific;
    2. subjects and grades;
    3. billing defaults, pre-filled with bill day 25, half-month 15, grace 5, sibling 50% and mode monthly.

- [ ] **Step 1: Failing tests.**
  - Choosing `miss` sends `gender: 'female'`.
  - Quiet hours with only a start show `اختر بداية ونهاية مختلفتين` and enqueue nothing.
  - A `siblingDiscountPercent` input of `١٢٫٥` sends `12.5`.
  - Onboarding finishes with one `profile.patch` holding all the step fields.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): settings and onboarding replace every Badawy hard-code`.

---

## Part C: Daily-work features

Each feature task follows the same pattern:
- a repository reads the feed tables, decoding `data` into the `mudarris_api` row types;
- writes go through `Outbox.enqueue` with a `CommandSpec`, registered in `kCommandSpecs`, whose `applyLocal` writes the projection with `pending = 1`;
- the bloc and pages are ported from the named Badawy files onto `mudarris_design` and `mudarris_kit`. Money input uses `MdTextField(controller: NormalizingController.money())`, and phones use `.phone()`.

Port a Badawy test only when the logic it tests survives unchanged.

### Task 18: Groups

**Files:**
- Create: `apps/teacher/lib/data/repos/groups_repository.dart`, `lib/features/groups/**`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/groups/presentation/**`. The QR sticker PDF goes to Later L4.
- Test: `test/data/repos/groups_repository_test.dart`, `test/features/groups/group_form_test.dart`

**Interfaces:**
- Produces:
  - `GroupsRepository.watchAll({bool includeArchived})`
  - `.create(GroupDraft)`, which enqueues `group.create` with `id: newId()`
  - `.patch(id, fields)`, which enqueues `group.patch`
  - `.archive(id)`, which enqueues `group.patch {status:'archived'}`
  - `.delete(id)`, which enqueues `entity.delete {entity:'group'}`
  - `GroupDraft` fields are exactly the `group.create` contract fields: `name` (1..200), `subject` (1..100), `stage`, `gradeYear` (must end in `_<stage>`), `schedule` (≤ 14 items of `{day, time HH:MM, durationMinutes 15..480, location?}`), `maxStudents` (1..10000), `billingMode`, `pricePerMonth` and `pricePerSession` (`Money`), `isOnline`, `color` (`#RRGGBB` uppercase hex or null; never a Flutter ARGB int) and `sortOrder` (0..100000). The default for a subject is the teacher's first `profile.subjects` entry.
- [ ] **Step 1: Failing tests.**
  - `create` enqueues a payload whose keys are a subset of the contract's, and the money is a 2-decimal string.
  - The group shows in `watchAll` immediately, with pending set.
  - A deleted group (`status: deleted` from the feed) is hidden.
  - A colour picked as `Color(0xFF2F7D5B)` is sent as `"#2F7D5B"`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): groups on commands`.

### Task 19: Students (list, form, detail, siblings, access codes)

**Files:**
- Create: `apps/teacher/lib/data/repos/{students_repository,access_codes_repository}.dart`, `lib/features/students/**`
- Port from:
  - `~/Projects/DM/apps/tutoring_app/lib/features/students/presentation/pages/{students_list_page,student_form_page,student_detail_page}.dart`. The 3165-line detail page is split into tab widgets: profile, attendance, homework, money, exams and family access.
  - `widgets/select_brother_dialog.dart`
- Test: `test/data/repos/students_repository_test.dart`, `test/features/students/{student_form,family_access_tab}_test.dart`

**Interfaces:**
- Produces:
  - `StudentsRepository.watch({groupId, query, status})`. Search matches the name (Arabic normalised: strip diacritics, unify `أإآ` to `ا`, `ة` to `ه`, `ى` to `ي`), the phone or the card code.
  - `.create(StudentDraft)`:
    - it enqueues `student.create` with `id: newId()` and `cardCode: newCardCode()`;
    - when the applied result carries `data.cardCode`, the feed row brings the replacement, and the UI shows the feed value.
  - `.patch(id, fields)`
  - `.delete(id)`, which enqueues `entity.delete {entity:'student'}`
  - `.siblings(familyId)`
  - `.linkSibling(a, b)`. It reuses `a.familyId`, or a `newId()`, and patches both.
  - `AccessCodesRepository` (online, `manage_access_codes`):
    - `codes(studentId) → {parent, student}`
    - `rotate(studentId, scope)`
    - `devices(studentId)`
    - `revoke(studentId, deviceId)`
  - `shareCodesViaWhatsApp(student, codes, TeacherCopy)` opens `https://wa.me/2<parentPhone without leading 0>?text=<urlencoded>`. The text is:

    ```
    كود متابعة <studentName> مع <titleWithName>: <XXXX-XXXX-XXXX>
    حمّل تطبيق مدرّس للعائلة وامسح الكود أو اكتبه.
    ```

    For the student code, «كود الطالب» replaces «كود متابعة». With no parent phone, it opens `https://wa.me/?text=`.
- [ ] **Step 1: Failing tests.**
  - The form with phone `٠١٠١٢٣٤٥٦٧٨` and an empty parent phone enqueues `phone: '01012345678'` and `parentPhone: null` (Review Focus 3).
  - `cardCode` matches `^[0-9A-HJKMNP-TV-Z]{8}$`.
  - A search for `احمد` finds `أحمد`.
  - The wa.me URL for parent phone `01012345678` starts with `https://wa.me/201012345678?text=`.
  - The family access tab hides itself without `manage_access_codes`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): students on commands, siblings, family access codes`.

### Task 20: Attendance (QR at the door and roll call)

**Files:**
- Create: `apps/teacher/lib/data/repos/attendance_repository.dart`, `lib/features/attendance/**`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/attendance/presentation/pages/attendance_page.dart`, `widgets/missing_attendance_banner.dart`, and the scanner flow. Drop `data/reminders` push reminders; they go to Later L5.
- Test: `test/data/repos/attendance_repository_test.dart`, `test/features/attendance/scan_flow_test.dart`

**Interfaces:**
- Produces:
  - `AttendanceRepository.mark({studentId, groupId, date, status, notes})` enqueues `attendance.mark`. The local id is `sessionRowId(attendance, …)`.
  - `.clear({studentId, groupId, date})`
  - `.forSession(groupId, date)`
  - `ScanResolver.resolve(String qrPayload) → StudentRow?`. It matches by card code (`isCardCode`, case-insensitive) and rejects anything else with `هذا ليس كارت طالب`.
- [ ] **Step 1: Failing tests.**
  - Marking twice offline gives one local row (a natural-key upsert) and two outbox entries, sent in order.
  - Scanning an access-code URL is rejected with the message.
  - A `date` of tomorrow plus 1 is refused in the UI before enqueueing, with `لا يمكن التسجيل لتاريخ بعد الغد`. The tenant today comes from the profile timezone.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): attendance with QR scan and roll call`.

### Task 21: Homework

**Files:**
- Create: `apps/teacher/lib/data/repos/homework_repository.dart`, `lib/features/homework/**`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/homework/presentation/**`
- Test: `test/data/repos/homework_repository_test.dart`

**Interfaces:**
- Produces `HomeworkRepository.mark/clear/forSession`, the twin of attendance with `SessionKind.homework`. The statuses are `not_submitted`, `done`, `not_done` and `late`.
- [ ] **Step 1: Failing test.** The ids differ between attendance and homework for the same key, and marking `late` enqueues `homework.mark` with `status: 'late'`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): homework marking`.

### Task 22: Money I (invoices, collect payment, pending display, overdue)

**Files:**
- Create: `apps/teacher/lib/data/repos/money_repository.dart`, `lib/features/money/{invoices_page,unpaid_page,student_money_tab,collect_payment_sheet,receipt_share}.dart`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/invoices/presentation/{pages/invoices_list_page,pages/unpaid_list_page,widgets/invoice_card,unpaid_filter}.dart`.
- Do **not** port `generate_invoices_usecase.dart` or `invoice_payment_ledger.dart`. The server generates and derives invoices.
- Test: `test/data/repos/money_repository_test.dart`, `test/features/money/collect_payment_sheet_test.dart`

**Interfaces:**
- Produces:
  - `MoneyRepository.invoices({month, studentId, statuses})`
  - `InvoiceView { InvoiceRow row; Money pendingCollected; Money displayCollected; Money displayRemaining; bool overdue; }`:
    - `pendingCollected` is the sum of local `payment_events` with `pending = 1` for this invoice;
    - `displayCollected` is `row.collected + pendingCollected`;
    - `displayRemaining` is `max(0, row.net - displayCollected)`;
    - `overdue` follows `SYNC_PROTOCOL.md` "Deriving state on the device", with today in the tenant's timezone.
  - A pending payment for a month with no invoice row shows as `InvoiceView.placeholder(studentId, month)`, using `invoiceId(studentId, month)`.
  - `.collect({studentId, month, amount, method, note})` enqueues `payment.record` with exactly `studentId`, `month` (`YYYY-MM`, from `2020-01` to the tenant month + 2), `amount` (money string, greater than 0 and at most `1000000.00`), `method` (`cash`, `instapay`, `wallet` or `other`; default `cash`) and `note` (≤ 500, omitted when empty). `applyLocal` inserts a `payment_events` row with `id = commandId`, `kind = 'payment'`, `pending = 1` and `effective_ts = clientTs`.
  - `shareReceiptWhatsApp(...)` uses a wa.me text with the student, month, amount, the remaining balance and `TeacherCopy.titleWithName`.
- [ ] **Step 1: Failing tests.**
  - An amount input of `٢٥٠٫٥٠` enqueues `amount: '250.50'` (Review Focus 3).
  - An amount of 0 or above `1000000.00` is refused in the sheet.
  - A collect offline gives `displayCollected = server + pending`, and after flush and pull `pending = 0` and the server value includes it.
  - An offline collect works when the tenant is suspended: there is no client-side block.
  - `overdue` is true for `pending` when today is greater than `dueOn + graceDays`, and false for `paid` and `cancelled`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): invoices and payment collection with pending overlay`.

### Task 23: Money II (reopen, conflicts, adjustments, credit, invoice edits, calendar, month report)

**Files:**
- Modify: `apps/teacher/lib/data/repos/money_repository.dart`
- Create: `lib/features/money/{reopen_dialog,conflicts_page,adjustments_page,credit_sheet,invoice_actions,billing_calendar_page,money_report_page}.dart`
- Port from: `.../invoices/presentation/pages/{revenue_report_page,overdue_list_page}.dart` and `settings/.../billing_calendar_page.dart`
- Test: `test/data/repos/money_repository_reopen_test.dart`, `test/features/money/conflicts_page_test.dart`

**Interfaces:**
- Produces:
  - `.reopen(invoiceId, {reason})` enqueues `payment.reopen` with:
    - `seenEventIds` = every displayed counted `payment` or `credit` event of the invoice, including the device's pending outbox payments by `commandId`;
    - `seenCollected = displayCollected`.

    If the seen list cannot be built, for example when there is no `view_payments`, the action is disabled.
  - `.resolveConflict(id, resolution)`, which enqueues `money_conflict.resolve`
  - `.confirmAdjustment/.dismissAdjustment`
  - `.applyCredit/.refundCredit`
  - `.createInvoice/.cancelInvoice/.uncancelInvoice/.adjustInvoice`
  - `.setCalendar(month, percent)`, which enqueues `billing_calendar.set`
  - `.monthReport(month)`, which is online REST `GET /reports/money?month=`

  Every payload follows its contract section.
- [ ] **Step 1: Failing tests.**
  - A reopen right after an offline collect lists that collect's `commandId` in `seenEventIds` (Review Focus 1 and 2).
  - Two fake devices each collect `100.00` on a net of `150.00`. After sync, the conflicts page shows one `overpayment` of `50.00` with the actions "acknowledge" and "refund".
  - `cancelInvoice` on an invoice with collected money greater than 0 shows a confirm. A server `invoice_has_payments` rejection shows its Arabic message.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): reopen with seen events, conflicts, adjustments, credit, calendar, month report`.

### Task 24: Pending registrations and staff alerts

**Files:**
- Create: `apps/teacher/lib/data/repos/registrations_repository.dart`, `lib/features/registrations/**`, `lib/features/alerts/{alerts_bell,alerts_page}.dart`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/pending_registrations/presentation/**`
- Test: `test/features/registrations/convert_test.dart`, `test/features/alerts/alerts_page_test.dart`

**Interfaces:**
- Produces:
  - `.convert(registrationId, StudentDraft)`. It enqueues `pending_registration.convert` with `student` prefilled from the registration: `name`, `phone`, `parentPhone`, and `exemptionReason`. The teacher picks the group.
  - `.dismiss(id)`
  - `AlertsRepository.list({before})` and `.seen(upTo)`, over online REST. The bell shows `unseen`.
- [ ] **Step 1: Failing tests.**
  - Convert removes the registration locally (pending) and creates a pending student.
  - The alerts page marks seen up to the newest item on open.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): registrations inbox and staff alerts`.

### Task 25: Staff management (assistants)

**Files:**
- Create: `apps/teacher/lib/features/staff/{staff_list_page,staff_form_page,initial_password_sheet}.dart`
- Port the permission tick list and presets from: `~/Projects/DM/apps/tutoring_app/lib/features/employees/presentation/**`
- Test: `test/features/staff/staff_form_test.dart`

**Interfaces:**
- Consumes `StaffApi`. It is online-only and requires `manage_employees`.
- Produces:
  - Role presets mirror `apps/api/src/permissions/role-presets.ts` exactly: supervisor, cashier and assistant. The permission labels in Arabic cover all 24 permissions.
  - Create shows `initialPassword` **once**, with a copy button and a wa.me share. The text:

    ```
    تم إضافتك مساعدًا في مدرّس. البريد: <email> كلمة المرور المؤقتة: <pw> حمّل تطبيق مدرّس وسجّل الدخول، وسيُطلب منك تغيير كلمة المرور.
    ```

    The password is never stored.
  - Disable or enable through `status`.
- [ ] **Step 1: Failing tests.**
  - Choosing `cashier` ticks exactly the preset's permissions.
  - The initial password sheet is not reachable again after it is closed.
  - Offline shows `يتطلب اتصالاً بالإنترنت`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): assistants management`.

### Task 26: Question bank and lessons

**Files:**
- Create: `apps/teacher/lib/data/repos/question_bank_repository.dart`, `lib/features/question_bank/**`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/question_bank/presentation/**`. Excel import goes to Later L2.
- Test: `test/data/repos/question_bank_repository_test.dart`, `test/features/question_bank/question_form_test.dart`

**Interfaces:**
- Produces:
  - `.createLesson/.patchLesson/.deleteLesson`. On `lesson.create` with `data.canonicalId`, the local lesson row is re-keyed to the canonical id, and the outbox payloads that reference the old id are left alone: the server keeps an alias.
  - `.createQuestion/.patchQuestion/.deleteQuestion`. The payloads follow the contract `question.create`: types `mcq`, `numeric` and `essay`; `correctOptions` with the first as primary; `acceptedAnswers`; `optionsInImage`.
  - `.uploadImage(bytes, contentType) → imageId`. It is online, uses `bankImageUploadUrls`, and does a signed PUT with exactly the returned headers. It is limited to 2 097 152 bytes, so images are re-encoded to JPEG quality 80, max side 1600 px, before upload.
- [ ] **Step 1: Failing tests.**
  - An MCQ with 4 options and correct `[2, 0]` enqueues `correctOptions: [2, 0]`.
  - A 3 MB image is downscaled to 2 097 152 bytes or less before the PUT.
  - Lesson re-keying keeps the questions linked.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): question bank and lessons`.

### Task 27: Exam authoring and control

**Files:**
- Create: `apps/teacher/lib/data/repos/exams_repository.dart`, `lib/features/exams/{exams_list_page,exam_form_page,exam_questions_picker,exam_control_page}.dart`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/exams/presentation/**`, keeping random, smart, bonus and participant subsets. Replace `exam_permissions.dart`, which failed open, with `PermissionGate`.
- Test: `test/data/repos/exams_repository_test.dart`, `test/features/exams/exam_form_test.dart`

**Interfaces:**
- Produces:
  - `.create(ExamDraft)`, which enqueues `exam.create` with the settings keys exactly as in the contract table.
  - `.patch`
  - `.setQuestions(examId, List<ExamQuestionPick> picks)` enqueues `exam.set_questions` with `{examId, questions: [{bankQuestionId, marks?, bonus?}]}`: 0..300 distinct picks in exam order, and `marks` as a marks string greater than 0. It is allowed only in `draft` or `ready`. The UI warns `سيتم إلغاء أي تصحيح سابق لمفتاح الإجابة` when the exam has `exam.regrade` history, because a new snapshot discards earlier regrades.
  - `.setStatus(examId, status)`. The UI offers only the allowed transitions: `draft↔ready`, `ready→running`, `running↔paused`, `running|paused→finished`, `finished→running`, and for paper exams `ready→finished`.
  - `.delete`
  - `.regrade(examId, questionId, action, {correctOptions, acceptedAnswers})`
- [ ] **Step 1: Failing tests.**
  - The status menu for `ready` shows exactly `draft` and `running` (plus `finished` for paper).
  - `essayGraders` lists only active staff.
  - A cashier, who lacks `create_exams`, cannot reach the form.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): exam authoring and status control`.

### Task 28: Results, paper entry, bonus, approval and essay grading

**Files:**
- Create: `apps/teacher/lib/features/exams/{results_page,result_detail_page,paper_entry_page,essay_grading_page}.dart`, `lib/data/repos/exam_files_repository.dart`
- Port from: `.../exams/presentation/pages/*results*`, `*essay*` and `*paper*` (find them under `~/Projects/DM/apps/tutoring_app/lib/features/exams/presentation/pages/`)
- Test: `test/data/repos/exam_files_repository_test.dart`, `test/features/exams/essay_grading_test.dart`

**Interfaces:**
- Produces:
  - `ExamFilesRepository.questions(examId) → ExamQuestionFile` and `.essays(examId)`:
    - it serves the local `exam_files` row when its `hash` equals the exam row's `questionsHash` or `essaysHash`;
    - otherwise it fetches the signed URL, verifies `sha256(canonical JSON without hash) == hash`, and stores the file;
    - on a mismatch it throws `ExamFileIntegrityError`.
  - `.images(examId, set, ids)`
  - `.answerPhotoUrls(...)`
  - Commands: `essay.grade`, `exam_result.approve`, `exam_result.set_bonus` and `exam_result.record_paper`, each with its contract payload.
  - `modelNumber` from `studentQuestionSet` is shown on paper entry.
  - Results summary is REST `GET /exams/:id/results/summary`.
- [ ] **Step 1: Failing tests.**
  - A file whose body was tampered with raises `ExamFileIntegrityError`.
  - The cached file is reused when the hash is unchanged.
  - An essay grade of `٧٫٥` sends `"7.50"`.
  - `essayGraders` scoping shows a grader only their assigned questions.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): results, paper entry, essay grading`.

---

## Part D: LAN exam server

### Task 29: LAN exam contract, offline preparation and the tenant proof

**Files:**
- Create: `docs/LAN_EXAM_PROTOCOL.md`, the contract the Family kiosk (Phase 4) implements.
- Create: `apps/teacher/lib/features/exam_server/data/{exam_prep_service,lan_secret_store,lan_auth}.dart`
- Test: `test/features/exam_server/{exam_prep_service,lan_auth}_test.dart`

**Interfaces:**
- `docs/LAN_EXAM_PROTOCOL.md` fixes:
  - **Beacon.** A UDP broadcast to port `45454` every 1 s carrying `{"app":"mudarris-exam/1","port":<http port>,"tenantId":"<uuid>","examId":"<uuid>"}`. The HTTP port is `8080`, or the next free one up to `8090`.
  - **Server proof.** `GET /api/lan-proof?nonce=<1..64 chars [A-Za-z0-9_-]>&version=<int>` → `200 {"tenantId","version","proof"}` where `proof = lanProof(secret_v, v, nonce)`.
    - The server answers for the current version and for the previous version while `now < validUntil`.
    - Any other version is `404 {"error":"unknown_version"}`.
  - **Student login.** `POST /auth`:
    - Family app body: `{"studentId","ticketVersion","ticket"}`. The server checks `constantTimeEquals(ticket, lanTicket(secret_v, v, studentId))` and that the student is a participant (the exam's group, or `participantStudentIds`). A valid ticket for an off-roster student goes to the teacher's approval queue.
    - Browser body: `{"cardCode"}`, which always waits for the teacher's approval.
    - Responses are `200 {"session":"<token>","examUrl":"/exam?s=<token>"}`, `202 {"status":"awaiting_approval","pollAfterMs":2000}`, `401 {"error":"bad_ticket"}`, `403 {"error":"exam_not_running"}` and `429`.
    - Lockout: 5 failures per IP per 10 min.
  - The remaining routes keep Badawy's paths: `/exam`, `/api/exam-data`, `/api/answer`, `/api/submit`, `/api/heartbeat`, `/api/presence`, `/api/answer-photo`, `/api/my-corrections` and `/admin/*`. All of them take `?s=<session>`. Each route's request and response is copied into the doc from `exam_server_service.dart` as it ends up in Task 30.
  - **Kiosk signals.** `POST /api/presence {"event":"hidden"|"visible"|"multi_window"|"left_app"}`.
- Produces:
  - `ExamPrepService.prepare(examId) → PrepReport`. It needs to be online. It fetches and verifies the questions file (and the essays file when `essayCount > 0`), downloads every referenced image into `exam_images`, and `GET /exams/lan-secret` into `LanSecretStore`.
  - `ExamPrepService.status(examId) → PrepStatus {ready, missingQuestions, missingImages(n), missingSecret, staleHash}`.
  - `LanSecretStore`, in secure storage under `lan_secret_<tenantId>`: `{current:{version,secret}, previous:{version,secret,validUntil}|null}`.
  - `LanAuth.proof(nonce, version)`, `LanAuth.verifyTicket(studentId, version, ticket) → bool` and `LanAuth.versions`.
- [ ] **Step 1: Failing tests.**
  - `prepare` while offline fails with `missingSecret`.
  - After `prepare`, `status` is `ready` with the network off (Review Focus 4).
  - A changed `questionsHash` in the feed makes it `staleHash`.
  - The proof for the doc's test vector matches.
  - `verifyTicket` accepts the previous version before `validUntil` and rejects it after.
  - A ticket for another student fails.
- [ ] **Step 2:** FAIL. **Step 3:** Implement and write the doc. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): LAN exam contract, offline prep, per-tenant proof and tickets`.

### Task 30: LAN exam server port (serving, sessions, snapshots to the outbox)

**Files:**
- Create: `apps/teacher/lib/features/exam_server/data/{exam_server,exam_beacon,exam_live_store,submission_sink}.dart`, `assets/exam_server/**`
- Port from:
  - `~/Projects/DM/apps/tutoring_app/lib/features/exam_server/data/exam_server_service.dart`, 6.6k lines. Split it by route group into `exam_server_{auth,student,admin,photos}_routes.dart`.
  - `exam_beacon.dart`, with magic `mudarris-exam/1` and `tenantId`/`examId` added.
  - `exam_live_store.dart`.
  - `jsqr_source.dart`, unchanged.
  - `assets/exam_server/*`, rebranded through `/api/brand` from the teacher profile.
- Delete `exam_app_proof.dart`; it is replaced by `LanAuth`.
- Test: `test/features/exam_server/{exam_server,submission_sink}_test.dart`. These start the shelf server on `127.0.0.1:0` and drive it with `http`.

**Interfaces:**
- Consumes `LanAuth`, `ExamFilesRepository` (local only, no network), `studentQuestionSet`, `Outbox` and the roster from the `students` table.
- Produces:
  - `class SubmissionSink { Future<void> snapshot(String examId, String studentId, int attempt, SnapshotStatus status, List<Answer> answers, {startedAt, submittedAt, timeTakenSeconds, blockedReason, tabSwitches}); }`:
    - it keeps `revision` per `(examId, studentId, attempt)` in `lan_exam_state`, starting at 0 and incrementing by 1 per snapshot, and persisted;
    - it enqueues `exam_result.submit`;
    - `in_progress` snapshots go out at most once per 60 s per student, and only when the answers changed; they call `Outbox.supersedeUnsent` on the older unsent `in_progress` row for the same key;
    - `submitted`, `timed_out` and `blocked` always enqueue.
  - Answer photos are stored in `answer_photos`. Their ids are listed in `photoIds`, and `PhotoUploadQueue` uploads them before the command is sent (Task 13).
  - `/api/brand` returns `{displayName, title (TeacherCopy), subject, logoUrl:null}`. There is no Badawy asset.
- [ ] **Step 1: Failing tests.**
  - A student with a valid ticket gets a session, and their question set equals `studentQuestionSet(...)`.
  - A bad ticket gives 401, and 5 of them lock the IP.
  - A card-code login gives 202 until `/admin/approve`.
  - Answering, then submitting, gives outbox entries with `revision` 0, 1, … and the final `status: submitted`.
  - After the server is stopped and restarted (simulating an app kill), the revision continues from the persisted value (Review Focus 4).
  - A stale `in_progress` row that was already sent is never superseded.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): LAN exam server on the per-tenant secret, snapshots via outbox`.

### Task 31: Exam control UI, the foreground service and the hotspot guidance

**Files:**
- Create: `apps/teacher/lib/features/exam_server/presentation/{exam_server_bloc,live_control_page,prep_card}.dart`, `lib/platform/exam_foreground.dart`
- Port from: `.../exam_server/presentation/bloc/exam_server_bloc.dart`, `exam_server_foreground_coordinator.dart`, `exam_foreground_task_entry.dart` and `exam_control_navigation.dart`
- Modify: `android/app/src/main/AndroidManifest.xml`. Copy the foreground-service, wake-lock and network permissions from the Badawy manifest, under the new package.
- Test: `test/features/exam_server/live_control_page_test.dart`

**Interfaces:**
- Produces:
  - A prep card on the exam page with the `PrepStatus` checklist in Arabic:
    - الأسئلة
    - الصور (n/m)
    - مفتاح الشبكة المحلية
    - "Prepare now".

    "Start on LAN" is disabled until `ready`. Its tooltip names the missing item.
  - The live control page shows students, presence, raise-hand and the approve queue, plus pause, resume, extend, end and broadcast. While the server runs it shows the hotspot instructions: `شغّل نقطة الاتصال (Hotspot) على هذا الهاتف واطلب من الطلاب الاتصال بها.`
- [ ] **Step 1: Failing widget tests.**
  - When not prepared, the start button is disabled with the missing item named.
  - An approve-queue entry approves through the server.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): exam live control and foreground service`.

---

## Part E: Polish and release

### Task 32: Dashboard home

**Files:**
- Create: `apps/teacher/lib/features/home/{home_page,home_cubit}.dart`
- Port the content from: `~/Projects/DM/apps/tutoring_app/lib/features/dashboard/**`, keeping only what the local feed tables can compute.
- Test: `test/features/home/home_cubit_test.dart`

**Interfaces:**
- Produces:
  - `HomeState`:
    - `todayGroups`: groups whose `schedule` has today's weekday, in the tenant timezone;
    - `collectedThisMonth: Money`;
    - `unpaidCount`;
    - `openConflicts`;
    - `pendingRegistrations`;
    - `missingAttendance`: today's sessions with no row.
  - Money figures are gated by `view_payments`. The layout follows `docs/brand/ui-direction.html`: a big gold number and a "groups today" list.
- [ ] **Step 1: Failing tests.** A cashier sees `collectedThisMonth`, and an assistant without `view_payments` gets `null` and the tile is hidden. Today's groups respect the timezone at 23:30 UTC.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): dashboard home`.

### Task 33: WhatsApp templates (manual wa.me)

**Files:**
- Create: `apps/teacher/lib/features/whatsapp/{templates_repository,templates_page,send_sheet,template_vars}.dart`
- Port from: `~/Projects/DM/apps/tutoring_app/lib/features/whatsapp/**`, keeping templates and variables and turning automation rules into a manual queue. Drop the provider and auto-send code.
- Test: `test/features/whatsapp/template_vars_test.dart`

**Interfaces:**
- Produces:
  - Local-only templates in `whatsapp_templates`. They are not synced in v1; see Later L6.
  - Variables: `{اسم_الطالب}`, `{اسم_ولي_الأمر}`, `{المجموعة}`, `{الشهر}`, `{المبلغ}`, `{المتبقي}` and `{المدرس}`. `{المدرس}` comes from `TeacherCopy.titleWithName`.
  - Seeded defaults, with no Badawy wording: payment reminder, absence notice and exam result.
  - The send button opens `wa.me` and needs the `send_whatsapp` permission.
- [ ] **Step 1: Failing test.** The variables render, and an unknown variable stays literal.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): WhatsApp templates via wa.me`.

### Task 34: Printable student cards (v1 fixed layout) and the optional staff push

**Files:**
- Create: `apps/teacher/lib/features/cards/{card_sheet_pdf,print_cards_page}.dart`, `lib/platform/push.dart`
- Test: `test/features/cards/card_sheet_pdf_test.dart`, `test/platform/push_test.dart`

**Interfaces:**
- Produces:
  - `buildCardSheet(List<StudentCard> cards, TeacherCopy copy) → Future<Uint8List>`. It lays out an A4 portrait sheet with 8 cards (2 × 4) of 85 × 54 mm, each with:
    - the teacher's `titleWithName` and subject;
    - the student name and group;
    - QR 1, the card code (attendance and LAN), with the code printed under it;
    - QR 2, the parent code `accessCodeQrPayload(parent)`, captioned `تطبيق العائلة: ولي الأمر`;
    - QR 3, the student code, captioned `الطالب`.

    It uses the El Messiri and Plex font files bundled in `mudarris_design` (loaded with `rootBundle.load('packages/mudarris_design/fonts/...')`) and prints through `printing`. The access codes come from `AccessCodesRepository`, online, 4 requests at a time. Without `manage_access_codes`, only the card QR is printed.
  - `StaffPush.init()`:
    - it is a no-op returning `false` when `!Env.pushConfigured`;
    - otherwise it runs `Firebase.initializeApp(options: FirebaseOptions(apiKey, appId, projectId, messagingSenderId))`;
    - it creates the channels `money`, `school` and `staff` with Arabic names;
    - it registers `PUT /devices/push-token` after login and on token refresh;
    - it dedupes by `data.notificationId` (the last 200 ids in `local_prefs`);
    - a tap on `pending_registration` opens the registrations page.
- [ ] **Step 1: Failing tests.**
  - The PDF builds for 9 students as 2 pages, and its text contains each formatted code.
  - `StaffPush.init()` with empty defines returns `false` and never touches Firebase (tested through an injected `FirebaseFacade`).
  - The same `notificationId` twice shows one notification.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(teacher): printable cards with family QR codes, optional FCM`.

### Task 35: Release APK (signing, build script, device smoke test)

**Files:**
- Create: `apps/teacher/tool/build_release.sh`, and the section `## Android signing` in `docs/RUNBOOK.md`. Phase 4 adds the family line to both.
- Test: the script itself (dry-run mode) and the manual smoke checklist below.

**Interfaces:**
- `tool/build_release.sh [--dry-run]`:
  1. Abort unless `df -g ~ | awk 'NR==2{print $4}'` ≥ 3, with the message `need ≥3 GB free; run flutter clean in apps/family and ~/Projects/DM/apps/*`.
  2. Abort if `android/key.properties` is missing.
  3. `flutter pub get`.
  4. `flutter build apk --release --target-platform android-arm64 --dart-define=API_BASE_URL=${API_BASE_URL:-https://api.mudarris.online} [--dart-define=FCM_* when set]`.
  5. Copy to `<repo>/dist/mudarris-teacher-<version>-arm64.apk` and print its sha256.
  6. Run `flutter clean`, to give the space back.
- The RUNBOOK "Android signing" section has the owner run once:

  ```
  keytool -genkeypair -v -keystore ~/mudarris-keys/mudarris-upload.jks -alias mudarris -keyalg RSA -keysize 4096 -validity 10000
  ```

  `android/key.properties` (gitignored) holds `storeFile=/Users/<you>/mudarris-keys/mudarris-upload.jks`, `storePassword`, `keyAlias=mudarris` and `keyPassword`. The section's rules:
  - **Back up the `.jks` and both passwords now**, in a password manager plus an offline copy such as a USB stick. Losing it means you can never update the app outside Play App Signing.
  - Never commit it.
  - One upload key signs both apps.

- [ ] **Step 1:** `bash tool/build_release.sh --dry-run` prints the exact build command and exits 0, and with `key.properties` missing it exits 1 with the message.
- [ ] **Step 2: Real build** on the owner's Mac. The APK exists in `dist/`, and `git status` shows no `.jks` or `key.properties`.
- [ ] **Step 3: Device smoke test** with `adb install -r dist/mudarris-teacher-*.apk` against staging (`https://api.mudarris.online`, or a reachable dev API). Each step is checked on the device:
  1. Log in.
  2. Complete onboarding.
  3. Create a group and a student.
  4. Scan the card QR, which marks attendance.
  5. Go into airplane mode, collect a payment, then go back online. The payment syncs and the pending mark clears.
  6. On a second phone, log in as the assistant and see the payment within 5 s (WebSocket).
  7. Prepare an exam, turn the hotspot on, and run it with the Family app (Phase 4) or a browser by card code plus approval.
  8. The results reach the API.
  9. Print a card sheet.
- [ ] **Step 4:** Commit `build(teacher): release build script and signing runbook` (no binaries).

---

## Later (not in v1; each becomes its own small plan when picked up)

- **L1 Card designer:** port `card_designer` (3.1k lines, drag-and-drop) on top of `buildCardSheet`.
- **L2 Excel:** student import with preview, question import, and Excel export of students, invoices and results (`group_students_excel_service.dart`, `paper_exam_excel_service.dart`).
- **L3 Printed paper exams:** `paper_exam_pdf_service.dart` per student by `modelNumber`. This is cheap to port; promote it to v1 if time allows.
- **L4 Group QR sticker PDF.**
- **L5 Attendance reminders** ("not taken"), as local notifications.
- **L6 WhatsApp templates synced across devices.** This needs an API entity.
- **L7 Teacher logo and cover upload.** This needs the Phase 5 branding API, since `branding.logoUrl` is a placeholder today.
- **L8 Telegram bot**, as in the spec.

## Decisions made in this plan (owner to confirm)

1. **The apps live in the monorepo:** `apps/teacher`, `apps/family`, `packages/mudarris_api` and `packages/mudarris_kit`, on top of Phase 0's `packages/mudarris_design`. This is spec §4.1. Phase 0 owns every token and core widget, so there is no `mudarris_ui`.
2. **`mudarris_api` is hand-written, not generated from OpenAPI.** The API publishes no OpenAPI spec; the Markdown contracts are drift-tested on the server side, and the Dart side pins them with fixture tests. It is pure Dart, so both apps and the LAN server share it.
3. **The local DB mirrors the feed:** one table per entity, the full `data` stored as JSON, and only the index columns broken out. A new server field therefore needs no local migration. Badawy's 41 local migrations are not carried over.
4. **Projection re-apply** is how pending edits survive pulls. It works because every `applyLocal` is idempotent.
5. **Offline payments are shown as server value plus pending events.** They are never derived locally.
6. **One encrypted DB per tenant**, so a shared phone cannot mix tenants.
7. **Logout is blocked while the outbox is non-empty**, unless forced. A different user cannot inherit another user's queue.
8. **LAN identity.** The beacon and proof follow the API's per-tenant secret. Student login uses a **LAN ticket**, `HMAC(secret, "mudarris-exam-login|v<v>|<studentId>")`, which the Family app gets from a small new family endpoint (Phase 4, Task 1). Browser login is by card code plus teacher approval. Badawy's built-in app secret is removed.
9. **LAN snapshots are throttled** to 1 per 60 s per student while in progress. Unsent in-progress snapshots may be superseded; anything already sent never is.
10. **Access-code QR payload:** `https://mudarris.online/k/XXXX-XXXX-XXXX`. Phase 5 should serve `/k/<code>` as a "get the Family app" page.
11. **WhatsApp templates are device-local in v1.**
12. **Signup is available in-app** (`POST /auth/signup`) for testing and beta. Phase 6 may move it to web-only.
13. **Digits:** numbers are shown in Western digits, and input accepts Arabic-Indic and Persian digits.
14. **Interim icon**: only if Phase 0's PNG exports are missing, a render of `MdShaddaMark` is used (Task 9).

## Exit criteria (roadmap Phase 3)

- `flutter test` passes in `packages/mudarris_api`, `packages/mudarris_kit` and `apps/teacher`, and CI is green.
- The guard tests pass: no Supabase, no Badawy copy, no raw colours.
- The Task 35 smoke checklist passes on a real device against staging.
- The signed `dist/mudarris-teacher-<version>-arm64.apk` exists, and the keystore is backed up (the owner confirms).
- `docs/LAN_EXAM_PROTOCOL.md` is committed for Phase 4.
