#!/usr/bin/env bash
# =============================================================================
#  zfs-snapshot.sh [label]: snapshot of the dataset that holds DATA_ROOT, with retention
#  (keeps 24 hourly / 14 daily / 8 weekly / 6 monthly / 10 manual / 5 pre-update).
#  If DATA_ROOT is not on ZFS it exits quietly (exit 0).
#
#  Timer:    systemd/homelab-snapshot.timer (every hour, label=auto)
#  Rollback: zfs list -t snapshot tank/homelab && sudo zfs rollback tank/homelab@<name>
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
[[ -f "$HERE/.env" ]] && { set -a; source "$HERE/.env"; set +a; }
DATA_ROOT="${DATA_ROOT:-./data}"; [[ "$DATA_ROOT" = /* ]] || DATA_ROOT="$HERE/$DATA_ROOT"

LABEL="${1:-manual}"
command -v zfs >/dev/null || exit 0
DS="$(df --output=source "$DATA_ROOT" 2>/dev/null | tail -1)"
zfs list -H -o name "$DS" >/dev/null 2>&1 || { echo "DATA_ROOT is not on ZFS ($DS), skipping"; exit 0; }

# Time label: "auto" picks hourly, daily, weekly or monthly from the clock, otherwise what you pass
if [[ "$LABEL" == "auto" ]]; then
  H=$(date +%H); D=$(date +%d); W=$(date +%u)
  LABEL=hourly
  [[ "$H" == "00" ]] && LABEL=daily
  [[ "$H" == "00" && "$W" == "7" ]] && LABEL=weekly
  [[ "$H" == "00" && "$D" == "01" ]] && LABEL=monthly
fi
NAME="${DS}@${LABEL}-$(date +%Y%m%d-%H%M)"
sudo zfs snapshot "$NAME" && echo "snapshot: $NAME"

declare -A KEEP=([hourly]=24 [daily]=14 [weekly]=8 [monthly]=6 [manual]=10 [pre-update]=5)
n="${KEEP[$LABEL]:-10}"
zfs list -H -t snapshot -o name -s creation "$DS" | grep "@${LABEL}-" | head -n -"$n" | while read -r s; do
  sudo zfs destroy "$s" && echo "destroyed: $s"
done
