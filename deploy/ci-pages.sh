#!/usr/bin/env bash
# Used by .github/workflows/deploy.yml on a throwaway stack (it creates a teacher): ./deploy/ci-pages.sh <web-origin>
# Checks what only the built images can show: sign-up with the cookie, media through Caddy and S3, the public page, the
# social image (fonts and WASM inside the image), the registration form, and payments closed.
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
want "social image" "$(curl -sS -o /tmp/og.png -w '%{http_code} %{content_type}' "$W/og/mona")" "200 image/png"
want "registration form" "$(code "$W/mona/register")" 200
want "invite link" "$(curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' "$W/join?ref=T-ABC")" "307 $W/signup?ref=T-ABC"
want "admin login page" "$(code "$W/admin/login")" 200
c=$(curl -sS -w ' %{http_code}' -X POST -H "authorization: Bearer $T" -H 'content-type: application/json' -d '{"planCode":"basic","interval":"month"}' "$W/api/billing/checkout")
grep -q 'payments_closed.* 503$' <<<"$c" && echo "OK   payments are closed" || { echo "FAIL checkout: $c"; exit 1; }
want "one HSTS header" "$(curl -sSI "$W/" | grep -ci '^strict-transport-security')" 1
