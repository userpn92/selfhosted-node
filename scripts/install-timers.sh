#!/usr/bin/env bash
# Install the systemd units from ./systemd with the right path of the repository.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
for u in "$HERE"/systemd/*; do
  name="$(basename "$u")"
  sed "s|__REPO__|$HERE|g; s|__USER__|$USER|g" "$u" | sudo tee "/etc/systemd/system/$name" >/dev/null
done
sudo systemctl daemon-reload
for t in homelab-snapshot homelab-restic-maint homelab-tempguard homelab-heartbeat homelab-disk-health; do
  sudo systemctl enable --now "$t.timer"
done
# The server backup needs SERVER_RESTIC_REPOSITORY in .env first, so enable it by hand:
#   sudo systemctl enable --now homelab-backup.timer
systemctl list-timers 'homelab-*' --no-pager
