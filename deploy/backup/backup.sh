#!/usr/bin/env bash
# Nightly Postgres backup: pg_dump -Fc to a validated temp file, backed up to restic (tag pgdump), then retention + prune.
# Reads deploy/.env (RESTIC_REPOSITORY, RESTIC_PASSWORD, AWS_* for S3). Run from anywhere.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPLOY="$(dirname "$HERE")"
COMPOSE=(docker compose -f "$DEPLOY/docker-compose.yml")
# Only the lines this script needs: the file is written for docker compose, and a value such as
# EMAIL_FROM=Name <address> is a shell syntax error.
set -a; . <(grep -E '^(RESTIC|AWS|POSTGRES)_[A-Z_]+=' "$DEPLOY/.env"); set +a
: "${RESTIC_REPOSITORY:?}" "${RESTIC_PASSWORD:?}"

MOUNT=()
case "$RESTIC_REPOSITORY" in /*) MOUNT=(-v "$RESTIC_REPOSITORY:$RESTIC_REPOSITORY");; esac
restic() {
  docker run --rm -i "${MOUNT[@]}" \
    -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY \
    restic/restic "$@"
}

restic cat config >/dev/null 2>&1 || restic init

# Dump to a private temp file and validate it BEFORE it reaches restic, so a failed or truncated
# pg_dump can never become a snapshot (and therefore never become "latest").
umask 077
WORK="$(mktemp -d "$HERE/.tmp.XXXXXX")"   # inside the repo tree so Docker VM file sharing can mount it
trap 'rm -rf "$WORK"' EXIT
DUMP="$WORK/mudarris.dump"
"${COMPOSE[@]}" exec -T -e BACKUP_DB postgres sh -c 'pg_dump -Fc -U "$POSTGRES_USER" "${BACKUP_DB:-$POSTGRES_DB}"' >"$DUMP"
[ -s "$DUMP" ] || { echo "backup aborted: pg_dump produced no output" >&2; exit 1; }
"${COMPOSE[@]}" exec -T postgres pg_restore -l <"$DUMP" >/dev/null \
  || { echo "backup aborted: dump failed pg_restore -l validation" >&2; exit 1; }

DOCKER_MOUNT=(-v "$WORK:/dump:ro")
docker run --rm "${MOUNT[@]}" "${DOCKER_MOUNT[@]}" \
  -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY \
  restic/restic backup --host mudarris --tag pgdump /dump/mudarris.dump
restic forget --tag pgdump --keep-daily 14 --keep-weekly 8 --prune
restic check
echo "backup done: $(date -u +%FT%TZ)"
