#!/usr/bin/env bash
# Used by .github/workflows/deploy.yml on a throwaway server that `mudarris setup` just made (as root). What nobody wants to
# try for the first time on the real one: losing data and getting it back, erasing a teacher for good, an update, and an
# update that does not run.
set -euo pipefail
R=/srv/mudarris
export MUDARRIS_YES=1
pg() { docker compose -f $R/deploy/docker-compose.yml exec -T postgres psql -U postgres -d mudarris -Atc "$1"; }
photos() { docker compose -f $R/deploy/docker-compose.yml exec -T files sh -c 'find /data/*/t -type f 2>/dev/null | wc -l' | tr -d '\r'; }
want() { if [ "$2" = "$3" ]; then echo "OK   $1"; else echo "FAIL $1: got $2, want $3"; exit 1; fi; }
ops() { jq -r "$1" $R/deploy/ops/status.json; }

mudarris backup | tail -1
mudarris restore-test
names=$(pg "select string_agg(name, ',' order by id) from students") had=$(photos)
[ "$had" -gt 0 ] || { echo "FAIL there is no photo to lose"; exit 1; }
pg "update students set name = 'LOST'" >/dev/null
docker compose -f $R/deploy/docker-compose.yml exec -T files sh -c 'rm -r /data/*/t'
mudarris restore
want "the students are back" "$(pg "select string_agg(name, ',' order by id) from students")" "$names"
want "the photos are back" "$(photos)" "$had"
want "no copy of the database is left lying about" "$(find $R/deploy/backup -name '.tmp.*' | wc -l)" 0

pg "with t as (insert into tenants (id, display_name) values (gen_random_uuid(), 'Gone') returning id),
  u as (insert into staff_users (id, email, password_hash, display_name) values (gen_random_uuid(), 'gone@example.com', 'x', 'Gone') returning id),
  m as (insert into memberships (id, tenant_id, user_id, role) select gen_random_uuid(), t.id, u.id, 'owner' from t, u)
  insert into students (id, tenant_id, name, card_code) select gen_random_uuid(), t.id, 'Gone Student', 'GGGG2222' from t" >/dev/null
gone() { pg "select (select count(*) from students where name = 'Gone Student') + (select count(*) from staff_users where email = 'gone@example.com')"; }
mudarris backup | tail -1
want "the teacher to erase is there" "$(gone)" 2
mudarris erase-teacher gone@example.com
want "he is erased" "$(gone)" 0
mudarris restore
want "the backup that had him does not bring him back" "$(gone)" 0
want "and everybody else is there" "$(pg "select string_agg(name, ',' order by id) from students where name <> 'طالب اتمسحت بياناته'")" "$names"

# The two accounts that come later: a key that is none changes nothing, a good one is in use, and it can be taken back.
now() { sed -n "s/^$1=//p" $R/deploy/.env; }
web() { curl -fsS --cacert /var/lib/mudarris/local-ca.crt "$@"; }
# Once only: five of these in a quarter of an hour are too many from one address.
want "no mail yet, and it says so" "$(web -H 'Content-Type: application/json' -d '{"email":"nobody@example.com"}' \
  "$(now WEB_ORIGIN)/api/auth/password-reset/request" | jq -r .status)" email_off
MUDARRIS_RESEND_KEY=re_throwaway mudarris mail
want "mails are on" "$(now EMAIL_PROVIDER)" resend
mudarris mail off
want "and off again" "$(now EMAIL_PROVIDER)" log
echo '{"project_info":{}}' >/tmp/phone.json
if mudarris push /tmp/phone.json 2>/dev/null; then echo "FAIL the apps' file passed for the server's"; exit 1; fi
jq -n --arg k "$(openssl genrsa 2048 2>/dev/null)" '{type: "service_account", project_id: "ci", client_email: "ci@example.com", private_key: $k}' >/tmp/key.json
mudarris push /tmp/key.json
want "notifications are on" "$(now PUSH_PROVIDER)" fcm
jq '.private_key = "none"' /tmp/key.json >/tmp/bad.json
if mudarris push /tmp/bad.json >/dev/null 2>&1; then echo "FAIL a broken key was accepted"; exit 1; fi
mudarris push off
want "and off again" "$(now PUSH_PROVIDER)" log
# A setting that the API does not start with.
cp $R/deploy/.env /tmp/before
sed '/^case "\${1:-help}" in/,$d' $R/deploy/mudarris >$R/deploy/lib.tmp
if (. $R/deploy/lib.tmp && with_settings PUSH_PROVIDER=nonsense) >/dev/null 2>&1; then echo "FAIL the API runs with nonsense"; exit 1; fi
rm $R/deploy/lib.tmp
want "the settings from before are back" "$(cmp $R/deploy/.env /tmp/before && echo same)" same
want "and the API runs with them" "$(web "$(now WEB_ORIGIN)/api/public/contact" | jq -r .email)" hello@mudarris.online

git clone -q --bare $R /tmp/origin.git
git -C $R remote set-url origin /tmp/origin.git
git clone -q /tmp/origin.git /tmp/next
cd /tmp/next
git config user.email ci@example.com && git config user.name ci
git commit -q --allow-empty -m "a new version" && git push -q origin HEAD:main
mudarris update
want "the new version runs" "$(git -C $R rev-parse HEAD)" "$(git rev-parse HEAD)"
good=$(git rev-parse HEAD)
sed -i '1i throw new Error("broken on purpose");' apps/api/src/main.ts
git commit -qam "a version that does not start" && git push -q origin HEAD:main
if mudarris update >/tmp/update.log 2>&1; then echo "FAIL a broken version was accepted"; exit 1; fi
tail -3 /tmp/update.log
want "back to the version that runs" "$(git -C $R rev-parse HEAD)" "$good"
mudarris check --write
want "the status page says so" "$(ops .ok)" true
want "and how old it is" "$(($(date +%s) - $(date -d "$(ops .at)" +%s) < 60))" 1

docker compose -f $R/deploy/docker-compose.yml stop web >/dev/null 2>&1
if mudarris check --write; then echo "FAIL a stopped website went unseen"; exit 1; fi
want "the status page names what is down" "$(ops '.problems | index("service_down:web") != null')" true
docker compose -f $R/deploy/docker-compose.yml start web >/dev/null 2>&1
