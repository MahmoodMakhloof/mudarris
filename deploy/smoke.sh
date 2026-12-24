#!/usr/bin/env bash
# Smoke test: ./deploy/smoke.sh <base-url>   e.g. https://api.mudarris.localhost or https://api.mudarris.online
# With WEB_BASE set (e.g. https://mudarris.online or https://mudarris.localhost) the web routing checks run too.
# With SMOKE_EMAIL and SMOKE_PASSWORD set, the signup step is skipped and the run logs in as that pre-created
# smoke tenant's owner (recommended in production so each run does not create a tenant). See docs/RUNBOOK.md.
set -uo pipefail
BASE="${1:?usage: smoke.sh <base-url>}"
BASE="${BASE%/}"
fail=0
ok() { echo "OK   $1"; }
bad() { echo "FAIL $1 :: $2"; fail=1; }
need() { command -v "$1" >/dev/null || { echo "missing dependency: $1"; exit 2; }; }
need curl; need jq

# $1=label, $2=expected status, rest=curl args. Sets BODY.
call() {
  local label="$1" want="$2"; shift 2
  local out code
  out=$(curl -sS -m 15 -w $'\n%{http_code}' "$@") || { bad "$label" "curl failed"; BODY=""; return 1; }
  code="${out##*$'\n'}"; BODY="${out%$'\n'*}"
  if [ "$code" = "$want" ]; then ok "$label"; else bad "$label" "status $code (want $want): $BODY"; return 1; fi
}

RUN="$(date +%s)-$RANDOM"
J=(-H 'content-type: application/json')

call "health" 200 "$BASE/health" || exit 1

if [ -n "${SMOKE_EMAIL:-}" ] && [ -n "${SMOKE_PASSWORD:-}" ]; then
  EMAIL="$SMOKE_EMAIL"; PASS="$SMOKE_PASSWORD"
  echo "SKIP signup (SMOKE_EMAIL set: using the pre-created smoke tenant)"
else
  EMAIL="smoke+$RUN@example.com"
  PASS="Smoke-pass-$RUN"
  call "signup" 201 "${J[@]}" -X POST "$BASE/auth/signup" \
    -d "$(jq -nc --arg e "$EMAIL" --arg p "$PASS" '{email:$e,password:$p,displayName:"Smoke Owner",teacherName:"Smoke Teacher",acceptTerms:true}')" || exit 1
  SIGNUP_TOKEN=$(jq -r .accessToken <<<"$BODY")
  [ -n "$SIGNUP_TOKEN" ] && [ "$SIGNUP_TOKEN" != null ] || { bad "signup token" "missing accessToken"; exit 1; }
fi

call "login" 200 "${J[@]}" -X POST "$BASE/auth/login" \
  -d "$(jq -nc --arg e "$EMAIL" --arg p "$PASS" '{email:$e,password:$p,deviceName:"smoke"}')" || exit 1
TOKEN=$(jq -r .accessToken <<<"$BODY")
[ -n "$TOKEN" ] && [ "$TOKEN" != null ] || { bad "login token" "missing accessToken"; exit 1; }
AUTH=(-H "authorization: Bearer $TOKEN")

call "create student" 201 "${J[@]}" "${AUTH[@]}" -X POST "$BASE/students" -d '{"name":"Smoke Student"}' || exit 1
SID=$(jq -r .id <<<"$BODY")

call "access codes" 200 "${AUTH[@]}" "$BASE/students/$SID/access-codes" || exit 1
CODE=$(jq -r .parent <<<"$BODY")
[ -n "$CODE" ] && [ "$CODE" != null ] || { bad "access codes" "no parent code: $BODY"; exit 1; }

call "family redeem" 200 "${J[@]}" -X POST "$BASE/family/redeem" \
  -d "$(jq -nc --arg c "$CODE" '{code:$c,deviceName:"smoke-phone"}')" || exit 1
DEV=$(jq -r .deviceToken <<<"$BODY")
[ -n "$DEV" ] && [ "$DEV" != null ] || { bad "family redeem" "no deviceToken"; exit 1; }

call "family me" 200 -H "authorization: Family $DEV" "$BASE/family/me" || exit 1

# Money (Phase 2b): one payment through the sync command endpoint, then the month report.
# The smoke student has no group (unbillable month): the payment is never refused, it lands on a 0.00 invoice
# and becomes student credit.
MONTH=$(date -u +%Y-%m)
# A reused smoke tenant already has this month's money: compare against the report taken before the payment.
call "reports/money (before)" 200 "${AUTH[@]}" "$BASE/reports/money?month=$MONTH" || exit 1
CREDIT0=$(jq -r '.creditTotal' <<<"$BODY"); INV0=$(jq -r '.counts.invoices' <<<"$BODY")
CMD_ID=$(uuidgen 2>/dev/null | tr 'A-Z' 'a-z' || cat /proc/sys/kernel/random/uuid)
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
call "payment.record" 200 "${J[@]}" "${AUTH[@]}" -X POST "$BASE/sync/commands" \
  -d "$(jq -nc --arg id "$CMD_ID" --arg s "$SID" --arg m "$MONTH" --arg t "$NOW" \
        '{commands:[{commandId:$id,type:"payment.record",payload:{studentId:$s,month:$m,amount:"100.00"},clientTs:$t}]}')" || exit 1
