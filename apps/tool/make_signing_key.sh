#!/usr/bin/env bash
# Makes the key that signs both apps, once, on the owner's own computer: bash apps/tool/make_signing_key.sh
#
# The key and its password go into one folder (~/mudarris-keys) and, encrypted by GitHub, into the repository's secrets, where the
# «release» workflow uses them. Nobody else gets them. An installed app only accepts updates signed with the same key, so losing the
# folder means every teacher and parent has to delete the app and install a new one: copy it to a second place today.
# Needs `keytool` (any Java) or Docker, and the GitHub CLI signed in (`gh auth login`).
set -euo pipefail
DIR="${MUDARRIS_KEYS:-$HOME/mudarris-keys}"
KEY="$DIR/mudarris-upload.jks"
PASS_FILE="$DIR/password.txt"
REPO="${MUDARRIS_REPO:-MahmoodMakhloof/mudarris}"

# keytool, from Java or from Docker. The password travels in the environment, not in the command line, where any program could
# read it.
kt() {
  local pass; pass="$(cat "$PASS_FILE")"
  if keytool -help >/dev/null 2>&1; then
    PASS="$pass" keytool "$@" -keystore "$KEY" -storepass:env PASS
  elif docker version >/dev/null 2>&1; then
    PASS="$pass" docker run --rm -e PASS -v "$DIR:/keys" --user "$(id -u):$(id -g)" eclipse-temurin:17-jdk \
      keytool "$@" -keystore /keys/mudarris-upload.jks -storepass:env PASS
  else
    echo "Install Java (https://adoptium.net) or Docker, then run this again." >&2
    exit 1
  fi
}

if [ -f "$KEY" ]; then
  echo "The key is already there and stays as it is: $KEY"
else
  (umask 077 && mkdir -p "$DIR" && openssl rand -hex 24 >"$PASS_FILE")
  kt -genkeypair -alias mudarris -keyalg RSA -keysize 4096 -validity 10950 -storetype PKCS12 -dname "CN=Mudarris, C=EG" -keypass:env PASS
  chmod 600 "$KEY"
  echo "Made: $KEY"
fi
fingerprint="$(kt -list -v -alias mudarris | sed -n 's/^[[:space:]]*SHA256: //p' | head -1)"

if ! gh auth status >/dev/null 2>&1; then
  echo "Sign in to GitHub (gh auth login) and run this again: the key still has to reach the repository's secrets." >&2
  exit 1
fi
base64 <"$KEY" | tr -d '\n' | gh secret set ANDROID_KEYSTORE_B64 --repo "$REPO"
tr -d '\n' <"$PASS_FILE" | gh secret set ANDROID_KEYSTORE_PASSWORD --repo "$REPO"
echo
echo "Done. Now copy the whole folder $DIR to a second place (a USB stick, a password manager)."
echo "To build both apps: GitHub > Actions > release > Run workflow."
echo
echo "And before anybody installs them, Google asks who makes them (docs/RUNBOOK.md, \"Android signing\"). In Play Console register"
echo "online.mudarris.teacher and online.mudarris.family, each with this SHA-256 of the key's certificate, which is no secret:"
echo "  $fingerprint"
