#!/usr/bin/env bash
# A backup that was never restored is a hope. Puts the newest one in a spare database beside the live one, counts, reads a
# part of the stored data back, and removes the spare. The live database is only counted. Normally `mudarris restore-test`.
set -euo pipefail
# shellcheck source=deploy/backup/restic.sh
. "$(dirname "${BASH_SOURCE[0]}")/restic.sh"
SPARE=mudarris_restore_test
OWNER="${POSTGRES_USER:-postgres}"
pg() { "${COMPOSE[@]}" exec -T postgres "$@"; }
count() { pg psql -U "$OWNER" -d "$1" -Atc "select count(*) from $2"; }

WORK="$(work_folder)"
clean() {
  rm -rf "${HERE:?}/$(basename "${WORK:?}")"
  pg dropdb -U "$OWNER" --if-exists "$SPARE" >/dev/null 2>&1 || true
}
trap clean EXIT
(umask 077 && restic dump --tag pgdump latest /dump/mudarris.dump >"$WORK/mudarris.dump")
pg dropdb -U "$OWNER" --if-exists "$SPARE" >/dev/null 2>&1
pg createdb -U "$OWNER" "$SPARE"
pg pg_restore -U "$OWNER" -d "$SPARE" --no-owner --exit-on-error <"$WORK/mudarris.dump"

bad=0
for t in tenants staff_users students payment_events; do
  live=$(count "${POSTGRES_DB:-mudarris}" "$t")
  back=$(count "$SPARE" "$t")
  echo "$t: live $live, restored $back"
  # The live database moved on since the backup, so the two may differ a little; a table that came back empty may not.
  if [ "$live" -gt 0 ] && [ "$back" = 0 ]; then bad=1; fi
done
if [ "$(restic dump --tag env latest /deploy.env | grep -c '^CODE_ENC_KEY=.')" != 1 ]; then
  echo "deploy/.env did not come back" >&2
  bad=1
fi
FILES="$(files_volume)"
if [ -n "$FILES" ]; then
  echo "photos in the backup: $(restic ls --quiet --tag files latest | grep -c '/t/' || true) files and folders"
fi
restic check --quiet --read-data-subset=10%
if [ "$bad" != 0 ]; then
  echo "restore test FAILED" >&2
  exit 1
fi
echo "restore test passed: $(date -u +%FT%TZ)"
