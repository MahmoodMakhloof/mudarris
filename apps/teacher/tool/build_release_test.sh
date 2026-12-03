#!/usr/bin/env bash
# Tests for build_release.sh --dry-run. Run: bash tool/build_release_test.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/build_release.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/app/android" "$T/dist"
printf 'name: x\nversion: 2.3.4+7\n' > "$T/app/pubspec.yaml"
export MUDARRIS_APP_DIR="$T/app" MUDARRIS_DIST_DIR="$T/dist" MUDARRIS_FREE_GB=50
unset API_BASE_URL WEB_BASE_URL FCM_API_KEY FCM_APP_ID FCM_PROJECT_ID FCM_SENDER_ID
FAIL=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; FAIL=1; }

# missing key.properties -> exit 1 + message
out="$(bash "$S" --dry-run 2>&1)"; rc=$?
[ $rc -eq 1 ] && ok "missing key.properties exits 1" || bad "missing exit=$rc"
echo "$out" | grep -q "android/key.properties missing" && ok "missing message" || bad "missing message: $out"

touch "$T/app/android/key.properties"

# default dry-run
out="$(bash "$S" --dry-run 2>&1)"; rc=$?
[ $rc -eq 0 ] && ok "dry-run exits 0" || bad "dry-run exit=$rc: $out"
exp="+ flutter build apk --release --target-platform android-arm64 --dart-define=API_BASE_URL=https://mudarris.online/api"
echo "$out" | grep -qxF "$exp" && ok "exact build command" || bad "build command: $out"
echo "$out" | grep -q "FCM_" && bad "FCM define leaked when unset" || ok "no FCM defines when unset"
echo "$out" | grep -qF "$T/dist/mudarris-teacher-2.3.4-arm64.apk" && ok "dist name from pubspec" || bad "dist name"
[ -z "$(ls -A "$T/dist")" ] && ok "dry-run created nothing" || bad "dry-run wrote to dist"

# FCM only when set, API override
out="$(FCM_API_KEY=k FCM_PROJECT_ID=p API_BASE_URL=https://x.test/api bash "$S" --dry-run 2>&1)"
echo "$out" | grep -qF -- "--dart-define=API_BASE_URL=https://x.test/api --dart-define=FCM_API_KEY=k --dart-define=FCM_PROJECT_ID=p" && ok "FCM defines when set" || bad "fcm: $out"
echo "$out" | grep -q "FCM_APP_ID\|FCM_SENDER_ID" && bad "unset FCM leaked" || ok "unset FCM omitted"

# disk check
out="$(MUDARRIS_FREE_GB=2 bash "$S" --dry-run 2>&1)"; rc=$?
[ $rc -eq 1 ] && echo "$out" | grep -qF "need ≥3 GB free; run flutter clean in apps/family and ~/Projects/DM/apps/*" && ok "disk check" || bad "disk check rc=$rc $out"

# bad arg
bash "$S" --nope >/dev/null 2>&1; [ $? -eq 2 ] && ok "bad arg exits 2" || bad "bad arg"
exit $FAIL
