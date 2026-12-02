# Mudarris Phase 4: Family App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A signed, downloadable release APK of the «مدرّس» Family app, `apps/family`. One app serves both parents and students:
- It is a **keyring of access codes**, scanned as a QR code or typed in. There are no accounts and no passwords.
- Children are grouped locally on the phone.
- Each teacher's branding is applied at runtime.
- A parent sees the parent view, including money. A student sees the same view with every amount hidden.
- Notifications work in-app always, and through FCM when it is configured.
- A LAN exam kiosk lets students take the teacher's hotspot exam.

**Architecture:**
- The app is online-first with an encrypted local cache:
  - Every screen reads a `GET /family/*` route through `FamilyReadRepository`.
  - That repository keeps one cached body plus ETag per (key, URL) in SQLCipher, and serves the cache instantly.
  - It revalidates with `If-None-Match`: on open, on resume, on pull-to-refresh, and when a push arrives.
- A `401` on a key drops **that key only**. Nothing else ever drops a key.
- Scope is enforced twice:
  - The API never sends an amount to a student token.
  - The app's student-mode widgets are separate types that take no money model.
- The LAN kiosk implements `docs/LAN_EXAM_PROTOCOL.md` (written in Phase 3, Task 29). It:
  - discovers the teacher's server by UDP beacon;
  - verifies that the server holds the tenant's secret, using challenge pairs pre-fetched from the API;
  - logs in with a per-student LAN ticket;
  - runs the server's exam page inside a protected WebView: `FLAG_SECURE`, lock task (screen pinning), Wi-Fi binding, and multi-window and focus reporting.

  The native guard is ported from `student_exam_app`.
- One small API addition, Task 1, provides the LAN credentials. Everything else uses the existing family routes.

**Tech Stack:**
- Flutter 3.38.9 with Dart `^3.10.0`, the same as Phase 0.
- The shared packages `mudarris_api` and `mudarris_kit` (Phase 3 Tasks 1–9), on Phase 0's `mudarris_design` (`MdTheme`, `Md*` widgets, `MdAccent`).
- flutter_bloc 9 and go_router 17.
- sqflite_sqlcipher with flutter_secure_storage.
- mobile_scanner 7.5, webview_flutter 4.14 and webview_flutter_android 4.12, network_info_plus 8.2, wakelock_plus 1.6.
- fl_chart 1.2, url_launcher 6.3.
- firebase_core 4.15 and firebase_messaging 16.7, both optional, plus flutter_local_notifications 22.3.
- On the API side (Task 1 only): NestJS and Jest, as in `apps/api`.

**Spec:** `docs/superpowers/specs/2026-11-29-mudarris-platform-design.md`, specifically:
- §3.1: the family access model, the keyring, revocation, lost phones and local grouping.
- §3.3: Family app content per scope.
- §3.4 and §8b: per-teacher branding on top of the onyx and champagne frame.
- §5, last line: online-first, with no outbox except device registration and seen marks.
- §7: exam LAN.

Contracts, which are authoritative:
- `docs/FAMILY_API.md`
- `docs/NOTIFICATIONS.md`
- `docs/LAN_EXAM_PROTOCOL.md` (Phase 3)
- `docs/SYNC_PROTOCOL.md` "LAN exam secret"

Port reference, read-only:
- `~/Projects/DM/apps/parent_app/lib/**`: the screens, payments, exams with trend and graded paper, the homework calendar, and teacher links.
- `~/Projects/DM/apps/student_exam_app/lib/src/**`: `discovery`, `connect_page`, `exam_page`, `guard`, `graded_paper_page`, `push`.
- `~/Projects/DM/apps/student_exam_app/android/app/src/main/kotlin/com/mr/badawy/exam/MainActivity.kt`: the native guard.

**Depends on:** Phase 0 Tasks 1–5 and 9 (`mudarris_design`, icon exports), Phase 3 Tasks 1–9 (packages and the icon script), Task 29 (`docs/LAN_EXAM_PROTOCOL.md`), and Task 35 (the signing runbook). The kiosk's end-to-end smoke test in Task 19 needs a Phase 3 teacher APK.

## Global Constraints

**Identity and build configuration**
- Package id is `online.mudarris.family` (the Kotlin package and the namespace too). The app label is `مدرّس للعائلة`. `minSdk` is 24.
- **No Supabase. No accounts, passwords, OTP, SMS or WhatsApp Business.**
- The guard tests from Phase 3 Task 10 are copied over and pointed at `apps/family`: no `supabase`, no Badawy copy (the same patterns), and no raw colours.
- **No secret in the APK.** The build inputs are `API_BASE_URL` (default `https://api.mudarris.online`) and the optional `FCM_API_KEY`, `FCM_APP_ID`, `FCM_PROJECT_ID` and `FCM_SENDER_ID`. There is no `google-services.json`. A release build with a non-https `API_BASE_URL` throws at startup.
- **Cleartext HTTP** is allowed only because the LAN exam server is plain HTTP on a private IP:
  - `android:usesCleartextTraffic="true"` is set in the manifest.
  - `FamilyApi` refuses any non-https base URL in release.
  - `LanClient` refuses any host that is not a private IPv4 address (`10/8`, `172.16/12`, `192.168/16`).

**Auth header and the 401 rule**
- Send `Authorization: Family <deviceToken>`. The token lives only in secure storage, under `key_<entryId>`.
- On `401` from **that key's** request:
  - delete that key's token, its cache rows and its push registration;
  - show `انتهت صلاحية هذا الكود. اطلب من المدرس كودًا جديدًا أو امسح الكارت مرة أخرى.` with a "scan again" action.
- Never retry a 401.
- `429`, `5xx`, timeouts and no network never drop a key; they show the cached body with `آخر تحديث: <relative time>`.

**ETag caching**
- Store the `ETag` exactly as received, quotes included, and only from a `200`.
- Echo it byte for byte in `If-None-Match`.
- On a `304`, keep the cached body and update `fetched_at`.
- There is one cache entry per (entryId, path with query). Bodies of different keys never mix, even for the same child.

**Dates and rate limits**
- Dates come from the server's `today`. The app never derives "overdue", "this month" or due dates from the device clock.
- Month navigation runs from `2020-01` to the server's `month` plus 2.
- Rate limits are 120/min per device and 30 writes/min:
  - refreshes are coalesced, so one screen fires at most 1 request per route per 10 s unless the user pulls to refresh;
  - `POST /family/redeem` is limited to 10/min per IP, so the code-entry screen disables submit for 6 s after a failure.

