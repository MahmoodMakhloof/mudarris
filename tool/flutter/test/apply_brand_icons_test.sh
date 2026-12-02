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
[ $fail -eq 0 ] && echo "PASS"; exit $fail
