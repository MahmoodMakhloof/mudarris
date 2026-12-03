#!/usr/bin/env bash
# Release APK build for the Mudarris teacher app.
# Usage: tool/build_release.sh [--dry-run]
#
# --dry-run prints every command and runs none (only the read-only checks run).
# Env: API_BASE_URL (default https://mudarris.online/api, ruling P3-1),
#      WEB_BASE_URL, FCM_API_KEY/FCM_APP_ID/FCM_PROJECT_ID/FCM_SENDER_ID (each
#      becomes a --dart-define only when set and non-empty).
# Test hooks: MUDARRIS_APP_DIR, MUDARRIS_DIST_DIR, MUDARRIS_FREE_GB.
set -euo pipefail

DRY=0
case "${1:-}" in
  "") ;;
  --dry-run) DRY=1 ;;
  *) echo "usage: $0 [--dry-run]" >&2; exit 2 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="${MUDARRIS_APP_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)}"
REPO_DIR="$(cd "$APP_DIR/../.." && pwd)"
DIST_DIR="${MUDARRIS_DIST_DIR:-$REPO_DIR/dist}"

run() {
  if [ "$DRY" = 1 ]; then echo "+ $*"; else echo "+ $*"; "$@"; fi
}

# 1. Disk space (macOS df -g: field 4 of line 2 is Available GiB).
FREE_GB="${MUDARRIS_FREE_GB:-$(df -g ~ | awk 'NR==2{print $4}')}"
if [ "$FREE_GB" -lt 3 ]; then
  echo "need ≥3 GB free; run flutter clean in apps/family and ~/Projects/DM/apps/*" >&2
  exit 1
fi

# 2. Signing config.
if [ ! -f "$APP_DIR/android/key.properties" ]; then
  echo "android/key.properties missing: see docs/RUNBOOK.md#android-signing" >&2
  exit 1
fi

VERSION="$(awk '/^version:/{print $2; exit}' "$APP_DIR/pubspec.yaml")"
VERSION="${VERSION%%+*}"
[ -n "$VERSION" ] || { echo "cannot read version from pubspec.yaml" >&2; exit 1; }

DEFINES=("--dart-define=API_BASE_URL=${API_BASE_URL:-https://mudarris.online/api}")
for v in WEB_BASE_URL FCM_API_KEY FCM_APP_ID FCM_PROJECT_ID FCM_SENDER_ID; do
  if [ -n "${!v:-}" ]; then DEFINES+=("--dart-define=$v=${!v}"); fi
done

APK_SRC="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
APK_DST="$DIST_DIR/mudarris-teacher-$VERSION-arm64.apk"

cd "$APP_DIR"
# 3. Dependencies (online pub is the owner's Mac; fine).
run flutter pub get
# 4. Build.
run flutter build apk --release --target-platform android-arm64 "${DEFINES[@]}"
# 5. Copy + checksum.
run mkdir -p "$DIST_DIR"
run cp "$APK_SRC" "$APK_DST"
if [ "$DRY" = 1 ]; then
  echo "+ shasum -a 256 $APK_DST"
else
  shasum -a 256 "$APK_DST"
fi
# 6. Give the space back.
run flutter clean
