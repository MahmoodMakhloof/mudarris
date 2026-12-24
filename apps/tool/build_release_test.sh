#!/usr/bin/env bash
# Tests of build_release.sh --dry-run. Run: bash apps/tool/build_release_test.sh
set -uo pipefail
S="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/build_release.sh"
T="$(mktemp -d /tmp/mudarris-build.XXXXXX)"
trap 'rm -rf "/tmp/${T#/tmp/}"' EXIT
mkdir -p "$T/app/android" "$T/dist"
printf 'name: x\nversion: 2.3.4+7\n' >"$T/app/pubspec.yaml"
export MUDARRIS_APP_DIR="$T/app" MUDARRIS_DIST_DIR="$T/dist" MUDARRIS_FREE_GB=50 BUILD_NUMBER=42
unset API_BASE_URL WEB_BASE_URL FCM_API_KEY FCM_APP_ID FCM_PROJECT_ID FCM_SENDER_ID AAB BUILD_NAME PLATFORMS
FAIL=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got $2, want $3"; FAIL=1; fi; }
has() { if grep -qF -- "$3" <<<"$2"; then echo "ok   $1"; else echo "FAIL $1: $2"; FAIL=1; fi; }
hasnt() { if grep -qF -- "$3" <<<"$2"; then echo "FAIL $1: $2"; FAIL=1; else echo "ok   $1"; fi; }

out="$(bash "$S" teacher --dry-run 2>&1)"; is "no signing file: exit 1" $? 1
has "and it says which" "$out" "android/key.properties missing"
touch "$T/app/android/key.properties"

out="$(bash "$S" teacher --dry-run 2>&1)"; is "dry run: exit 0" $? 0
has "the exact build" "$out" "+ flutter build apk --release --target-platform android-arm,android-arm64 --build-name 2.3.4 --build-number 42 --dart-define=APP_VERSION=2.3.4 --dart-define=APP_BUILD=42 --dart-define=API_BASE_URL=https://mudarris.online/api"
has "the file is named after the version" "$out" "$T/dist/mudarris-teacher-2.3.4.apk"
hasnt "no push settings when there are none" "$out" FCM_
hasnt "no bundle unless asked" "$out" appbundle
is "a dry run makes nothing" "$(ls -A "$T/dist")" ""

out="$(FCM_API_KEY=k FCM_PROJECT_ID=p WEB_BASE_URL=https://w.test API_BASE_URL=https://x.test/api bash "$S" teacher --dry-run 2>&1)"
has "push settings when set" "$out" "--dart-define=API_BASE_URL=https://x.test/api --dart-define=WEB_BASE_URL=https://w.test --dart-define=FCM_API_KEY=k --dart-define=FCM_PROJECT_ID=p"
hasnt "and only those" "$out" FCM_APP_ID
hasnt "the family app has no website address" "$(WEB_BASE_URL=https://w.test bash "$S" family --dry-run 2>&1)" WEB_BASE_URL

out="$(AAB=1 BUILD_NAME=3.0.0 bash "$S" family --dry-run 2>&1)"
has "the bundle for Google Play" "$out" "+ flutter build appbundle --release --target-platform android-arm,android-arm64 --build-name 3.0.0 --build-number 42"
has "beside the apk" "$out" "$T/dist/mudarris-family-3.0.0.aab"

first="$(BUILD_NUMBER='' bash "$S" family --dry-run 2>&1 | tail -1 | grep -oE '[0-9]+\)$' | tr -d ')')"
is "the clock gives a number Android takes" "$((first > 250000000 && first < 2100000000))" 1

# What Firebase gives for both apps, as one file.
E="$(dirname "$S")/fcm_env.sh"
app() { printf '{"client_info":{"mobilesdk_app_id":"1:77:android:%s","android_client_info":{"package_name":"online.mudarris.%s"}},"api_key":[{"current_key":"AIza-k"}]}' "$1" "$1"; }
both="{\"project_info\":{\"project_number\":\"77\",\"project_id\":\"mudarris-1\"},\"client\":[$(app teacher),$(app family)]}"
is "each app gets its own id" "$(bash "$E" family <<<"$both")" $'FCM_PROJECT_ID=mudarris-1\nFCM_SENDER_ID=77\nFCM_API_KEY=AIza-k\nFCM_APP_ID=1:77:android:family'
out="$(bash "$E" family <<<"${both/,\{\"client_info\"*family*/]\}}" 2>&1)"; is "an app that is not in the file: exit 1" $? 1
has "and it says which" "$out" "online.mudarris.family is not in that file"
bash "$E" teacher <<<"nonsense" >/dev/null 2>&1; is "a file that is none: exit 1" $? 1
bash "$E" teacher <<<"${both/mudarris-1/a b=c}" >/dev/null 2>&1; is "nothing odd reaches the build" $? 1

BUILD_NAME=1.0 bash "$S" family --dry-run >/dev/null 2>&1; is "a version has three numbers" $? 1
MUDARRIS_FREE_GB=2 bash "$S" family --dry-run >/dev/null 2>&1; is "a full disk: exit 1" $? 1
bash "$S" >/dev/null 2>&1; is "no app: exit 2" $? 2
bash "$S" family --nope >/dev/null 2>&1; is "unknown option: exit 2" $? 2
exit $FAIL
