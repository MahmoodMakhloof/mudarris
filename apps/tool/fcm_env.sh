#!/usr/bin/env bash
# The notification settings of one app, out of the file Firebase gives for both: fcm_env.sh <teacher|family> < google-services.json
# Prints the four lines that build_release.sh reads from the environment. No secrets: every installed app carries these values.
set -euo pipefail
APP="${1:?usage: fcm_env.sh <teacher|family> < google-services.json}"
jq -er --arg p "online.mudarris.$APP" '
  .project_info as $of
  | first(.client[] | select(.client_info.android_client_info.package_name == $p))
  | [$of.project_id, $of.project_number, .api_key[0].current_key, .client_info.mobilesdk_app_id]
  | if all(type == "string" and test("^[A-Za-z0-9:_.-]+$")) then . else error("odd") end
  | "FCM_PROJECT_ID=\(.[0])\nFCM_SENDER_ID=\(.[1])\nFCM_API_KEY=\(.[2])\nFCM_APP_ID=\(.[3])"' 2>/dev/null || {
  echo "online.mudarris.$APP is not in that file: add both apps in Firebase, then download google-services.json again" >&2
  exit 1
}
