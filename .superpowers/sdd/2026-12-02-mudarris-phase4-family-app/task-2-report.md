# Task 2 report: family wire models and FamilyApi

Status: DONE. Tests: mudarris_api `dart test` 304 pass, `dart analyze` clean; apps/teacher `flutter analyze` clean (no code touched).

- ApiClient: `AuthMode.family` removed (P4-7), added `baseUrl` getter; only `staff` refreshes. Existing api_client tests updated to send an explicit `Authorization: Family` header with `AuthMode.none`.
- FamilyApi: redeem, get (200 -> etag verbatim + body, 304 -> body null), pushToken, deletePushToken, prefs, setPrefs, seen, lanCredentials. Base path appended (test sees /api/family/home). Release refuses non-https (`isRelease` param, defaults to dart.vm.product).
- Models: me, teacher, student, home (ParentHome / StudentHome, scope-checked, FormatException on mismatch), attendance, homework, money, exams, notifications, prefs, lan_credentials. Money/Marks typed; percent num?.
- Enums are prefixed `Family...` (except FamilyScope) because `StudentStatus`, `PaymentMethod` etc. already exist in feed_enums and collided in the barrel. Unknown -> `unknown`; several models also expose `statusRaw`/`kindRaw`.
- Doc-driven test parses docs/FAMILY_API.md, covers every route with a Response block (14), runs with `<optional>` as null and as absent key.
- Not changed: pubspec.yaml (no new deps needed), lib/testing.dart (no FakeFamilyApi in Task 2 files list). untracked packages/mudarris_api/pubspec.lock left uncommitted.