**Scope**
- Student-scope entries render only `StudentHomeView` and the other student-mode widgets, which take no money type.
- `GET /family/money` is never requested for a student key. A test asserts the fake API never sees it.
- Unknown enum values from the API render as plain text and never throw.

**Push**
- Push is optional at build time, and the app is fully usable without it.
- Dedupe by `data.notificationId`.
- Channels are `money`, `school` and `staff`, created at startup with the Arabic names `المدفوعات`, `الدراسة` and `تنبيهات`.

**Language, digits and design**
- Arabic-first and RTL. Western digits. Input accepts Arabic-Indic and Persian digits; codes are normalised with `normalizeAccessCode`.
- Only `mudarris_design` and `mudarris_kit` are used.
- The platform frame stays onyx and champagne. The teacher's `branding.accentColor` is mapped with `accentFromBranding` (Phase 3 Task 8) to one of Phase 0's curated `MdAccent` values, which all pass 4.5:1 contrast. It is applied with `MdTheme.light(accent:)` / `.dark(accent:)`, only inside that teacher's screens.

**Logging and testing**
- Never log device tokens, access codes, LAN tickets or challenge proofs.
- Host-only tests use `FakeFamilyApi` and an in-process `FakeLanServer` (shelf on `127.0.0.1:0`).
- The machine limits and build rules are the same as Phase 3: arm64 only, shared Gradle and pub caches, no emulator images, no Docker builds.

## Review Focus

1. **One bad key must not take the others down.** A phone holds:
   - key A, the parent key for Omar at teacher X;
   - key B, the student key for Omar at teacher X;
   - key C, the parent key for Laila at teacher Y.

   Teacher X rotates the *parent* code. Expected: A gets a 401 and is dropped with the message. B and C keep working. Omar's group remains, with only B in it. A `429` or airplane mode on C drops nothing and shows the cache. Pinned in Task 7.
2. **A student key never shows money, even with a parent key for the same child on the phone.** Expected:
   - With A and B both present, switching Omar's group to B shows no amount, no `ج.م` and no money tab.
   - B's home cache never contains A's body.
   - The subscription pill shows only `مطلوب سداد` or `متأخر` and the month, never a figure.

   Pinned in Task 9 and Task 11.
3. **Scanning the same card twice, or the same child spelled differently.** Expected:
   - Re-scanning the same parent code replaces the stored token in place and does not add a second entry. The old token's push registration is deleted first.
   - `عمر أحمد` at teacher X and `عُمر احمد` at teacher Y auto-group into one child, because the normalised names are equal.
   - `عمر أحمد محمد` and `عمر أحمد` auto-group, because one name's words are a prefix of the other's with at least 2 words.
   - `عمر` and `عمرو` do not auto-group.
   - The user can split, merge and rename, and the grouping survives an app restart.

   Pinned in Task 5 and Task 6.
4. **Push edge cases.** Expected:
   - A push for a tenant and student with no key on the phone, for example after the key was removed, is ignored: no banner from the app's own handler, and no crash.
   - The same `notificationId` twice gives one banner and a badge increment of 1.
   - A `payment_recorded` push never reaches a student-scope entry. It is routed by `data.audience` and the stored scope.
   - With no Firebase config, the notifications screen still works from the in-app list.

   Pinned in Task 15.
5. **A LAN exam on a hotspot with no internet.** Expected:
   - The phone joins the teacher's hotspot and finds the server by beacon within 5 s.
   - The app binds to the Wi-Fi network even though it has no internet.
   - It verifies the server with a pre-fetched challenge.
   - With no challenges cached (never online since the key was added), it warns `لم يتم التحقق من جهاز المدرس` and lets the student continue only after a confirmation.
   - A server that fails verification is refused with `هذا الجهاز ليس جهاز المدرس`.
   - Leaving the app during the exam reports `left_app` to the server.

   Pinned in Task 16 and Task 17.

---

## File Structure

```
apps/api/src/family/family-exam-lan.controller.ts        (Task 1, API)
apps/api/src/exams/lan-secret.service.ts                 (Task 1, add liveSecrets)
apps/api/test/family/family-exam-lan.e2e-spec.ts         (Task 1)
docs/FAMILY_API.md                                       (Task 1, new section)
packages/mudarris_api/lib/src/family/{family_api,models/*}.dart
packages/mudarris_api/lib/src/testing/{fake_family_api,fake_lan_server}.dart
apps/family/
  lib/main.dart  lib/app/{app,router,di,env}.dart
  lib/data/{db,keyring_store,child_groups,family_read_repository,etag_cache,lan_credentials_store}.dart
  lib/features/{onboarding,code_entry,switcher,home,attendance,homework,money,exams,notifications,teacher,settings,lan_exam}/**
  lib/platform/{push,exam_guard}.dart
  android/app/src/main/kotlin/online/mudarris/family/MainActivity.kt
  test/**
```

---

### Task 1 (API): `GET /family/exam-lan/credentials`

**Files:**
- Create: `apps/api/src/family/family-exam-lan.controller.ts`, `apps/api/test/family/family-exam-lan.e2e-spec.ts`
- Modify:
  - `apps/api/src/exams/lan-secret.service.ts`: add `liveSecrets(tenantId)`.
  - `apps/api/src/exams/lan-proof.ts`: add `signLanTicket`.
  - `apps/api/src/exams/lan-proof.spec.ts`
  - `apps/api/src/family/family.module.ts`
  - `docs/FAMILY_API.md`: a new section, plus the exception in "Caching".
  - `docs/SYNC_PROTOCOL.md` "LAN exam secret": one line linking to the ticket definition.

