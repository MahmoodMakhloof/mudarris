#!/usr/bin/env bash
# The list of the newest apps that the download page and the apps themselves read:
#   apps/tool/make_manifest.sh <folder with both apks> <version> <build number>   (prints JSON)
# `minBuild` comes from apps/min-build.json: an app older than that asks its user to update before going on. Raise it only for a
# version that must not be used any more, to the build number of the version that replaces it.
set -euo pipefail
DIR="${1:?folder}" VERSION="${2:?version}" BUILD="${3:?build number}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
one() {
  local f="$DIR/mudarris-$1-$VERSION.apk"
  [ -s "$f" ] || { echo "missing: $f" >&2; return 1; }
  jq -n --arg file "$(basename "$f")" --arg v "$VERSION" --argjson b "$BUILD" --arg sha "$(sha256sum "$f" | cut -d' ' -f1)" \
    --argjson bytes "$(wc -c <"$f")" --argjson min "$(jq ".$1" "$HERE/../min-build.json")" --arg at "$(date -u +%FT%TZ)" \
    '{version: $v, build: $b, minBuild: $min, file: $file, sha256: $sha, bytes: $bytes, updatedAt: $at}'
}
teacher="$(one teacher)"
family="$(one family)"
jq -n --argjson t "$teacher" --argjson f "$family" 'if $t.minBuild > $t.build or $f.minBuild > $f.build
  then error("min-build.json asks for a build newer than this one") else {teacher: $t, family: $f} end'
