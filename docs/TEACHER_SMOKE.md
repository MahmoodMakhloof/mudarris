# Teacher app release: owner checklist

What only a real phone in a real room can show. The release build itself, its signature, and the main flows on an old and a new
Android run on every change (`android` and `device` workflows).

## A. The build
- [ ] The apps come from a «release» run ([RUNBOOK.md#android-signing](RUNBOOK.md#android-signing)), installed from the download page.
- [ ] The folder with the signing key is copied to a second place.

## B. Device smoke (against the live server)
1. [ ] Log in.
2. [ ] Complete onboarding.
3. [ ] Create a group and a student.
4. [ ] Scan the card QR: attendance is marked.
5. [ ] Airplane mode, collect a payment, go back online: the payment syncs and the pending mark clears.
6. [ ] On a second phone log in as the assistant: the payment appears within 5 s (WebSocket).
7. [ ] Prepare an exam, turn the hotspot on, run it with the Family app (Phase 4) or a browser by card code plus approval.
8. [ ] The results reach the API.
9. [ ] Print a card sheet.
10. [ ] Mark a student absent: his parent's phone says so with the app closed ("Push" in [RUNBOOK.md](RUNBOOK.md#push-fcm)).
11. [ ] «الإعدادات», «كلّمنا»: the page has your WhatsApp number, and the button opens a chat with it.

## C. Checks parked by earlier tasks
- [ ] Staff push, app killed: with the FCM_* defines built in, force-stop the app, trigger a push from the API; the notification shows and tapping opens the right screen. (Task 34: there is no background handler; data-only pushes must not show.)
- [ ] Printed Arabic card (real printer, step 9): Arabic shaping correct (no disconnected letters), QR scans at 18 mm, the card fits the cut size without clipping.
- [ ] LAN exam with the Family kiosk end to end: kiosk opens `/exam?s=`, student completes the exam, `/done` exits the kiosk.
- [ ] Hotspot URL and QR are shown on the live exam page and the QR opens the exam entry from a second phone.
- [ ] Foreground-service exam running more than 30 min with the screen off: server stays up, answers keep arriving, no kill by battery optimization.
- [ ] DB encryption: the DB file header is not `SQLite format 3` (debug and release/R8 builds).
- [ ] Delete `db_key` via `run-as`: the DB is moved aside as `*.unreadable-*`, a fresh pull happens, no crash, and the recovery notice is shown.
- [ ] PIN unlock on a low-end device: if it takes more than 1.5 s, lower PBKDF2 iterations (minimum 100k) via the versioned record.
- [ ] The splash is the app's green with the mark in the middle, with no black or white flash before or after it.
