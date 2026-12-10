#!/usr/bin/env bash
# =============================================================================
#  CPU temperature guard for an old PC.
#
#  Default: NOTIFY ONLY (journal + ntfy), at most one message per 30 minutes.
#  An earlier "kill the heaviest process" version killed containerd/dockerd on every
#  `docker pull` (unpacking layers = 100% CPU, above 85 C). The CPU throttles itself and shuts
#  down at the critical limit, so killing does not protect the hardware, it only breaks
#  services. The real fix is a cleaned heatsink and fresh thermal paste.
#
#  TEMP_GUARD_KILL=1 in .env: SIGTERM to the heaviest process, but only after 3 consecutive
#  hot minutes and only if it is NOT protected (docker, databases, ssh, tailscale, zfs ...).
#  Killing needs root: remove User= from systemd/homelab-tempguard.service.
#
#  Timer: homelab-tempguard.timer (every minute). History: journalctl -t homelab-tempguard
# =============================================================================
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
[[ -f "$HERE/.env" ]] && { set -a; source "$HERE/.env"; set +a; }
TEMP_THRESHOLD="${TEMP_THRESHOLD:-85}"
KILL="${TEMP_GUARD_KILL:-0}"
STATE="/var/tmp/homelab-tempguard-$(id -un)"; mkdir -p "$STATE"

# ONLY the first temperature of each line: the lines also carry "high = +83C, crit = +99C"
MAX_TEMP=$(sensors 2>/dev/null | awk '/^(Core|Package id|Tctl|Tdie)/ { for (i=2;i<=NF;i++) if ($i ~ /^\+[0-9.]+°C$/) { gsub(/[^0-9.]/,"",$i); print $i; break } }' | sort -n | tail -1)
[[ -z "$MAX_TEMP" ]] && exit 0

if ! awk -v t="$MAX_TEMP" -v th="$TEMP_THRESHOLD" 'BEGIN{exit !(t>th)}'; then
  rm -f "$STATE/streak"; exit 0
fi

STREAK=$(( $(cat "$STATE/streak" 2>/dev/null || echo 0) + 1 )); echo "$STREAK" > "$STATE/streak"
read -r PID CPU CMD <<<"$(ps -eo pid,%cpu,comm --sort=-%cpu | awk 'NR==2 {print $1, $2, $3}')"
logger -t homelab-tempguard "TEMP ${MAX_TEMP}C > ${TEMP_THRESHOLD}C for ${STREAK} min, top: $CMD (pid $PID, ${CPU}% cpu)"

LAST=$(stat -c %Y "$STATE/notified" 2>/dev/null || echo 0)
if (( $(date +%s) - LAST > 1800 )); then
  touch "$STATE/notified"
  "$HERE/scripts/ntfy.sh" "CPU ${MAX_TEMP}°C" "Above ${TEMP_THRESHOLD}°C for ${STREAK} min. Top: $CMD (${CPU}% cpu). Dust, fan or thermal paste?" high
fi

[[ "$KILL" == "1" && "$STREAK" -ge 3 ]] || exit 0
PROTECTED='^(dockerd|containerd.*|runc|systemd.*|sshd|tailscaled|postgres|redis-server|zfs|z_.*|txg_.*|kworker.*|smartd|journald|apache2|php-fpm.*|restic|rest-server)$'
if [[ "$CMD" =~ $PROTECTED ]]; then
  logger -t homelab-tempguard "kill skipped: $CMD is protected"; exit 0
fi
logger -t homelab-tempguard "SIGTERM -> $PID ($CMD)"
kill -TERM "$PID" 2>/dev/null || true
