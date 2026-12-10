#!/usr/bin/env bash
# =============================================================================
#  restic-maintenance.sh [check|prune]: maintenance of the rest-server repositories.
#  The rest-server is append-only, so clients CANNOT forget or prune. That happens only here,
#  locally on the disk, with the repository password.
#
#  Passwords per repository: ${DATA_ROOT}/restic/<user>.password  (chmod 600)
#  Timer: systemd/homelab-restic-maint.timer (Sunday 04:00: prune, then check a data subset)
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
set -a
# shellcheck disable=SC1091
source "$HERE/.env"
set +a
DATA_ROOT="${DATA_ROOT:-./data}"; [[ "$DATA_ROOT" = /* ]] || DATA_ROOT="$HERE/$DATA_ROOT"
MODE="${1:-check}"

for pw in "$DATA_ROOT"/restic/*.password; do
  [[ -f "$pw" ]] || { echo "No *.password files in $DATA_ROOT/restic, skipping"; exit 0; }
  user="$(basename "$pw" .password)"
  repo="$DATA_ROOT/restic/$user"
  [[ -d "$repo" ]] || continue
  export RESTIC_REPOSITORY="$repo" RESTIC_PASSWORD_FILE="$pw"
  echo "==> [$user] $MODE"
  case "$MODE" in
    check) restic check --read-data-subset=10% ;;
    prune) restic forget --keep-daily 14 --keep-weekly 8 --keep-monthly 12 --prune ;;
    *) echo "usage: $0 check|prune"; exit 1 ;;
  esac
done
