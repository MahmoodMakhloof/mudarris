#!/usr/bin/env bash
# Usage: apply_brand_icons.sh <app_dir> [--variant teacher|family] [--check]
# Copies Phase 0 brand PNGs into <app_dir>/assets/icon, writes the
# flutter_launcher_icons pubspec section and runs the generator.
# Both variants use the same mark (apps differ by label only in v1).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="${BRAND_PNG_DIR:-$ROOT/packages/brand/assets/png}"
FILES=(icon-1024.png:1024 adaptive-foreground-432.png:432 adaptive-background-432.png:432 adaptive-monochrome-432.png:432)

APP="" ; VARIANT="teacher" ; CHECK=0
while [ $# -gt 0 ]; do
  case "$1" in
    --variant) VARIANT="${2:-}"; shift 2 ;;
    --check) CHECK=1; shift ;;
    *) APP="$1"; shift ;;
  esac
done
case "$VARIANT" in teacher|family) ;; *) echo "unknown variant: $VARIANT" >&2; exit 2 ;; esac

for e in "${FILES[@]}"; do
  f="${e%%:*}"; w="${e##*:}"
  if [ ! -f "$SRC/$f" ] || [ "$(sips -g pixelWidth "$SRC/$f" 2>/dev/null | awk '/pixelWidth/{print $2}')" != "$w" ]; then
    echo "Phase 0 brand exports missing: $f" >&2
    exit 1
  fi
done
[ "$CHECK" = 1 ] && exit 0

[ -n "$APP" ] && [ -f "$APP/pubspec.yaml" ] || { echo "usage: $0 <app_dir> [--variant teacher|family] [--check]" >&2; exit 2; }
mkdir -p "$APP/assets/icon"
for e in "${FILES[@]}"; do cp "$SRC/${e%%:*}" "$APP/assets/icon/"; done

# Replace any existing flutter_launcher_icons top-level block, then append.
tmp="$(mktemp)"
awk '/^flutter_launcher_icons:/{skip=1; next} skip && /^[^ \t#]/{skip=0} !skip' "$APP/pubspec.yaml" > "$tmp"
cat >> "$tmp" <<'YAML'

flutter_launcher_icons:
  android: true
  ios: false
  min_sdk_android: 24
  image_path: assets/icon/icon-1024.png
  adaptive_icon_foreground: assets/icon/adaptive-foreground-432.png
  adaptive_icon_background: assets/icon/adaptive-background-432.png
  adaptive_icon_monochrome: assets/icon/adaptive-monochrome-432.png
YAML
mv "$tmp" "$APP/pubspec.yaml"

(cd "$APP" && dart run flutter_launcher_icons)
