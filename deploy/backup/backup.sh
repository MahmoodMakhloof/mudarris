#!/usr/bin/env bash
# Nightly Postgres backup: pg_dump -Fc streamed into a restic repository, then retention + prune.
# Reads deploy/.env (RESTIC_REPOSITORY, RESTIC_PASSWORD, AWS_* for S3). Run from anywhere.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEPLOY="$(dirname "$HERE")"
COMPOSE=(docker compose -f "$DEPLOY/docker-compose.yml")
set -a; . "$DEPLOY/.env"; set +a
: "${RESTIC_REPOSITORY:?}" "${RESTIC_PASSWORD:?}"

MOUNT=()
case "$RESTIC_REPOSITORY" in /*) MOUNT=(-v "$RESTIC_REPOSITORY:$RESTIC_REPOSITORY");; esac
restic() {
  docker run --rm -i "${MOUNT[@]}" \
    -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY \
    restic/restic "$@"
}

restic cat config >/dev/null 2>&1 || restic init
"${COMPOSE[@]}" exec -T postgres sh -c 'pg_dump -Fc -U "$POSTGRES_USER" "$POSTGRES_DB"' \
  | restic backup --host mudarris --stdin --stdin-filename mudarris.dump --tag postgres
restic forget --tag postgres --keep-daily 14 --keep-weekly 8 --prune
restic check
echo "backup done: $(date -u +%FT%TZ)"
