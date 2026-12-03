# Family app: release build and device smoke test

Owner-only steps. Nothing here was run by the implementer (no `flutter build`, no `adb`, no keystore). Use a real Android phone, a staging server, and a Phase 3 teacher APK. Signing setup: [RUNBOOK.md](RUNBOOK.md#android-signing).

## A. Release build

- [ ] 1. Create `apps/family/android/key.properties` (gitignored) pointing at the same upload keystore as the teacher app.
- [ ] 2. `bash apps/family/tool/build_release.sh --dry-run` exits 0 and prints the commands. Move `key.properties` away and rerun: it exits 1 with "android/key.properties missing".
- [ ] 3. Run `flutter clean` in `apps/teacher` first so at least 3 GB are free. Then, with push configured, export `FCM_API_KEY`, `FCM_APP_ID`, `FCM_PROJECT_ID`, `FCM_SENDER_ID` (and `API_BASE_URL` for staging) and run `bash apps/family/tool/build_release.sh`.
- [ ] 4. `dist/mudarris-family-<version>-arm64.apk` exists and its sha256 was printed. `git status` shows no `.jks`, no `key.properties`, no APK.
- [ ] 5. Release without signing must fail: in a scratch checkout without `key.properties`, `flutter build apk --release` in `apps/family` stops with the GradleException (it must never produce a debug-signed release).

## B. Device smoke test (against staging, after `adb install -r dist/mudarris-family-<version>-arm64.apk`)

- [ ] 1. Scan a printed card's parent QR (Phase 3 Task 34). The home view shows the money.
- [ ] 2. Scan the student QR of the same child. The same child group gets a second chip, and student mode shows no amounts.
- [ ] 3. Add a second teacher's code for the same child. The grouping holds.
- [ ] 4. The teacher collects a payment. The `payment_recorded` push arrives when FCM is configured; otherwise the inbox shows it after pull-to-refresh.
- [ ] 5. The teacher rotates the parent code. The parent key drops with the message, and the student key still works.
- [ ] 6. Join the teacher's hotspot with mobile data on. The app finds the server, verifies it, logs in, and the screen is pinned. A screenshot is a black image. Leaving is reported on the teacher's live control page.
- [ ] 7. Submit the exam, and the result appears on the teacher app.

## C. Parked device checks (from the Phase 4 reviews)

- [ ] **Push with the app killed (Task 15).** Swipe the app away, then have the teacher collect a payment. The notification still arrives. Firebase is initialised from Dart only (no google-services plugin); if the native service has no default app and nothing arrives, add google-services values via `resValues` from the dart-defines at build time.
- [ ] **FLAG_SECURE survives re-creation (Task 17).** During an exam, rotate the phone and trigger an activity re-creation (for example change font size or dark mode). Screenshots and the recent-apps thumbnail stay black throughout. Outside the exam, screenshots work again (parents screenshot payments).
- [ ] **Double-open guard (Task 17).** Open the exam entry twice quickly (double tap, or re-open from the list). Only one exam screen exists and the lock task is not acquired twice.
- [ ] **Lock task around the camera (Task 17).** In an essay question, open the camera/photo picker. Lock task pauses for it and resumes (screen pinned again) on return, with no way out of the app in between.
- [ ] **Escape hatch after server kill (Task 17).** Mid-exam, kill the teacher server. The student can leave through the escape hatch, the pin is released, and the app recovers to a normal state.
- [ ] **Wi-Fi binding with mobile data on (Task 18, review I1).** On the hotspot with mobile data enabled, discovery, verification and login all go over the Wi-Fi network (not mobile data), and normal API calls still work afterwards. Check the credential top-up: after redeeming a code, the exam LAN credentials are fetched, and a refresh never re-inserts a key that was removed.
- [ ] **Startup recovery screen (Task 4/8, review I4).** Force a real keystore failure (for example clear the app's Keystore-backed secrets, or restore app data onto another device). The app shows the startup recovery screen instead of crash-looping, and re-scan restores it.
- [ ] **Trend chart RTL direction (Task 10).** The owner checks the trend chart reads right to left (oldest on the right) and approves, or asks for a flip.
- [ ] **Release fails without key.properties.** Covered by A.5; record the result.
- [ ] **Family icon decision (Task 4).** The family icon may be identical to the teacher icon. The owner decides whether a distinct family icon is needed before release.
