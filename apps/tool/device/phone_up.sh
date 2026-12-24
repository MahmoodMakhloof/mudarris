#!/usr/bin/env bash
# Turns on a virtual phone, small and cheap like the ones the apps have to run on: phone_up.sh <Android's API level> [language]
#
#   phone_up.sh 24            Android 7, the oldest the apps take, in English
#   phone_up.sh 35 ar-EG      Android 15, in Arabic
#
# Needs $ANDROID_HOME with cmdline-tools, and a processor that runs it at full speed (/dev/kvm). EMULATOR_FLAGS adds to the
# emulator's own options. It stays on after this ends; `adb emu kill` turns it off.
set -euo pipefail
API="${1:?which Android: an API level, like 24}" LANGUAGE="${2:-}"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
# Said out loud: where XDG_CONFIG_HOME is set, avdmanager writes to one place and the emulator reads another.
export ANDROID_AVD_HOME="${ANDROID_AVD_HOME:-$HOME/.android/avd}"
mkdir -p "$ANDROID_AVD_HOME"
TOOLS=$(dirname "$(ls "$ANDROID_HOME"/cmdline-tools/*/bin/sdkmanager | head -1)")
IMAGE="system-images;android-$API;default;x86_64"
AVD="mudarris-$API"
LOG="${TMPDIR:-/tmp}/$AVD.log"

[ -d "$ANDROID_HOME/${IMAGE//;//}" ] && [ -d "$ANDROID_HOME/emulator" ] ||
  { yes 2>/dev/null || true; } | "$TOOLS/sdkmanager" --install emulator platform-tools "$IMAGE" >/dev/null
echo no | "$TOOLS/avdmanager" --silent create avd --force --name "$AVD" --package "$IMAGE" --device pixel >/dev/null
cat >>"$ANDROID_AVD_HOME/$AVD.avd/config.ini" <<'CONF'
hw.lcd.width=540
hw.lcd.height=1080
hw.lcd.density=240
hw.ramSize=2048
hw.keyboard=yes
CONF
# shellcheck disable=SC2086
nohup emulator -avd "$AVD" -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -cores 2 -memory 2048 \
  -timezone Africa/Cairo ${EMULATOR_FLAGS:-} >"$LOG" 2>&1 &
emulator=$!

ready() { [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; }
wait_for() {
  for _ in $(seq 1 180); do
    ready && return 0
    kill -0 "$emulator" 2>/dev/null || break
    sleep 5
  done
  echo "the phone did not start:" >&2
  tail -30 "$LOG" >&2
  exit 1
}
wait_for
if [ -n "$LANGUAGE" ]; then
  # adb starts again as root, and for a moment there is no phone.
  for _ in $(seq 1 30); do
    [ "$(adb shell id -u 2>/dev/null | tr -d '\r')" = 0 ] && break
    adb root >/dev/null 2>&1 || true
    sleep 2
  done
  adb shell "setprop persist.sys.locale $LANGUAGE; setprop sys.boot_completed 0; setprop ctl.restart zygote"
  wait_for
fi
# What moves on its own only makes the screens harder to read.
for s in window_animation_scale transition_animation_scale; do adb shell settings put global $s 0; done
adb shell settings put secure immersive_mode_confirmations confirmed
adb shell svc power stayon true
adb shell input keyevent KEYCODE_WAKEUP
echo "Android $(adb shell getprop ro.build.version.release | tr -d '\r'), $(adb shell getprop persist.sys.locale | tr -d '\r')"
