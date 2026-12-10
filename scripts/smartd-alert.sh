#!/usr/bin/env bash
# Called by smartd (-M exec). Environment: SMARTD_DEVICE, SMARTD_FAILTYPE, SMARTD_MESSAGE, SMARTD_FULLMESSAGE
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRIO=high; [[ "${SMARTD_FAILTYPE:-}" == "EmailTest" ]] && PRIO=low
"$HERE/scripts/ntfy.sh" "SMART ${SMARTD_FAILTYPE:-alert} ${SMARTD_DEVICE:-}" "${SMARTD_MESSAGE:-no message}" "$PRIO"
