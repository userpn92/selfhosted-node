#!/usr/bin/env bash
# ntfy.sh "<title>" "<message>" [priority]: push to a phone through ntfy.sh (NTFY_TOPIC in .env)
# Used by smartd, disk-health and others. With an empty NTFY_TOPIC it only writes to the journal.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
[[ -f "$HERE/.env" ]] && { set -a; source "$HERE/.env"; set +a; }
TITLE="${1:-homelab}"; MSG="${2:-}"; PRIO="${3:-default}"
logger -t homelab-alert "[$TITLE] $MSG"
[[ -n "${NTFY_TOPIC:-}" ]] || exit 0
curl -fsS -m 10 --retry 2 -o /dev/null \
  -H "Title: $(hostname -s): $TITLE" -H "Priority: $PRIO" -H "Tags: warning" \
  -d "$MSG" "https://ntfy.sh/$NTFY_TOPIC" || logger -t homelab-alert "ntfy send failed"
