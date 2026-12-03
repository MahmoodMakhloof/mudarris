# Teacher app release: owner checklist

Everything here is run by the owner on a real Mac and phone. Signing setup: [RUNBOOK.md#android-signing](RUNBOOK.md#android-signing).

## A. Real build
- [ ] `bash apps/teacher/tool/build_release.sh --dry-run` prints the build command, exit 0.
- [ ] Real run (export `FCM_API_KEY FCM_APP_ID FCM_PROJECT_ID FCM_SENDER_ID` first if push is wanted): `dist/mudarris-teacher-<version>-arm64.apk` exists and the sha256 is printed.
- [ ] `git status` shows no `.jks`, no `key.properties`, no `dist/`.
- [ ] Keystore and both passwords are backed up (password manager + offline copy). Confirm to the team.

## B. Device smoke (`adb install -r dist/mudarris-teacher-*.apk`, against staging `https://mudarris.online/api` or a reachable dev API)
1. [ ] Log in.
2. [ ] Complete onboarding.
3. [ ] Create a group and a student.
4. [ ] Scan the card QR: attendance is marked.
5. [ ] Airplane mode, collect a payment, go back online: the payment syncs and the pending mark clears.
6. [ ] On a second phone log in as the assistant: the payment appears within 5 s (WebSocket).
7. [ ] Prepare an exam, turn the hotspot on, run it with the Family app (Phase 4) or a browser by card code plus approval.
8. [ ] The results reach the API.
9. [ ] Print a card sheet.

## C. Checks parked by earlier tasks
- [ ] Staff push, app killed: with the FCM_* defines built in, force-stop the app, trigger a push from the API; the notification shows and tapping opens the right screen. (Task 34: there is no background handler; data-only pushes must not show.)
- [ ] Printed Arabic card (real printer, step 9): Arabic shaping correct (no disconnected letters), QR scans at 18 mm, the card fits the cut size without clipping.
- [ ] LAN exam with the Family kiosk end to end: kiosk opens `/exam?s=`, student completes the exam, `/done` exits the kiosk.
- [ ] Hotspot URL and QR are shown on the live exam page and the QR opens the exam entry from a second phone.
- [ ] Foreground-service exam running more than 30 min with the screen off: server stays up, answers keep arriving, no kill by battery optimization.
- [ ] DB encryption: the DB file header is not `SQLite format 3` (debug and release/R8 builds).
- [ ] Delete `db_key` via `run-as`: the DB is moved aside as `*.unreadable-*`, a fresh pull happens, no crash, and the recovery notice is shown.
- [ ] PIN unlock on a low-end device: if it takes more than 1.5 s, lower PBKDF2 iterations (minimum 100k) via the versioned record.
- [ ] Splash background matches `#0A0A0B`.
