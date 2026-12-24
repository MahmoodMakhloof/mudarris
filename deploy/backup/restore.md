# Restoring a Mudarris backup

`mudarris restore` does section 3 with the checks in the right order, and `mudarris restore-test` does section 2. This is the same by
hand, for the day the command itself is the problem.

Backups are `pg_dump -Fc` streams stored in a restic repository (`deploy/backup/backup.sh`).
All commands run from the repo root on the server. `deploy/.env` supplies `RESTIC_REPOSITORY`,
`RESTIC_PASSWORD` and (for S3) `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`.

```bash
set -a; . <(grep -E '^(RESTIC|AWS|POSTGRES)_[A-Z_]+=' deploy/.env); set +a
COMPOSE="docker compose -f deploy/docker-compose.yml"
# A local-directory repository (path starting with /) must be mounted into the restic container.
MOUNT=""
case "$RESTIC_REPOSITORY" in /*) MOUNT="-v $RESTIC_REPOSITORY:$RESTIC_REPOSITORY";; esac
restic() { docker run --rm -i $MOUNT -e RESTIC_REPOSITORY -e RESTIC_PASSWORD -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY restic/restic "$@"; }
```

## 1. List snapshots

```bash
restic snapshots --tag pgdump
```

## 2. Restore into a scratch database (drill / inspection; production untouched)

```bash
restic dump --tag pgdump latest /dump/mudarris.dump > /tmp/mudarris.dump   # or a snapshot id instead of "latest"
$COMPOSE exec -T postgres sh -c 'createdb -U "$POSTGRES_USER" mudarris_restore'
$COMPOSE exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d mudarris_restore --no-owner --exit-on-error' < /tmp/mudarris.dump
# compare counts
for t in tenants staff_users students; do
  for d in "$POSTGRES_DB" mudarris_restore; do
    printf '%s %s: ' "$d" "$t"
    $COMPOSE exec -T postgres sh -c "psql -U \"\$POSTGRES_USER\" -d $d -Atc 'select count(*) from $t'"
  done
done
$COMPOSE exec -T postgres sh -c 'dropdb -U "$POSTGRES_USER" mudarris_restore'
```

Delete `/tmp/mudarris.dump` afterwards. The superuser bypasses row-level security, so counts are cross-tenant.

## 3. Disaster recovery: replace the production database

1. Stop writers: `$COMPOSE stop api caddy`.
2. Make sure the cluster has the roles. On a fresh server run `$COMPOSE up -d postgres redis` then
   `$COMPOSE run --rm migrate` (creates `mudarris_app` and the empty schema).
3. Restore over it:
   ```bash
   restic dump --tag pgdump latest /dump/mudarris.dump \
     | $COMPOSE exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner --exit-on-error'
   ```
4. Re-run `$COMPOSE run --rm migrate` (applies migrations newer than the dump; re-sets the `mudarris_app` password).
5. `$COMPOSE up -d` and run `deploy/smoke.sh https://api.mudarris.online`.

Data newer than the last nightly dump is lost (RPO about 24h). WAL archiving is a later hardening step.