**Interfaces:**
- Produces:
  - `LanSecretService.liveSecrets(tenantId: string): Promise<Array<{ version: number; secretB64url: string }>>`. It returns the current version, created if missing as `GET /exams/lan-secret` does, plus the previous version while `now < validUntil`, newest first.
  - `signLanTicket(secretB64url, version, studentId)` returns `hex(HMAC-SHA256(key, "mudarris-exam-login|v<version>|<studentId lowercase>"))`, where the key is the 32 decoded bytes.
  - The route `GET /family/exam-lan/credentials`:
    - Scope: both. Class-level `@FamilyAuthenticated()` and `FamilyReadThrottleGuard`. **No** `FamilyEtagInterceptor`. Header `Cache-Control: no-store`. No query keys (any key is `400 validation_failed`). Response `200`:

      ```json
      { "tenantId": "<uuid>", "studentId": "<uuid>",
        "tickets": [ { "version": 2, "ticket": "<64 hex>" }, { "version": 1, "ticket": "<64 hex>" } ],
        "challenges": [ { "version": 2, "nonce": "<22-char base64url>", "proof": "<64 hex>" } ] }
      ```

    - `challenges` holds **10 per live version**. Each `nonce` is 16 random bytes as base64url, and each `proof` is `signLanProof(secret_v, v, nonce)`. Nothing is stored server-side.
    - `Nullable: none`.
- Docs: a new `## GET /family/exam-lan/credentials` section with `Scope:` and `Nullable:` lines and a `Response (parent):` example, so the drift test passes. Also add to "Caching": `Exception: GET /family/exam-lan/credentials is no-store and carries no ETag (fresh nonces every call).`

- [ ] **Step 1: Failing tests.**
  - `lan-proof.spec.ts`: the ticket vector for the 0..31-byte secret, `v1` and student `35fb7514-0876-43c2-b873-091ac91b1a3a` equals the value computed with `openssl dgst -sha256 -mac HMAC -macopt hexkey:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f`. The same value is pinned in Phase 3 Task 2's Dart test.
  - e2e:
    - Both scopes get `200` with 1 ticket and 10 challenges.
    - After `POST /exams/lan-secret/rotate` they get 2 tickets and 20 challenges.
    - Each proof verifies with `signLanProof`.
    - A revoked device gets `401`.
    - There is no `ETag` header, and `Cache-Control` is `no-store`.
    - A ticket for student S never verifies for a sibling student.
    - A query key gives `400`.
  - The drift test `family-api-doc.e2e-spec.ts` passes with the new section.
- [ ] **Step 2:** `pnpm -C apps/api test -- lan-proof` and `pnpm -C apps/api test:e2e -w 2 -- family-exam-lan family-api-doc`, expecting FAIL.
- [ ] **Step 3:** Implement. **Step 4:** Run, expecting PASS, then run the full `pnpm -C apps/api test:e2e -w 2`.
- [ ] **Step 5:** Commit `feat(family): LAN exam credentials (tickets + pre-signed challenges) for the kiosk`.

### Task 2: Family wire models and `FamilyApi` in `mudarris_api`

**Files:**
- Create: `packages/mudarris_api/lib/src/family/family_api.dart`, `lib/src/family/models/{me,teacher,student,home,attendance_month,homework_month,money,exams,notifications,prefs,lan_credentials}.dart`
- Test:
  - `packages/mudarris_api/test/family/doc_examples_test.dart`
  - `test/family/family_api_test.dart`

**Interfaces:**
- Produces:
  - `class FamilyApi { FamilyApi(ApiClient c); }` with these methods:

    | Method | Route |
    |---|---|
    | `redeem(String code, {String? deviceName}) → RedeemResult{scope, student, tenant, deviceToken}` | `POST /family/redeem`, sending the code as typed (the server tolerates case and punctuation) |
    | `get(String deviceToken, String path, {Map<String,String>? query, String? ifNoneMatch}) → FamilyResponse{int status; String? etag; Map<String,dynamic>? body}` | any `GET /family/*` |
    | `pushToken(token, fcm)` and `deletePushToken(token)` | `PUT` and `DELETE /family/push-token` |
    | `prefs(token)` and `setPrefs(token, mutedKinds)` | `/family/notification-preferences` |
    | `seen(token, upTo)` | `POST /family/notifications/seen` |
    | `lanCredentials(token) → LanCredentials` | `GET /family/exam-lan/credentials` |

    `get` returns a `304` as `body == null` and does not throw.
  - `enum FamilyScope { parent, student, unknown }`
  - Typed models: `FamilyMe`, `TeacherBrand` (with `links`, `branding.logoUrl` and `accentColor`), `FamilyStudent`, `ParentHome`, `StudentHome` (which has `subscription {state, month}` and no money type), `AttendanceMonth`, `HomeworkMonth`, `MoneyView`, `ExamList` (with `trend`), `ExamDetail` (with `gradedPaperUrls`), `NotificationPage`, `NotificationPrefs`.
  - Money fields are `Money`. Marks are `Marks?`. `percent` is a `num?`.
  - Every enum decodes to an `unknown` member for unrecognised values.

- [ ] **Step 1: Failing tests.**
  - `doc_examples_test.dart` reads `../../docs/FAMILY_API.md`. It extracts every ```json block that follows a `Response (parent):` or `Response (student):` line under each `## GET|POST /family/...` heading, replaces `"<optional>"` values with `null`, and decodes each into the matching model. No exception may be thrown, and every listed route must have a decoder. This is the Dart-side drift test.
  - `StudentHome.fromJson(parentBody)` throws `FormatException`, because of the scope mismatch.
  - A `304` returns `body == null`, and the request carried the exact `If-None-Match` string.
- [ ] **Step 2:** `cd packages/mudarris_api && dart test test/family`, expecting FAIL. **Step 3:** Implement. **Step 4:** PASS.
- [ ] **Step 5:** Commit `feat(api-dart): family API client and models (doc-driven fixtures)`.

### Task 3: `FakeFamilyApi` and `FakeLanServer`

**Files:**
- Create: `packages/mudarris_api/lib/src/testing/{fake_family_api,fake_lan_server}.dart`, and export them from `lib/testing.dart`.
- Test: `packages/mudarris_api/test/testing/{fake_family_api,fake_lan_server}_test.dart`

