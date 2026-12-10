#!/usr/bin/env bash
# =============================================================================
#  unlock.sh: after a reboot, unlock the pool (passphrase), mount it, start docker and the services.
#  From another machine:  ssh -t server ~/homelab/scripts/unlock.sh     (or: make unlock)
#
#  docker.service does NOT start while DATA_ROOT is unmounted (drop-in from the bootstrap), so
#  nothing ever writes to an empty mountpoint on the system disk.
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
set -a
# shellcheck disable=SC1091
source "$HERE/.env"
set +a
DATA_ROOT="${DATA_ROOT:-./data}"; [[ "$DATA_ROOT" = /* ]] || DATA_ROOT="$HERE/$DATA_ROOT"
POOL="${DATA_ROOT#/}"; POOL="${POOL%%/*}"          # /tank/homelab -> tank

if ! mountpoint -q "$DATA_ROOT"; then
  if zpool list "$POOL" >/dev/null 2>&1; then
    echo "==> zfs load-key $POOL (passphrase)"
    sudo zfs load-key -r "$POOL" || true          # "already loaded" is fine
    sudo zfs mount -a
  else
    echo "!! pool $POOL does not exist: zpool import $POOL ?" ; exit 1
  fi
fi
mountpoint -q "$DATA_ROOT" || { echo "!! $DATA_ROOT is not mounted"; exit 1; }

echo "==> docker"
sudo systemctl start docker
cd "$HERE" && docker compose up -d
docker compose ps
