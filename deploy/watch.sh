#!/usr/bin/env bash
# Looks at a running system from outside: ./deploy/watch.sh <domain>. Prints one line of Arabic for each thing that is wrong and
# nothing when all is well. Used every 15 minutes by .github/workflows/watch.yml; what the server sees of itself (disk,
# backups, containers) comes from /ops/status.json, written there by `mudarris check`.
set -uo pipefail
D="${1:?usage: watch.sh <domain>}"
TRIES="${WATCH_TRIES:-3}" WAIT="${WATCH_WAIT:-20}"

# Three times, 20 seconds apart: a restart after an update is not an alarm.
up() {
  local i
  for ((i = 1; i <= TRIES; i++)); do
    curl -fsS -m 15 -o /dev/null "$1" 2>/dev/null && return 0
    if [ "$i" -lt "$TRIES" ]; then sleep "$WAIT"; fi
  done
  return 1
}
words() {
  case "$1" in
    service_down:postgres) echo 'قاعدة البيانات واقفة.' ;;
    service_down:files) echo 'مكان صور الامتحانات واقف: الصور مش هتترفع ولا هتظهر.' ;;
    service_down:*) echo "جزء من السيستم واقف: ${1#*:}." ;;
    not_answering) echo 'السيرفر شغال بس الموقع أو التطبيقات مش بيردوا.' ;;
    disk_almost_full) echo 'الهارد قرب يتملي (أكتر من 85%). وسّعه أو امسح اللي مالوش لازمة قبل ما قاعدة البيانات تقف.' ;;
    backup_failed) echo 'النسخة الاحتياطية الأخيرة فشلت.' ;;
    backup_late) echo 'مفيش نسخة احتياطية من أكتر من 30 ساعة.' ;;
    restore_test_failed) echo 'تجربة استرجاع النسخة الاحتياطية فشلت: النسخ الموجودة ممكن ما تنفعش وقت الحاجة.' ;;
    certificate_ends_soon) echo 'شهادة الأمان بتاعة الموقع قربت تنتهي وما اتجددتش.' ;;
    no_certificate) echo 'الموقع من غير شهادة أمان.' ;;
    *) echo "مشكلة على السيرفر: $1" ;;
  esac
}

site=0 api=0
up "https://$D/healthz" || { site=1; echo "الموقع https://$D مش بيرد."; }
up "https://api.$D/health" || { api=1; echo "التطبيقات مش عارفة توصل للسيرفر (https://api.$D)."; }
# With both down there is no server to ask.
[ "$site$api" = 11 ] && exit 0

status=$(curl -fsS -m 15 "https://$D/ops/status.json" 2>/dev/null) || status=
at=$(jq -r '.at // empty' <<<"$status" 2>/dev/null)
if [ -z "$at" ] || [ $(($(date +%s) - $(date -d "$at" +%s))) -gt 1200 ]; then
  echo 'السيرفر بطّل يبعت حالته، فمحدش بيراقب الهارد ولا النسخ الاحتياطية.'
  exit 0
fi
while IFS= read -r code; do
  if [ -n "$code" ]; then words "$code"; fi
done < <(jq -r '.problems[]?' <<<"$status")