**Interfaces:**
- Produces:
  - `FakeFamilyApi`. It offers `client` and these test helpers:
    - `issueCode(scope, {studentId, studentName, tenantId, tenantName, Map<String,dynamic>? bodies})` returns a code;
    - `rotate(code)`;
    - `revokeDevice(token)`;
    - `setBody(path, scope, json)`;
    - `force(path, status)` for `429` or `500`;
    - `requests`, a log of `(method, path, authToken, ifNoneMatch)`;
    - `pushNotifications(...)`.

    It serves every family route with ETags computed like the server: `"f1." + base64url(sha256("f1|" + scope + "|" + canonicalJson(body))).substring(0, 22)`. Responses are `304`, and `401` with `{"error":{"code":"unauthorized","message":"Invalid device token"}}`. A student token on `/family/money` gets `403 forbidden_scope`. It also serves `lanCredentials` from a fake secret.
  - `FakeLanServer { start({tenantId, secrets, roster, port = 0}); beacon(); Uri get base; List<String> presenceEvents; }`. It implements `docs/LAN_EXAM_PROTOCOL.md`: `/api/lan-proof`, `/auth` (ticket or card code to 202), `/exam`, which returns a minimal HTML page, and `/api/presence`. Its beacon goes to a configurable UDP port, so tests do not collide with 45454.

- [ ] **Step 1: Failing tests.**
  - The ETag of `setBody('/family/home', parent, X)` equals the formula.
  - After `rotate`, the old token gets `401`.
  - `FakeLanServer` answers the Phase 3 doc's proof vector.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `test(api-dart): fake family API and fake LAN exam server`.

### Task 4: Scaffold `apps/family`

