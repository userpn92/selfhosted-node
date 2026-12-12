#!/usr/bin/env bash
# =============================================================================
#  disk-health.sh [--report]: daily disk check, alerts ONLY when something is wrong.
#
#  Checks:
#   1. zpool status -x          DEGRADED, errors, or a scrub with errors
#   2. smartctl -H              overall SMART health
#   3. SMART attributes that predict failure (Backblaze and Google studies):
#        5   Reallocated_Sector_Ct     > 0  the disk has started to fail, plan a replacement
#        187 Reported_Uncorrect        > 0
#        188 Command_Timeout           > 0
#        197 Current_Pending_Sector    > 0  sectors that cannot be read, back up NOW
#        198 Offline_Uncorrectable     > 0
#        199 UDMA_CRC_Error_Count      rising: a bad SATA cable, not the disk
#   4. temperature above 50 C
#  --report: print a table for every disk (no alert)
#  Timer: systemd/homelab-disk-health.timer (daily 08:00)
# =============================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPORT=0; [[ "${1:-}" == "--report" ]] && REPORT=1
PROBLEMS=()

# --- ZFS ----------------------------------------------------------------------
if command -v zpool >/dev/null && [[ -n "$(zpool list -H 2>/dev/null)" ]]; then
  ZX="$(sudo zpool status -x 2>&1)"
  if [[ "$ZX" != "all pools are healthy" ]]; then
    PROBLEMS+=("ZFS: $(sudo zpool status -x | head -20)")
  fi
  [[ $REPORT -eq 1 ]] && { echo "== ZFS"; sudo zpool status; sudo zpool list; echo; }
fi

# --- SMART per disk -----------------------------------------------------------
[[ $REPORT -eq 1 ]] && printf '%-8s %-22s %-6s %5s %5s %5s %5s %5s %5s %4s\n' DISK MODEL HEALTH RALLOC PEND OFFUN UNCOR TMOUT CRC TEMP
for d in /dev/sd? /dev/nvme?n1; do
  [[ -b "$d" ]] || continue
  OUT="$(sudo smartctl -a "$d" 2>/dev/null)"
  MODEL="$(grep -E '^(Device Model|Model Number)' <<<"$OUT" | head -1 | cut -d: -f2 | xargs | cut -c1-22)"
  HEALTH="$(grep -E 'overall-health' <<<"$OUT" | awk -F: '{print $2}' | xargs)"
  attr() { awk -v id="$1" '$1==id {print $10}' <<<"$OUT" | head -1; }
  RALLOC="$(attr 5)"; UNCOR="$(attr 187)"; TMOUT="$(attr 188)"; PEND="$(attr 197)"; OFFUN="$(attr 198)"; CRC="$(attr 199)"
  # raw value of 194 (or 190): only the first number, not "(Min/Max 20/45)"
  TEMP="$(attr 194)"; [[ -z "$TEMP" ]] && TEMP="$(attr 190)"; TEMP="${TEMP%%[^0-9]*}"
  # NVMe
  if [[ "$d" == /dev/nvme* ]]; then
    PEND="$(grep -E 'Media and Data Integrity Errors' <<<"$OUT" | grep -oE '[0-9]+$')"
    TEMP="$(grep -E '^Temperature:' <<<"$OUT" | grep -oE '[0-9]+' | head -1)"
  fi
  [[ $REPORT -eq 1 ]] && printf '%-8s %-22s %-6s %5s %5s %5s %5s %5s %5s %4s\n' "${d#/dev/}" "$MODEL" "${HEALTH:-?}" "${RALLOC:-0}" "${PEND:-0}" "${OFFUN:-0}" "${UNCOR:-0}" "${TMOUT:-0}" "${CRC:-0}" "${TEMP:-?}"

  [[ -n "$HEALTH" && "$HEALTH" != "PASSED" && "$HEALTH" != "OK" ]] && PROBLEMS+=("$d ($MODEL): SMART health $HEALTH, REPLACE NOW")
  [[ "${PEND:-0}" -gt 0 ]]   && PROBLEMS+=("$d ($MODEL): Current_Pending_Sector=$PEND, sectors cannot be read: back up and replace")
  [[ "${RALLOC:-0}" -gt 0 ]] && PROBLEMS+=("$d ($MODEL): Reallocated_Sector_Ct=$RALLOC, the disk is wearing out: plan a replacement")
  [[ "${OFFUN:-0}" -gt 0 ]]  && PROBLEMS+=("$d ($MODEL): Offline_Uncorrectable=$OFFUN")
  [[ "${UNCOR:-0}" -gt 0 ]]  && PROBLEMS+=("$d ($MODEL): Reported_Uncorrect=$UNCOR")
  [[ "${TMOUT:-0}" -gt 0 ]]  && PROBLEMS+=("$d ($MODEL): Command_Timeout=$TMOUT, check the cable and power")
  [[ "${TEMP:-0}" -gt 50 ]]  && PROBLEMS+=("$d ($MODEL): ${TEMP}°C, check airflow")
  # CRC: only if it grew since the last run (cable)
  STATE="/var/tmp/homelab-crc-${d#/dev/}"; PREV="$(cat "$STATE" 2>/dev/null || echo 0)"
  [[ "${CRC:-0}" -gt "$PREV" ]] && PROBLEMS+=("$d ($MODEL): UDMA_CRC_Error_Count $PREV->$CRC, check or replace the SATA cable")
  echo "${CRC:-0}" > "$STATE" 2>/dev/null || true
done

# --- Result -------------------------------------------------------------------
if [[ ${#PROBLEMS[@]} -gt 0 ]]; then
  MSG="$(printf '%s\n' "${PROBLEMS[@]}")"
  echo "$MSG"
  "$HERE/scripts/ntfy.sh" "Disk health" "$MSG" high
  exit 1
fi
[[ $REPORT -eq 1 ]] && echo -e "\nAll OK."
exit 0
