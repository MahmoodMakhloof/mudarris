#!/usr/bin/env bash
# Tests for apply_brand_icons.sh --check (no Flutter needed).
set -u
S="$(cd "$(dirname "$0")/.." && pwd)/apply_brand_icons.sh"
fail=0
empty="$(mktemp -d)"
out="$(BRAND_PNG_DIR="$empty" "$S" x --check 2>&1)"; rc=$?
[ $rc -eq 1 ] && [[ "$out" == "Phase 0 brand exports missing: icon-1024.png" ]] || { echo "FAIL missing: rc=$rc out=$out"; fail=1; }
"$S" x --check; rc=$?; [ $rc -eq 0 ] || { echo "FAIL real exports rc=$rc"; fail=1; }
"$S" x --variant family --check; [ $? -eq 0 ] || { echo "FAIL family"; fail=1; }
rm -rf "$empty"
# usage errors
"$S" x --variant >/dev/null 2>&1; [ $? -eq 2 ] || { echo "FAIL variant no value"; fail=1; }
"$S" x --bogus >/dev/null 2>&1; [ $? -eq 2 ] || { echo "FAIL unknown flag"; fail=1; }
# idempotent rewrite (stub dart so the generator is skipped)
t="$(mktemp -d)"; mkdir "$t/bin"; printf '#!/bin/sh\nexit 0\n' > "$t/bin/dart"; chmod +x "$t/bin/dart"
printf 'name: a\ndev_dependencies:\n  flutter_launcher_icons: ^0.14.4\n\nflutter_launcher_icons:\n  old: 1\n\n# trailing comment\nflutter:\n  x: 1\n' > "$t/pubspec.yaml"
PATH="$t/bin:$PATH" "$S" "$t" >/dev/null 2>&1; cp "$t/pubspec.yaml" "$t/p1"
PATH="$t/bin:$PATH" "$S" "$t" >/dev/null 2>&1
diff -q "$t/p1" "$t/pubspec.yaml" >/dev/null || { echo "FAIL not idempotent"; fail=1; }
grep -q '^# trailing comment' "$t/pubspec.yaml" || { echo "FAIL comment lost"; fail=1; }
grep -q 'adaptive_icon_foreground_inset: 0' "$t/pubspec.yaml" || { echo "FAIL inset"; fail=1; }
! grep -q 'old: 1' "$t/pubspec.yaml" || { echo "FAIL old block kept"; fail=1; }
printf 'name: a\ndev_dependencies:\n  x: 1\n' > "$t/pubspec.yaml"
PATH="$t/bin:$PATH" "$S" "$t" >/dev/null 2>&1; [ $? -eq 1 ] || { echo "FAIL dev dep check"; fail=1; }
rm -rf "$t"
[ $fail -eq 0 ] && echo "PASS"; exit $fail