[ "$(jq -r '.results[0].status' <<<"$BODY")" = applied ] || bad "payment.record applied" "$BODY"

call "reports/money" 200 "${AUTH[@]}" "$BASE/reports/money?month=$MONTH" || exit 1
jq -e --arg c "$CREDIT0" --arg i "$INV0" \
  '((.creditTotal | tonumber) - ($c | tonumber) - 100 | fabs) < 0.001 and .counts.invoices == (($i | tonumber) + 1)' \
  <<<"$BODY" >/dev/null || bad "reports/money values" "want creditTotal +100.00 and +1 invoice over ($CREDIT0, $INV0): $BODY"

# Exams (Phase 2c): a group and an exam through sync commands; an exam with no questions has no questions file (404),
# its results summary is empty, and the family exams list answers.
uuid() { uuidgen 2>/dev/null | tr 'A-Z' 'a-z' || cat /proc/sys/kernel/random/uuid; }
GID=$(uuid); EXAM=$(uuid); TODAY=$(date -u +%Y-%m-%d)
call "group.create + exam.create" 200 "${J[@]}" "${AUTH[@]}" -X POST "$BASE/sync/commands" \
  -d "$(jq -nc --arg c1 "$(uuid)" --arg c2 "$(uuid)" --arg g "$GID" --arg e "$EXAM" --arg d "$TODAY" --arg t "$NOW" \
        '{commands:[
          {commandId:$c1,type:"group.create",payload:{id:$g,name:"Smoke group",subject:"Math",stage:"secondary",gradeYear:"1st_secondary"},clientTs:$t},
          {commandId:$c2,type:"exam.create",payload:{id:$e,kind:"online",groupId:$g,title:"Smoke exam",subject:"Math",examDate:$d,durationMinutes:30},clientTs:$t}]}')" || exit 1
[ "$(jq -r '[.results[].status] | join(",")' <<<"$BODY")" = "applied,applied" ] || bad "exam.create applied" "$BODY"

call "questions-url of an exam with no questions" 404 "${AUTH[@]}" "$BASE/exams/$EXAM/questions-url" || true
[ "$(jq -r '.error.code' <<<"$BODY")" = not_found ] || bad "questions-url code" "$BODY"

call "results summary" 200 "${AUTH[@]}" "$BASE/exams/$EXAM/results/summary" || true
[ "$(jq -r '.examId' <<<"$BODY")" = "$EXAM" ] && [ "$(jq -r '.ranking | length' <<<"$BODY")" = 0 ] \
  || bad "results summary values" "$BODY"

call "family exams" 200 -H "authorization: Family $DEV" "$BASE/family/exams" || true

# Password reset (Phase 2d): the request always answers 202, whatever the email (no enumeration). `email_off`: this server sends
# no mail yet (EMAIL_PROVIDER=log), and says so to whoever waits for a link.
RESET_EMAIL="smoke-reset-$(uuid)@example.invalid"
call "password reset request" 202 "${J[@]}" -X POST "$BASE/auth/password-reset/request" \
  -d "$(jq -nc --arg e "$RESET_EMAIL" '{email:$e}')" || true
jq -e '.status == "sent" or .status == "email_off"' <<<"$BODY" >/dev/null || bad "password reset request body" "$BODY"

call "unauthenticated students rejected" 401 "$BASE/students" || true

# Web (Phase 5): only when WEB_BASE is set. Checks the Caddy routing: web app, /api prefix strip, downloads, www redirect.
if [ -n "${WEB_BASE:-}" ]; then
  WB="${WEB_BASE%/}"
  call "web healthz" 200 "$WB/healthz" || true
  hdrs=$(curl -sS -m 15 -D - -o /dev/null "$WB/" | tr -d '\r'); wcode=$(head -n1 <<<"$hdrs" | awk '{print $2}')
  if [ "$wcode" = 200 ] && grep -qi '^content-security-policy:' <<<"$hdrs"; then ok "web home (200, CSP present)"
  else bad "web home" "status $wcode or no content-security-policy header"; fi
  call "web /api prefix strip (/api/health)" 200 "$WB/api/health" || true
  rp=$(curl -sS -m 15 -D - -o /dev/null "$WB/reset-password" | tr -d '\r' | grep -i '^referrer-policy:' | awk '{print tolower($2)}')
  if [ "$rp" = no-referrer ]; then ok "reset-password referrer-policy"; else bad "reset-password referrer-policy" "got '$rp'"; fi
  dcode=$(curl -sS -m 15 -o /dev/null -w '%{http_code}' "$WB/downloads/manifest.json")
  case "$dcode" in
    200) ok "downloads manifest" ;;
    404) echo "WARN downloads/manifest.json not published yet (404)" ;;
    *) bad "downloads manifest" "status $dcode" ;;
  esac
  case "$WB" in
    http://localhost*|http://127.0.0.1*) echo "SKIP www redirect (local http)" ;;
    *)
      host="${WB#*://}"
      wc=$(curl -sS -m 15 -o /dev/null -w '%{http_code}' "https://www.$host/")
      if [ "$wc" = 301 ]; then ok "www redirect"; else bad "www redirect" "status $wc (want 301)"; fi ;;
  esac
fi

if [ "$fail" = 0 ]; then echo "SMOKE PASSED ($BASE)"; else echo "SMOKE FAILED ($BASE)"; exit 1; fi