**Files:**
- Create: `apps/family` with `flutter create --org online.mudarris --project-name mudarris_family --platforms android apps/family`, then set the application id and namespace to `online.mudarris.family`. Signing follows Phase 3 Task 10: a release build fails without `key.properties`.
- Modify: `AndroidManifest.xml`:
  - label `مدرّس للعائلة`;
  - permissions `INTERNET`, `CAMERA`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_NETWORK_STATE`, `POST_NOTIFICATIONS` and `WAKE_LOCK`;
  - `usesCleartextTraffic="true"`.
- Modify: `gradle.properties` (`-Xmx2g`). For the icon, run `tool/flutter/apply_brand_icons.sh apps/family --variant family` (Phase 3 Task 9).
- Create:
  - `lib/app/{app,env,router,di}.dart`;
  - `lib/l10n/app_ar.arb` and `app_en.arb`;
  - `test/guards/*`, copied from teacher and pointed at `apps/family`.
- Test: `test/guards/*`, `test/app/env_test.dart`

**Interfaces:**
- Produces `Env` (the same shape as the teacher's, without `WEB_BASE_URL`), and go_router routes:
  - `/welcome`
  - `/add-code`
  - `/child/:groupId` (a tabbed shell)
  - `/child/:groupId/exam/:examId`
  - `/notifications`
  - `/settings`
  - `/lan`
- [ ] **Step 1: Failing tests.** The guards, plus `Env.assertReleaseSafe`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS, and `flutter analyze` is clean.
- [ ] **Step 5:** Commit `feat(family): scaffold app (online.mudarris.family, RTL Arabic, brand theme)`.

### Task 5: Keyring store, encrypted DB and child groups

**Files:**
- Create: `apps/family/lib/data/{db,keyring_store,child_groups,arabic_name}.dart`
- Test: `test/data/{keyring_store,child_groups,arabic_name}_test.dart`, using `sqflite_common_ffi`.

**Interfaces:**
- Produces:
  - The DB `family.db`, encrypted through SQLCipher with a key in secure storage under `db_key_family`. Its tables:
    - `keys(entry_id PK, scope, student_id, student_name, tenant_id, tenant_name, group_id, added_at, push_registered INTEGER DEFAULT 0)`
    - `child_groups(group_id PK, display_name, manual INTEGER DEFAULT 0, sort_order)`
    - `http_cache(entry_id, path, etag, body, fetched_at, PRIMARY KEY(entry_id, path))`
    - `seen_push(notification_id PK, at)`
    - `lan_credentials(entry_id PK, body, fetched_at)`
    - `prefs(key PK, value)`

    The unreadable-DB recovery follows Phase 3 Task 11: rename the file and start fresh. The keys are lost, so the app shows `يرجى إعادة مسح الأكواد`.
  - `KeyringStore`:
    - `add(RedeemResult r, String code) → KeyEntry`;
    - `entries()`;
    - `byId(id)`;
    - `token(entryId)`, read from secure storage;
    - `remove(entryId)`, which deletes the token, the cache rows and the credentials, and removes the group when it is empty.

    `add` is an upsert on `(tenant_id, student_id, scope)`: it replaces the token and keeps `entry_id` and `group_id` (Review Focus 3).
  - `String normalizeArabicName(String s)`:
    - strip tashkeel (U+064B–U+065F, U+0670) and tatweel;
    - `[أإآٱ]` becomes `ا`, `ة` becomes `ه`, `ى` becomes `ي`, `ؤ` becomes `و`, `ئ` becomes `ي`;
    - collapse whitespace and lowercase Latin.
  - `ChildGroups`:
    - `assign(KeyEntry e) → String groupId`. It reuses a group when the normalised name equals a member's, or when one name's word list is a prefix of the other's with at least 2 words. Groups with `manual = 1` are skipped for auto-matching.
    - `rename(groupId, name)`
    - `merge(a, b)`
    - `split(entryId)`, which moves the entry to a new manual group.
    - `groups() → List<ChildGroup{groupId, displayName, entries}>`

- [ ] **Step 1: Failing tests.** All the Review Focus 3 cases, plus these:
  - `normalizeArabicName('عُمَر  أحمد')` equals `'عمر احمد'`.
  - Removing the last entry of a group deletes the group.
  - Groups persist across a reopen of the DB.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): encrypted keyring and local child grouping`.

### Task 6: Code entry (scan or type) and redeem

**Files:**
- Create: `apps/family/lib/features/code_entry/{code_entry_page,scan_page,redeem_cubit}.dart`, `lib/features/onboarding/welcome_page.dart`
- Port the layout from: `~/Projects/DM/apps/student_exam_app/lib/src/login_page.dart`, and the scanner from `connect_page.dart`.
- Test: `test/features/code_entry/redeem_cubit_test.dart`, `test/features/code_entry/code_entry_page_test.dart`

**Interfaces:**
- Consumes `accessCodeFromQr`, `normalizeAccessCode` and `formatAccessCode` (Phase 3 Task 2), `FamilyApi.redeem`, `KeyringStore.add` and `ChildGroups.assign`.
- Produces:
  - `RedeemCubit.submit(String raw)`. It normalises the input, and when that is invalid shows `الكود غير صحيح: 12 حرفًا/رقمًا` without a request. Otherwise it calls redeem with `deviceName = "<manufacturer> <model>"`, then `add` and `assign`, then registers push (Task 15) when push is configured.
  - Errors:

    | Response | Message |
    |---|---|
    | `404 invalid_code` | `الكود غير صحيح أو تم تغييره` |
    | `429` | `محاولات كثيرة، حاول بعد دقيقة` |
    | network | `تحقق من الاتصال بالإنترنت` |

    Submit is disabled for 6 s after any failure.
  - Scanning a card-code QR (8 chars) shows `هذا كود الحضور. امسح كود ولي الأمر أو الطالب.`
  - After success, the app shows `تمت إضافة <studentName> مع <tenantName>` and navigates to the child group.
  - The typed field auto-formats as `XXXX-XXXX-XXXX` while typing and accepts Arabic-Indic digits.
- [ ] **Step 1: Failing tests.**
  - `https://mudarris.online/k/k7m2-qx9p-abcd` redeems as `K7M2QX9PABCD`, checked in the fake's request log.
  - A card code triggers the message and sends no request.
  - Redeeming the same code twice gives 1 entry (Review Focus 3).
  - After a 429 the button is disabled for 6 s, tested with fake async.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): add a code by QR or typing`.

### Task 7: `FamilyReadRepository` with the ETag cache and the 401 policy

**Files:**
- Create: `apps/family/lib/data/{family_read_repository,etag_cache}.dart`
- Test: `test/data/family_read_repository_test.dart`

**Interfaces:**
- Produces:
  - `class FamilyReadRepository { Stream<Cached<T>> watch<T>(String entryId, String path, T Function(Map<String,dynamic>) decode, {Map<String,String>? query}); Future<void> refresh(String entryId, String path, {query, bool force = false}); Stream<KeyDropped> get dropped; }`
  - `Cached<T> { T? data; DateTime? fetchedAt; bool refreshing; FamilyReadError? error; }`
  - Its behaviour:
    - It emits the cache first, then the fresh value.
    - It coalesces concurrent refreshes of the same `(entryId, path)`.
    - A refresh within 10 s of the last one is skipped unless `force`.
    - A `200` stores the body and ETag.
    - A `304` touches `fetched_at`.
    - A `401` calls `KeyringStore.remove(entryId)` and emits `KeyDropped(entryId, studentName, tenantName)`. It sends no `DELETE /family/push-token`: the token is already dead, and the server resolves tokens at send time, so a revoked device gets no pushes.
    - Anything else becomes an `error` and keeps the cache.
  - `AppLifecycleRefresher` refreshes the visible routes of the selected group on resume.
- [ ] **Step 1: Failing tests.**
  - Review Focus 1, end to end with the fake: 3 keys, then rotate A. Only A is dropped and only `KeyDropped(A)` is emitted. B and C still return data.
  - `force(path, 429)` on C keeps the cached body, sets `error`, and keeps the key.
  - The `If-None-Match` sent equals the stored quoted ETag byte for byte.
  - An ETag from an error response is never stored.
  - Two `refresh` calls within 10 s make 1 request.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): ETag read cache with per-key 401 drop`.

### Task 8: Switcher, shell and per-teacher branding

**Files:**
- Create: `apps/family/lib/features/switcher/{child_switcher,group_edit_sheet}.dart`, `lib/features/shell/child_shell.dart`, `lib/app/teacher_theme.dart`
- Port from: `~/Projects/DM/apps/parent_app/lib/features/{children,shell}/**` and `core/widgets/teacher_hero.dart`
- Test: `test/app/teacher_theme_test.dart`, `test/features/switcher/child_switcher_test.dart`

**Interfaces:**
- Produces:
  - `ThemeData teacherTheme(Brightness b, TeacherBrand brand)` returns `MdTheme.light(accent: accentFromBranding(brand.branding.accentColor))`, or `.dark(...)` for dark mode. A null accent means Phase 0's default, gold. Only `colorScheme.secondary` and `MdColors.accent`/`onAccent` change; gold stays the primary, and the scaffold and surfaces never change.
  - `TeacherAvatar(brand)` shows `logoUrl` when it is set, otherwise a monogram: the first letter of `displayName` in El Messiri on onyx with a gold ring.
  - The switcher is a top sheet listing children, each with chips per teacher entry.
    - Within a child, the selected entry decides the mode: `parent` gives parent mode, and `student` gives student mode.
    - The default is a parent entry when the child has one.
    - The group edit sheet offers rename, merge and split.
  - The tabs:
    - parent mode: الرئيسية · الحضور · الواجب · الحسابات · الامتحانات;
    - student mode: الرئيسية · الحضور · الواجب · الامتحانات · امتحان الآن.
- [ ] **Step 1: Failing tests.**
  - `accentColor: "sapphire"` gives `MdColors.accent == Color(0xFF2B4C8C)`.
  - A null accent leaves `colorScheme.primary` as `Color(0xFFC9A45C)`, and the scaffold colour is unchanged in both cases.
  - A student entry shows no الحسابات tab (Review Focus 2).
  - Switching entries swaps the theme accent.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): child switcher, mode shell and teacher accent theming`.

### Task 9: Home (parent and student)

**Files:**
- Create: `apps/family/lib/features/home/{parent_home_view,student_home_view,home_cubit}.dart`
- Port the layout from: `~/Projects/DM/apps/parent_app/lib/features/home/{home_screen,home_summary}.dart` and `~/Projects/DM/apps/student_exam_app/lib/src/home_shell.dart`
- Test: `test/features/home/{parent_home_view,student_home_view}_test.dart`

**Interfaces:**
- Consumes `GET /family/home`.
- Produces:
  - `ParentHomeView(ParentHome)`:
    - the teacher hero;
    - the group and its schedule, with day names in Arabic;
    - this month's attendance and homework counts, plus the last 5 days;
    - the latest exam;
    - the money card, from `currentInvoice` (status pill, `remaining`, `payBy`), `outstandingTotal`, `creditBalance` and `lastPayment`.
  - `StudentHomeView(StudentHome)`: the same without money. The `subscription.state` pill:

    | State | Pill |
    |---|---|
    | `overdue` | `متأخر` (brick) |
    | `due` | `مطلوب سداد` (gold) |
    | `paid` | `مسدد` (ok) |
    | `none` | hidden |

  - Statuses come from the server: invoice `overdue` is already derived, and `today` is shown as the date header.
- [ ] **Step 1: Failing tests.**
  - The student view's widget tree contains no `AmountText` and no text matching `\d+\.\d\d` or `ج.م` (Review Focus 2).
  - Parent view with `currentInvoice: null` shows `لا توجد فاتورة لهذا الشهر`.
  - Device clock 2030 with server `today: "2026-12-10"` shows ديسمبر 2026.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): parent and student home`.

### Task 10: Attendance and homework by month

**Files:**
- Create: `apps/family/lib/features/{attendance,homework}/**`
- Port from: `~/Projects/DM/apps/parent_app/lib/features/attendance/attendance_screen.dart` and `homework/{homework_screen,widgets/homework_calendar}.dart`
- Test: `test/features/attendance/attendance_page_test.dart`, `test/features/homework/homework_page_test.dart`

**Interfaces:**
- Consumes `GET /family/attendance?month=` and `GET /family/homework?month=`. Read the shapes in `FAMILY_API.md`.
- Produces:
  - A month header with previous and next buttons, bounded to `2020-01` up to the server month plus 2.
  - A calendar with status dots: present is `ok`, absent is `brick`, late is `goldDeep`.
  - Homework: done, not_done, late and not_submitted.
  - Teacher `notes` are shown only when present, which is only in parent scope.
- [ ] **Step 1: Failing tests.**
  - The next button is disabled at the server month plus 2.
  - Notes are absent in the student render.
  - An unknown status `"excused"` renders as text.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): attendance and homework calendars`.

### Task 11: Money (parent only)

**Files:**
- Create: `apps/family/lib/features/money/{money_page,invoice_tile,payment_tile}.dart`
- Port from: `~/Projects/DM/apps/parent_app/lib/features/payments/{payments_screen,payments_cubit}.dart`
- Test: `test/features/money/money_page_test.dart`

**Interfaces:**
- Consumes `GET /family/money`. The route is reachable only from a parent entry; the router guards it.
- Produces:
  - Summary: `outstandingTotal` as `AmountText(size: AmountSize.hero)`, and `creditBalance` shown as is, including negative values.
  - The invoice list: month name, status pill, `paid` of `net`, `remaining` and `payBy`. A cancelled invoice is greyed out with its reason in Arabic:

    | `cancelReason` | Label |
    |---|---|
    | `manual` | ألغاها المدرس |
    | `holiday` | إجازة |
    | `no_sessions` | لا حصص |

  - The payment list, with kinds payment, `credit_applied` and refund, and methods نقدي, إنستاباي, محفظة and أخرى.
  - A "contact the teacher" button opens wa.me to `contactPhone` with the text `استفسار عن حساب <studentName> لشهر <month>`.
- [ ] **Step 1: Failing tests.**
  - Navigating to `/money` with a student entry redirects home.
  - The fake API records no `/family/money` request for a student token (Review Focus 2).
  - A refund shows `استرداد`, and its month null renders `—`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): parent money view`.

### Task 12: Exams (list, trend, detail, graded paper)

**Files:**
- Create: `apps/family/lib/features/exams/{exams_page,exam_detail_page,trend_chart,graded_paper_viewer}.dart`
- Port from:
  - `~/Projects/DM/apps/parent_app/lib/features/exams/{exams_screen,widgets/score_trend_chart,widgets/exam_result_card,widgets/graded_paper_sheet}.dart`
  - `~/Projects/DM/apps/student_exam_app/lib/src/graded_paper_page.dart`
- Test: `test/features/exams/{exams_page,exam_detail_page}_test.dart`

**Interfaces:**
- Consumes `GET /family/exams?limit=20&before=` and `GET /family/exams/:examId`.
- Produces:
  - Pagination: stop on an empty page or a page shorter than `limit`. A page longer than `limit` is normal; it never ends inside a tie.
  - A trend line chart of `trend[].percent`, oldest first.
  - The detail view: score and total marks, percent, and per-answer rows of kind, correct (✓, ✗, or "awaiting grading" for null) and marks.
  - `gradedPaperUrls` are shown with pinch-zoom. On a storage `403`, refresh the exam detail once and retry the image.
  - A `404` on detail shows `هذه النتيجة لم تعد متاحة` and pops the page.
- [ ] **Step 1: Failing tests.**
  - A page with 23 items and `limit` 20 continues paging, and a page with 7 stops.
  - An image 403 refetches the detail exactly once.
  - `status: "essay_pending"` with a null score renders `قيد التصحيح`.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): exam results, trend and graded paper`.

### Task 13: Teacher page and contact

**Files:**
- Create: `apps/family/lib/features/teacher/teacher_page.dart`
- Port from: `~/Projects/DM/apps/parent_app/lib/core/widgets/teacher_links.dart`
- Test: `test/features/teacher/teacher_page_test.dart`

**Interfaces:**
- Consumes `GET /family/teacher`.
- Produces:
  - The avatar, `TeacherCopy`-style title, `slogan`, `bio`, subjects, and the localised grades.
  - Links by platform, with an icon per `website|youtube|facebook|tiktok|instagram|telegram|x|whatsapp`, opened externally.
  - The contact phone opens wa.me as `https://wa.me/2<phone without leading 0>`, or the dialer.
  - The honorific helper is the same table as Phase 3 Task 16. Copy the four-row map into `apps/family/lib/core/honorific.dart`; it is only 8 strings.
- [ ] **Step 1: Failing test.** `contactPhone 01012345678` gives the wa.me link `https://wa.me/201012345678`. A null slogan hides the row. An unknown platform shows a generic link icon.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): teacher profile and contact`.

### Task 14: Notifications (list, seen, mute)

**Files:**
- Create: `apps/family/lib/features/notifications/{notifications_page,notification_prefs_page,notifications_cubit}.dart`
- Port from: `~/Projects/DM/apps/parent_app/lib/features/notifications/**`
- Test: `test/features/notifications/notifications_cubit_test.dart`

**Interfaces:**
- Consumes `GET /family/notifications?limit=30&before=`, `POST /family/notifications/seen {upTo}` and `GET`/`PUT /family/notification-preferences`.
- Produces:
  - A merged inbox across all keys, newest first, each item tagged with its child and teacher.
  - Opening the inbox marks each key seen up to its newest visible item, one `seen` per key.
  - A tap deep-links by `kind` and `data`:

    | Kind | Opens |
    |---|---|
    | `exam_result` | exam detail |
    | `payment_recorded` | money (parent only) |
    | `attendance_*` | attendance month of `data.date` |
    | `homework` | homework month |

  - The preferences page is per key: toggles for that key's `available` kinds, then `PUT` the whole `mutedKinds` list.
  - The app-icon badge is the sum of `unseen` over the keys.
- [ ] **Step 1: Failing tests.**
  - Two keys merge in order.
  - Opening the inbox sends exactly one `seen` per key with that key's newest id.
  - A student key's prefs never offer `payment_recorded`.
  - A `seen` that answers `404` is ignored silently.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): notifications inbox, seen marks and per-key mute`.

### Task 15: Push (optional FCM)

**Files:**
- Create: `apps/family/lib/platform/push.dart`
- Port the channels and handlers from: `~/Projects/DM/apps/parent_app/lib/features/push/**` and `~/Projects/DM/apps/student_exam_app/lib/src/push.dart`
- Test: `test/platform/push_test.dart`, through an injected `FirebaseFacade` and `LocalNotifier`.

**Interfaces:**
- Produces:
  - `FamilyPush.init() → Future<bool>`. It is `false` and a no-op when `!Env.pushConfigured`. Otherwise it runs `Firebase.initializeApp(options: FirebaseOptions(...))`, creates the channels, requests `POST_NOTIFICATIONS`, and registers the current FCM token on **every** key with `PUT /family/push-token`. Token refresh re-registers all keys.
  - `FamilyPush.onMessage(RemoteMessage m)`:
    - drop it when `seen_push` has `data.notificationId`;
    - otherwise record it;
    - find the key by `(data.tenantId, data.studentId)` and `data.audience`: `parent` needs a parent-scope key, `student` a student-scope key, and `both` either;
    - with no match, ignore it;
    - otherwise show a local notification (when the app is in the foreground and no exam is open) and refresh that key's visible routes. Taps deep-link as in Task 14.
  - `seen_push` keeps 500 rows, dropping the oldest.
- [ ] **Step 1: Failing tests.** The Review Focus 4 cases:
  - unknown tenant and student: no notification;
  - a duplicate id: 1 notification;
  - `audience: parent` with only a student key: ignored;
  - empty defines: `init()` returns false and the Firebase facade is never called.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): optional FCM with per-key routing and dedupe`.

### Task 16: LAN exam I (credentials, discovery, server verification, login)

**Files:**
- Create: `apps/family/lib/features/lan_exam/{lan_credentials_store,lan_discovery,lan_client,lan_connect_page,lan_cubit}.dart`
- Port from: `~/Projects/DM/apps/student_exam_app/lib/src/{discovery,connect_page}.dart`. Change the beacon magic to `mudarris-exam/1` and filter by `tenantId`.
- Test: `test/features/lan_exam/{lan_credentials_store,lan_client,lan_cubit}_test.dart`, against `FakeLanServer` and `FakeFamilyApi`.

**Interfaces:**
- Consumes `FamilyApi.lanCredentials`, `LAN_EXAM_PROTOCOL.md`, and `constantTimeEquals` (Phase 3 Task 2).
- Produces:
  - `LanCredentialsStore`:
    - `refresh(entryId)` stores the body, fetched online when the app opens and whenever unused challenges drop below 5;
    - `takeChallenge(entryId, version) → Challenge?` removes the challenge it returns, so each one is used once;
    - `ticket(entryId, version)`.
  - `LanDiscovery.listen({int port = 45454}) → Stream<LanServer{ip, port, tenantId, examId}>`. It accepts only `app == 'mudarris-exam/1'`, private IPv4 senders, and `tenantId` values that are present in the keyring.
  - `LanClient.verify(LanServer s, {required int version}) → VerifyResult {verified, unverified(noChallenges), failed, unknownVersion}`:
    - It takes a challenge and calls `GET /api/lan-proof?nonce=&version=`.
    - It checks `tenantId` and compares the proof in constant time.
    - It tries the newest version first. On `unknown_version` it falls back to the next version in the credentials.
  - `LanClient.login(s, entry) → LoginResult {session(examUrl), awaitingApproval, badTicket, examNotRunning}`. It posts `{studentId, ticketVersion, ticket}` and polls a `202` every `pollAfterMs`.
  - The UI (`lan_connect_page`):
    - `ابحث عن امتحان المدرس…` with a 30 s timeout hint: `تأكد أنك متصل بشبكة الـ Hotspot الخاصة بالمدرس`;
    - with several entries on the phone, the user picks the child and teacher whose `tenantId` matches;
    - `unverified` gives a confirmation dialog;
    - `failed` gives a hard refusal.
- [ ] **Step 1: Failing tests.** The Review Focus 5 cases:
  - A fake server with the right secret is `verified`.
  - A wrong secret is `failed`.
  - With no challenges it is `unverified`.
  - After a rotation the server holds only v1 while the credentials hold v2 and v1: verification falls back to v1 and succeeds.
  - A beacon from `8.8.8.8` is ignored.
  - A beacon for a tenant not in the keyring is ignored.
  - A challenge is never reused.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): LAN exam discovery, tenant verification and ticket login`.

### Task 17: LAN exam II (the kiosk shell and native guard)

**Files:**
- Create: `apps/family/lib/features/lan_exam/exam_kiosk_page.dart`, `lib/platform/exam_guard.dart`
- Create: `apps/family/android/app/src/main/kotlin/online/mudarris/family/MainActivity.kt`
- Port from: `~/Projects/DM/apps/student_exam_app/lib/src/{exam_page,guard}.dart` and `MainActivity.kt`, with these changes:
  - `FLAG_SECURE` is set **only while the kiosk page is open**, through the channel methods `secureOn`/`secureOff`. The rest of the app may be screenshotted.
  - The channel name becomes `online.mudarris.family/exam_guard`.
- Test: `test/features/lan_exam/exam_kiosk_page_test.dart`, with a fake `MethodChannel` and a fake WebView controller through `webview_flutter_platform_interface`.

**Interfaces:**
- Produces:
  - `ExamGuard` with `secureOn`/`secureOff`, `startLockTask`/`stopLockTask`, `isLocked`, `bindToWifi`, `isInMultiWindow`, and the callbacks `onMultiWindow` and `onFocus`.
  - `ExamKioskPage(server, examUrl)`. On open it calls `secureOn`, `bindToWifi`, `startLockTask` and `WakelockPlus.enable()`, then loads `http://<ip>:<port><examUrl>`.
    - Focus loss and multi-window post `/api/presence` with `hidden`, `visible` or `multi_window`.
    - App backgrounding posts `left_app`.
    - The back button is swallowed while the exam runs.
    - It exits when the page navigates to `/done`, or when the server says ended, which is detected by the existing page events ported from Badawy. Exiting calls `stopLockTask`, `secureOff` and `WakelockPlus.disable()`.
    - Local notifications are suppressed while `ExamKioskPage.isOpen`.
- [ ] **Step 1: Failing tests.**
  - Opening calls `secureOn`, `bindToWifi` and `startLockTask` in that order.
  - Leaving calls `/api/presence` with `left_app` (Review Focus 5).
  - Closing calls `stopLockTask` and `secureOff`.
  - Back is swallowed.
- [ ] **Step 2:** FAIL. **Step 3:** Implement the Dart side and port the Kotlin. The Kotlin is verified on a device in Task 19. **Step 4:** PASS.
- [ ] **Step 5:** Commit `feat(family): LAN exam kiosk with screen pinning, FLAG_SECURE and Wi-Fi binding`.

### Task 18: Settings, key management, about

**Files:**
- Create: `apps/family/lib/features/settings/{settings_page,keys_page,about_page}.dart`
- Test: `test/features/settings/keys_page_test.dart`

**Interfaces:**
- Produces:
  - The keys page lists every entry: child, teacher, scope (`ولي أمر` / `طالب`), and the date added. "Remove" runs `DELETE /family/push-token` with that token (best effort), then `KeyringStore.remove`. There is no server-side self-revoke route; the teacher revokes devices.
  - The settings page links to theme, which follows the system and offers no override in v1, and to notifications (Task 14) and keys.
  - The about page shows the version, «مدرّس», and a privacy note: `لا يوجد حساب ولا كلمة مرور. كل كود يفتح بيانات طالب واحد عند مدرس واحد فقط.`
  - Lost phone, in the help text: `في حالة تغيير الهاتف: امسح الكروت مرة أخرى أو اطلب من كل مدرس إرسال الكود.`
- [ ] **Step 1: Failing test.** Removing an entry deletes its token, its cache rows and its push registration (the fake records a `DELETE /family/push-token`), and the child group stays when another entry remains.
- [ ] **Step 2:** FAIL. **Step 3:** Implement. **Step 4:** PASS. **Step 5:** Commit `feat(family): settings and key management`.

### Task 19: Release APK and the device smoke test

**Files:**
- Create: `apps/family/tool/build_release.sh`, the same as Phase 3 Task 35 with the output `dist/mudarris-family-<version>-arm64.apk`.
- Modify: `docs/RUNBOOK.md` "Android signing". Add one line: the Family app uses the same upload keystore, through `apps/family/android/key.properties`, which is gitignored.

**Interfaces:** none new.

- [ ] **Step 1:** `bash tool/build_release.sh --dry-run` exits 0 with the command, and exits 1 without `key.properties`.
- [ ] **Step 2: Real build.** Before it, run `flutter clean` in `apps/teacher` to keep at least 3 GB free. Afterwards, `git status` shows no `.jks` or `key.properties`.
- [ ] **Step 3: Device smoke test** against staging, after `adb install -r`:
  1. Scan a printed card's parent QR (Phase 3 Task 34), and the home view shows the money.
  2. Scan the student QR of the same child. The same child group gets a second chip, and student mode shows no amounts.
  3. Add a second teacher's code for the same child; the grouping holds.
  4. The teacher collects a payment. The `payment_recorded` push arrives when FCM is configured, otherwise the inbox shows it after pull-to-refresh.
  5. The teacher rotates the parent code. The parent key drops with the message, and the student key still works.
  6. Join the teacher's hotspot with mobile data on. The app finds the server, verifies it, logs in, and the screen is pinned. Taking a screenshot gives a black image. Leaving is reported on the teacher's live control page.
  7. Submit, and the result appears on the teacher app.
- [ ] **Step 4:** Commit `build(family): release build script` (no binaries).

---

## Later (not in v1)

- **F1 Keyring export and backup**, as a later option from the spec: an encrypted QR or file export of the codes.
- **F2 Parent web portal**: dropped in v1 per the spec.
- **F3 Teacher logo and cover**: rendered as soon as Phase 5 fills `branding.logoUrl` and `accentColor`. The app already handles both.
- **F4 iOS build.** The code stays iOS-clean, except the Android-only kiosk guard behind `lib/platform/`.
- **F5 In-app dark/light override.**

## Decisions made in this plan (owner to confirm)

1. **One small API addition** (Task 1): `GET /family/exam-lan/credentials`. It returns per-student LAN tickets and pre-signed challenge pairs, so a student phone can verify the teacher's LAN server **offline** without ever holding the tenant secret, and the server can authenticate the student without the card code. The secret never leaves staff devices that hold `run_exams`.
2. **There is one local encrypted DB for the whole Family app**, not one per key. Rows are keyed by `entry_id`, and a 401 deletes that entry's rows.
3. **Mode follows the selected key.** A child with both a parent and a student key defaults to parent mode, and the user can switch with the teacher chips.
4. **Auto-grouping is conservative:** equal normalised names, or a word-prefix match of at least 2 words. Everything else is manual (merge, split, rename).
5. **`FLAG_SECURE` only during the exam**, unlike Badawy's whole-app flag, so parents can screenshot payments to send them.
6. **Re-redeeming a code for an existing (tenant, student, scope)** replaces the token in place.
7. **App label `مدرّس للعائلة`** and package `online.mudarris.family`.

## Exit criteria (roadmap Phase 4)

- `flutter test` passes in `apps/family`, and `dart test` passes in `packages/mudarris_api`.
- The API e2e tests pass, including `family-exam-lan` and the family doc drift test.
- The Task 19 smoke checklist passes on a real device against staging, with a Phase 3 teacher APK.
- The signed `dist/mudarris-family-<version>-arm64.apk` exists.
