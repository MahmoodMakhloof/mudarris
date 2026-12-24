# Sourced by backup.sh and restore-test.sh: where the backups are, and restic itself (in its container).
# shellcheck shell=bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY="$(dirname "$HERE")"
COMPOSE=(docker compose -f "$DEPLOY/docker-compose.yml")
# Only the lines this needs: the file is written for docker compose, and a value such as EMAIL_FROM=Name <address> is a
# shell syntax error.
set -a
# shellcheck disable=SC1090
. <(grep -E '^(RESTIC|AWS|POSTGRES)_[A-Z_]+=' "$DEPLOY/.env")
set +a
: "${RESTIC_REPOSITORY:?}" "${RESTIC_PASSWORD:?}"

MOUNT=()
case "$RESTIC_REPOSITORY" in /*) mkdir -p "$RESTIC_REPOSITORY"; MOUNT=(-v "$RESTIC_REPOSITORY:$RESTIC_REPOSITORY");; esac

# restic [-v host:container] <restic arguments>
restic() {
  local extra=()
  if [ "$1" = -v ]; then extra=(-v "$2"); shift 2; fi
  docker run --rm -i "${MOUNT[@]}" "${extra[@]}" \
    -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY \
    restic/restic "$@"
}

# The volume of the exam photos kept on this server (the `files` service); empty when they are in a bucket elsewhere.
files_volume() {
  grep -qE '^COMPOSE_PROFILES=(.*,)?files(,.*)?$' "$DEPLOY/.env" || return 0
  docker volume ls -q --filter label=com.docker.compose.volume=filesdata \
    --filter "label=com.docker.compose.project=$("${COMPOSE[@]}" config --format json | jq -r .name)"
}

# A private folder inside the repo tree, so that Docker VM file sharing can mount it too.
work_folder() { (umask 077 && mktemp -d "$HERE/.tmp.XXXXXX"); }
