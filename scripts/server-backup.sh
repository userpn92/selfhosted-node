#!/usr/bin/env bash
# =============================================================================
#  server-backup.sh: backup of the server's OWN data (leg 2 of 3-2-1).
#
#  1. Consistent database dumps (postgres -> $DATA_ROOT/_dumps/)
#  2. restic backup of DATA_ROOT, without restic/ (the backups of other machines, which already
#     have their own copy on those machines) -> SERVER_RESTIC_REPOSITORY
#
#  Destination (SERVER_RESTIC_REPOSITORY in .env):
#     - external USB disk:   /mnt/usb-backup/restic
#     - off-site machine:    rest:http://user:pass@offsite:8000/server
#     - cheap cloud:         b2:bucket:/server   (+ B2_ACCOUNT_ID / B2_ACCOUNT_KEY)
#  Password: SERVER_RESTIC_PASSWORD in .env. KEEP A COPY OF IT OFF THIS MACHINE.
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
set -a
# shellcheck disable=SC1091
source "$HERE/.env"
set +a
DATA_ROOT="${DATA_ROOT:-./data}"; [[ "$DATA_ROOT" = /* ]] || DATA_ROOT="$HERE/$DATA_ROOT"

: "${SERVER_RESTIC_REPOSITORY:?Set SERVER_RESTIC_REPOSITORY in .env}"
: "${SERVER_RESTIC_PASSWORD:?Set SERVER_RESTIC_PASSWORD in .env}"
export RESTIC_REPOSITORY="$SERVER_RESTIC_REPOSITORY"
export RESTIC_PASSWORD="$SERVER_RESTIC_PASSWORD"

cd "$HERE"
DUMPS="$DATA_ROOT/_dumps"; mkdir -p "$DUMPS"

echo "==> DB dumps"
docker compose exec -T nextcloud-db pg_dump -U nextcloud -Fc nextcloud > "$DUMPS/nextcloud.pgdump"
docker compose exec -T gitea-db    pg_dump -U gitea    -Fc gitea     > "$DUMPS/gitea.pgdump"
# Vaultwarden: a consistent copy of the SQLite database. The live database (with its WAL)
# cannot be copied safely while it runs. `vaultwarden backup` writes
# data/vaultwarden/db_<date>.sqlite3, which restic then picks up. The 7 latest are kept.
# rsa_key.pem lives in the same folder and is needed with it.
docker compose exec -T vaultwarden /vaultwarden backup </dev/null
# Sorted by modification time on purpose, so ls is correct here.
# shellcheck disable=SC2012
ls -1t "$DATA_ROOT"/vaultwarden/db_*.sqlite3 2>/dev/null | tail -n +8 | xargs -r rm -f
docker compose exec -T -u www-data nextcloud php occ maintenance:mode --on >/dev/null || true

echo "==> restic backup -> $RESTIC_REPOSITORY"
restic snapshots >/dev/null 2>&1 || restic init
restic backup "$DATA_ROOT" "$HERE/.env" \
  --exclude "$DATA_ROOT/restic" \
  --exclude "$DATA_ROOT/netdata/cache" \
  --exclude "$DATA_ROOT/nextcloud/data/appdata_*/preview" \
  --tag server --host server
docker compose exec -T -u www-data nextcloud php occ maintenance:mode --off >/dev/null || true

echo "==> forget/prune"
restic forget --keep-daily 14 --keep-weekly 8 --keep-monthly 12 --prune
echo "OK $(date)"
