#!/usr/bin/env bash
# Used by .github/workflows/deploy.yml on a throwaway stack (it creates a teacher): ./deploy/ci-pages.sh <web-origin>
# Checks what only the built images can show: sign-up with the cookie, media through Caddy and S3, the public page, exam photos
# through signed links, the social image (fonts and WASM inside the image), the registration form, and payments closed.
set -euo pipefail
W="${1:?usage: ci-pages.sh <web-origin>}"
cd "$(dirname "$0")/.."
H=(-H "origin: $W" -H 'x-mudarris-csrf: 1' -H 'content-type: application/json')
code() { curl -sS -o /dev/null -w '%{http_code}' "$@"; }
want() { [ "$2" = "$3" ] && echo "OK   $1" || { echo "FAIL $1: got $2, want $3"; exit 1; }; }

r=$(curl -fsS -D /tmp/h "${H[@]}" "$W/api/auth/web/signup" \
  -d '{"email":"pages@example.com","password":"password-12345","displayName":"منى","teacherName":"منى عادل","honorific":"ustaza","slug":"mona","acceptTerms":true}')
T=$(jq -r .accessToken <<<"$r")
grep -qi '^set-cookie: mdr_rt=.*path=/api/auth/web' /tmp/h && echo "OK   sign-up and session cookie" || { echo "FAIL cookie"; cat /tmp/h; exit 1; }
want "logo upload" "$(code -X POST -H "authorization: Bearer $T" -H 'content-type: image/png' --data-binary @packages/brand/assets/png/icon-192.png "$W/api/profile/media/logo")" 200
page=$(curl -fsS "$W/mona")
grep -q 'أستاذة منى عادل' <<<"$page" && echo "OK   public page" || { echo "FAIL public page"; exit 1; }
logo=$(curl -fsS "$W/api/public/t/mona" | jq -r .logoUrl)
want "logo served from S3" "$(code "$W$logo")" 200

# A photo of an exam question, on this server's own disk: a signed link and nothing else opens the door.
F=packages/brand/assets/png/icon-192.png N=$(stat -c %s packages/brand/assets/png/icon-192.png) IMG=$(cat /proc/sys/kernel/random/uuid)
J=(-H "authorization: Bearer $T" -H 'content-type: application/json')
put=$(curl -fsS "${J[@]}" "$W/api/question-bank/image-upload-urls" -d "{\"items\":[{\"imageId\":\"$IMG\",\"contentType\":\"image/png\",\"bytes\":$N}]}" | jq -r '.items[0].url')
want "photo with another size than the one signed" "$(code -X PUT -H 'content-type: image/png' --data-binary short "$put")" 403
want "photo upload" "$(code -X PUT -H 'content-type: image/png' --data-binary "@$F" "$put")" 200
want "photo without a signature" "$(code "${put%%\?*}")" 403
want "photo overwritten without a signature" "$(code -X PUT --data-binary "@$F" "${put%%\?*}")" 403
get=$(curl -fsS "${J[@]}" "$W/api/question-bank/image-read-urls" -d "{\"imageIds\":[\"$IMG\"]}" | jq -r '.items[0].url')
curl -fsS "$get" | cmp - "$F" && echo "OK   photo download" || { echo "FAIL photo download"; exit 1; }
want "a download link does not upload" "$(code -X PUT --data-binary "@$F" "$get")" 403
host=$(cut -d/ -f1-3 <<<"$put") bucket=$(cut -d/ -f4 <<<"$put")
want "nobody lists the photos" "$(code "$host/$bucket?list-type=2")" 404
want "nothing else answers there" "$(code "$host/")" 404
head -c 6000000 /dev/zero >/tmp/big
want "more than 5 MB" "$(code -X PUT -H 'content-type: image/png' --data-binary @/tmp/big "$put")" 413

want "social image" "$(curl -sS -o /tmp/og.png -w '%{http_code} %{content_type}' "$W/og/mona")" "200 image/png"
want "registration form" "$(code "$W/mona/register")" 200
want "invite link" "$(curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' "$W/join?ref=T-ABC")" "307 $W/signup?ref=T-ABC"
want "admin login page" "$(code "$W/admin/login")" 200
c=$(curl -sS -w ' %{http_code}' -X POST -H "authorization: Bearer $T" -H 'content-type: application/json' -d '{"planCode":"basic","interval":"month"}' "$W/api/billing/checkout")
grep -q 'payments_closed.* 503$' <<<"$c" && echo "OK   payments are closed" || { echo "FAIL checkout: $c"; exit 1; }
want "one HSTS header" "$(curl -sSI "$W/" | grep -ci '^strict-transport-security')" 1
