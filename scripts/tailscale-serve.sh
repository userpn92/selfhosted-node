#!/usr/bin/env bash
# =============================================================================
#  tailscale-serve.sh: HTTPS with valid certificates (Let's Encrypt through Tailscale)
#  for every service, INSIDE the tailnet only. Nothing is opened to the internet.
#
#  Prerequisite (once): Tailscale admin -> DNS -> MagicDNS ON + HTTPS Certificates ON
#  Usage:  ./scripts/tailscale-serve.sh        (idempotent: resets and writes again)
#          ./scripts/tailscale-serve.sh --off  (removes everything)
# =============================================================================
set -euo pipefail

if [[ "${1:-}" == "--off" ]]; then
  sudo tailscale serve reset
  echo "tailscale serve: reset"; exit 0
fi

sudo tailscale serve reset >/dev/null 2>&1 || true

# https port -> local backend
declare -A MAP=(
  [443]="http://127.0.0.1:8080"     # Nextcloud
  [8443]="http://127.0.0.1:3000"    # Gitea
  [9443]="http://127.0.0.1:3001"    # Uptime Kuma
  [10443]="http://127.0.0.1:8384"   # Syncthing
  [11443]="http://127.0.0.1:8222"   # Vaultwarden
  [12443]="http://127.0.0.1:19999"  # Netdata
  [13443]="http://127.0.0.1:3002"   # Homepage
  [14443]="http://127.0.0.1:8888"   # Dozzle (logs)
  [15443]="http://127.0.0.1:3003"   # Open WebUI (profile llm)
)

for port in "${!MAP[@]}"; do
  sudo tailscale serve --bg --https="$port" "${MAP[$port]}" >/dev/null
done

echo "tailscale serve is active:"
sudo tailscale serve status
