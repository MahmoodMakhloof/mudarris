#!/usr/bin/env bash
# Release build of one app: apps/tool/build_release.sh <teacher|family> [--dry-run]
#
# Makes dist/mudarris-<app>-<version>.apk, one file for every phone (32 and 64 bit), and with AAB=1 the bundle Google Play wants
# beside it. Signed with android/key.properties (docs/RUNBOOK.md "Android signing"). --dry-run prints every command and runs none.
#
# Env: BUILD_NAME (default: the version in pubspec.yaml), BUILD_NUMBER (default: the clock, so a later build is always newer),
#      API_BASE_URL (default https://mudarris.online/api, ruling P3-1), WEB_BASE_URL (teacher only) and
#      FCM_API_KEY/FCM_APP_ID/FCM_PROJECT_ID/FCM_SENDER_ID (each becomes a --dart-define only when set and non-empty),
#      AAB=1, PLATFORMS (default android-arm,android-arm64).
# Test hooks: MUDARRIS_APP_DIR, MUDARRIS_DIST_DIR, MUDARRIS_FREE_GB.
set -euo pipefail

usage() { echo "usage: $0 <teacher|family> [--dry-run]" >&2; exit 2; }
APP="${1:-}"
case "$APP" in teacher | family) ;; *) usage ;; esac
DRY=0
case "${2:-}" in "") ;; --dry-run) DRY=1 ;; *) usage ;; esac

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_DIR="${MUDARRIS_APP_DIR:-$REPO_DIR/apps/$APP}"
DIST_DIR="${MUDARRIS_DIST_DIR:-$REPO_DIR/dist}"
run() {
  echo "+ $*"
  [ "$DRY" = 1 ] || "$@"
}

FREE_GB="${MUDARRIS_FREE_GB:-$(df -Pk "$REPO_DIR" | awk 'NR==2{print int($4/1048576)}')}"
[ "$FREE_GB" -ge 4 ] || { echo "4 GB of free disk are needed, there are $FREE_GB: run flutter clean in the other app" >&2; exit 1; }
[ -f "$APP_DIR/android/key.properties" ] || { echo "android/key.properties missing: see docs/RUNBOOK.md#android-signing" >&2; exit 1; }

VERSION="${BUILD_NAME:-$(awk '/^version:/{sub(/\+.*/, "", $2); print $2; exit}' "$APP_DIR/pubspec.yaml")}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "not a version: '$VERSION' (three numbers, like 1.0.0)" >&2; exit 1; }
# Year, day of the year, hour and minute: always growing, and far below Android's limit of 2100000000.
NUMBER="${BUILD_NUMBER:-$(date -u +%y%j%H%M)}"

# The app says to the user when a newer one is out, so it has to know which one it is.
FLAGS=(--build-name "$VERSION" --build-number "$NUMBER" "--dart-define=APP_VERSION=$VERSION" "--dart-define=APP_BUILD=$NUMBER"
  "--dart-define=API_BASE_URL=${API_BASE_URL:-https://mudarris.online/api}")
DEFINES=(FCM_API_KEY FCM_APP_ID FCM_PROJECT_ID FCM_SENDER_ID)
[ "$APP" = family ] || DEFINES=(WEB_BASE_URL "${DEFINES[@]}")
for v in "${DEFINES[@]}"; do
  if [ -n "${!v:-}" ]; then FLAGS+=("--dart-define=$v=${!v}"); fi
done

OUT="$DIST_DIR/mudarris-$APP-$VERSION"
cd "$APP_DIR"
run flutter pub get
run flutter build apk --release --target-platform "${PLATFORMS:-android-arm,android-arm64}" "${FLAGS[@]}"
run mkdir -p "$DIST_DIR"
run cp "$APP_DIR/build/app/outputs/flutter-apk/app-release.apk" "$OUT.apk"
if [ "${AAB:-}" = 1 ]; then
  run flutter build appbundle --release --target-platform android-arm,android-arm64 "${FLAGS[@]}"
  run cp "$APP_DIR/build/app/outputs/bundle/release/app-release.aab" "$OUT.aab"
fi
echo "$APP $VERSION ($NUMBER)"
