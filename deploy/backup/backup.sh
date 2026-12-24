#!/usr/bin/env bash
# Nightly backup into restic, encrypted: the database (pg_dump -Fc to a validated temp file, tag pgdump), the exam photos
# when they are on this server (tag files) and deploy/.env (tag env: without its keys a restored database cannot read its
# own access codes). Then retention and a check. Reads deploy/.env (RESTIC_REPOSITORY, RESTIC_PASSWORD, AWS_* for S3).
# Run from anywhere, normally as `mudarris backup`.
set -euo pipefail
# shellcheck source=deploy/backup/restic.sh
. "$(dirname "${BASH_SOURCE[0]}")/restic.sh"

restic cat config >/dev/null 2>&1 || restic init

# Dump to a private temp file and validate it BEFORE it reaches restic, so a failed or truncated
# pg_dump can never become a snapshot (and therefore never become "latest").
WORK="$(work_folder)"
trap 'rm -rf "${HERE:?}/$(basename "${WORK:?}")"' EXIT
DUMP="$WORK/mudarris.dump"
# shellcheck disable=SC2016
(umask 077 && "${COMPOSE[@]}" exec -T -e BACKUP_DB postgres sh -c 'pg_dump -Fc -U "$POSTGRES_USER" "${BACKUP_DB:-$POSTGRES_DB}"' >"$DUMP")
[ -s "$DUMP" ] || { echo "backup aborted: pg_dump produced no output" >&2; exit 1; }
"${COMPOSE[@]}" exec -T postgres pg_restore -l <"$DUMP" >/dev/null \
  || { echo "backup aborted: dump failed pg_restore -l validation" >&2; exit 1; }

restic -v "$WORK:/dump:ro" backup --quiet --host mudarris --tag pgdump /dump/mudarris.dump
FILES="$(files_volume)"
if [ -n "$FILES" ]; then restic -v "$FILES:/files:ro" backup --quiet --host mudarris --tag files /files; fi
restic backup --quiet --host mudarris --tag env --stdin --stdin-filename /deploy.env <"$DEPLOY/.env"

# Each kind keeps its own two weeks of days and two months of weeks. The last ten stay whatever their day: without that, a
# backup made after a mistake would take the place of the good one of the same day.
restic forget --quiet --host mudarris --group-by tags --keep-last 10 --keep-daily 14 --keep-weekly 8 --prune
restic check --quiet
echo "backup done: $(date -u +%FT%TZ)"
