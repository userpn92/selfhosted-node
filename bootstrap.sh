#!/usr/bin/env bash
# =============================================================================
#  bootstrap.sh: Ubuntu Server LTS -> a ready services node in about 15 minutes
#
#  Usage (after a fresh install and git clone):
#     cd ~/homelab && ./bootstrap.sh
#
#  Idempotent: safe to run again. It does not touch disks or ZFS pools.
#  Flags:
#     --no-zfs      do not install zfsutils (no data disks yet)
#     --cockpit     install Cockpit with the sensors plugin (optional web admin on :9090)
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WANT_ZFS=1; WANT_COCKPIT=0
for a in "$@"; do
  case "$a" in
    --no-zfs)  WANT_ZFS=0 ;;
    --cockpit) WANT_COCKPIT=1 ;;
    *) echo "unknown flag: $a"; exit 1 ;;
  esac
done

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }

# --- 0. sanity ----------------------------------------------------------------
[[ "$(id -u)" -eq 0 ]] && { echo "Run this as a normal user with sudo, not as root."; exit 1; }
sudo -v

# --- 0b. .env (needed early: LAN_CIDR for tailscale, DATA_ROOT for the directories) ---
if [[ ! -f "$HERE/.env" ]]; then
  cp "$HERE/.env.example" "$HERE/.env"
  echo "  !! Created .env from .env.example. FILL IT IN (LAN_CIDR, TS_HOST, passwords) and run this again."
  exit 1
fi
set -a
# shellcheck disable=SC1091
source "$HERE/.env"
set +a

# --- 1. base packages ---------------------------------------------------------
log "apt: base packages"
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  curl git htop tmux vim rsync jq ca-certificates gnupg \
  restic lm-sensors smartmontools ethtool net-tools wakeonlan \
  cryptsetup apache2-utils unattended-upgrades

if [[ $WANT_ZFS -eq 1 ]]; then
  log "apt: zfsutils-linux"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y zfsutils-linux
  # ARC cap for an 8 GB machine (3 GB). Applies after a reboot, or:
  #   echo 3221225472 | sudo tee /sys/module/zfs/parameters/zfs_arc_max
  sudo install -m 644 "$HERE/config/zfs/zfs.conf" /etc/modprobe.d/zfs.conf
fi

# --- 1b. timezone + sysctl (forwarding BEFORE tailscale up) + UDP GRO ----------
log "timezone + sysctl + udp-gro"
# Timers (backup, disk health) should run in local time, not UTC
sudo timedatectl set-timezone "${TZ:-Etc/UTC}"
# ip/ipv6 forwarding before `tailscale up --advertise-*`, otherwise a warning and a slow exit node
sudo install -m 644 "$HERE/config/sysctl/99-homelab.conf" /etc/sysctl.d/99-homelab.conf
sudo sysctl --system >/dev/null
# Better UDP throughput for a subnet router / exit node (tailscale.com/s/ethtool-config-udp-gro)
NETDEV="$(ip -o route get 8.8.8.8 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')"
sudo tee /etc/systemd/system/homelab-udp-gro.service >/dev/null <<EOF
[Unit]
Description=homelab: UDP GRO forwarding on $NETDEV (Tailscale subnet router / exit node)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/sbin/ethtool -K $NETDEV rx-udp-gro-forwarding on rx-gro-list off

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now homelab-udp-gro.service >/dev/null 2>&1 \
  || echo "  udp-gro: the network card does not support it, skipping"

# --- 2. Docker (official repo) -------------------------------------------------
if ! command -v docker >/dev/null 2>&1; then
  log "docker: install"
  # Official script. If the release is not supported yet, fall back to the Ubuntu packages.
  curl -fsSL https://get.docker.com | sh || {
    echo "  get.docker.com failed, falling back to the Ubuntu packages (docker.io + compose v2)"
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io docker-compose-v2 docker-buildx
  }
fi
sudo usermod -aG docker "$USER"
# GID of the docker group into .env (homepage runs as PUID and needs access to the socket)
DG="$(getent group docker | cut -d: -f3)"
if grep -q '^DOCKER_GID=' "$HERE/.env"; then sed -i "s/^DOCKER_GID=.*/DOCKER_GID=$DG/" "$HERE/.env"
else echo "DOCKER_GID=$DG" >> "$HERE/.env"; fi
sudo install -m 644 "$HERE/config/docker/daemon.json" /etc/docker/daemon.json
# If DATA_ROOT is a ZFS mountpoint (/tank/...): docker waits until it is mounted (see scripts/unlock.sh)
_DR="${DATA_ROOT:-./data}"; [[ "$_DR" = /* ]] || _DR="$HERE/$_DR"
if [[ "$_DR" == /tank/* ]]; then
  sudo mkdir -p /etc/systemd/system/docker.service.d
  sed "s|__DATA_ROOT__|$_DR|" "$HERE/config/systemd/docker-wait-data.conf" \
    | sudo tee /etc/systemd/system/docker.service.d/wait-data.conf >/dev/null
  sudo systemctl daemon-reload
fi
sudo systemctl enable docker
if [[ "$_DR" != /tank/* ]] || mountpoint -q "$_DR"; then
  sudo systemctl restart docker
else
  echo "  docker: will not start until $_DR is mounted (scripts/unlock.sh)"
fi

# --- 3. Tailscale -------------------------------------------------------------
if ! command -v tailscale >/dev/null 2>&1; then
  log "tailscale: install"
  curl -fsSL https://tailscale.com/install.sh | sh
fi
sudo systemctl enable --now tailscaled
log "tailscale: up (open the link if one is shown)"
# --ssh: Tailscale SSH (authenticated by the tailnet)
# --advertise-routes: this server is the subnet router, so from outside you see the whole LAN
# --advertise-exit-node: this server is an exit node, so on public WiFi you leave through the home IP
#   (Tailscale admin -> Machines -> server -> Edit route settings -> approve both)
sudo tailscale up --ssh --hostname=server \
  --advertise-routes="${LAN_CIDR:-192.168.1.0/24}" \
  --advertise-exit-node
# The tailnet address: rest-server, Gitea SSH and Syncthing sync bind to it (see docker-compose.yml)
TS_IP_NOW="$(tailscale ip -4 | head -1)"
if [[ -n "$TS_IP_NOW" ]]; then
  if grep -q '^TS_IP=' "$HERE/.env"; then sed -i "s|^TS_IP=.*|TS_IP=$TS_IP_NOW|" "$HERE/.env"
  else echo "TS_IP=$TS_IP_NOW" >> "$HERE/.env"; fi
fi

# Wake-on-LAN sender (WOL_MAC in .env), from another machine: ssh server wake-host
sudo tee /usr/local/bin/wake-host >/dev/null <<EOF
#!/bin/sh
[ -n "${WOL_MAC:-}" ] || { echo "set WOL_MAC in .env and run bootstrap again"; exit 1; }
wakeonlan "${WOL_MAC:-}" && echo "WoL -> ${WOL_MAC:-}"
EOF
sudo chmod +x /usr/local/bin/wake-host

# --- 4. sshd: keys only, no password ------------------------------------------
log "sshd: hardening (key-only)"
# sshd keeps the FIRST value it finds. Ubuntu's 50-cloud-init.conf (PasswordAuthentication yes)
# used to win over an old 99-homelab.conf, which left password login on. The file is installed
# as 01-homelab.conf so it is read first.
sudo rm -f /etc/ssh/sshd_config.d/99-homelab.conf
if [[ -s "$HOME/.ssh/authorized_keys" ]]; then
  sudo install -m 644 "$HERE/config/ssh/01-homelab.conf" /etc/ssh/sshd_config.d/01-homelab.conf
  sudo sshd -t && { sudo systemctl reload ssh || sudo systemctl reload sshd; }
  sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin) '
else
  echo "  !! ~/.ssh/authorized_keys is empty: NOT disabling password login (you would lock yourself out)."
  echo "     From your laptop: ssh-copy-id $USER@<server> and run the bootstrap again."
fi

# --- 5. sysctl / sensors / auto-updates ---------------------------------------
log "sysctl + sensors + unattended-upgrades"
sudo install -m 644 "$HERE/config/sysctl/99-homelab.conf" /etc/sysctl.d/99-homelab.conf
sudo sysctl --system >/dev/null
sudo sensors-detect --auto >/dev/null 2>&1 || true
sudo dpkg-reconfigure -f noninteractive unattended-upgrades

# --- 5b. Disk health: smartd (self-tests + ntfy) + monthly ZFS scrub ----------
log "smartd + zfs scrub"
sed "s|__REPO__|$HERE|g" "$HERE/config/smartd.conf" | sudo tee /etc/smartd.conf >/dev/null
sudo systemctl enable --now smartmontools 2>/dev/null || sudo systemctl enable --now smartd
sudo systemctl restart smartmontools 2>/dev/null || sudo systemctl restart smartd
# disk-health.sh runs as $USER and needs smartctl and zpool without a password
echo "$USER ALL=(root) NOPASSWD: /usr/sbin/smartctl, /usr/sbin/zpool status, /usr/sbin/zpool status *, /usr/sbin/zpool list, /usr/sbin/zpool list *" \
  | sudo tee /etc/sudoers.d/homelab-disk-health >/dev/null && sudo chmod 440 /etc/sudoers.d/homelab-disk-health
if command -v zpool >/dev/null && zpool list -H tank >/dev/null 2>&1; then
  sudo systemctl enable --now zfs-scrub-monthly@tank.timer 2>/dev/null \
    || echo "  zfs-scrub-monthly@tank.timer does not exist: create a monthly scrub timer by hand"
fi

# --- 6. Optional: Cockpit -----------------------------------------------------
if [[ $WANT_COCKPIT -eq 1 ]]; then
  log "cockpit (+sensors plugin)"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y cockpit
  sudo systemctl enable --now cockpit.socket
  # the sensors plugin is installed only with a pinned version and checksum, see the script
  "$HERE/scripts/install-cockpit-sensors.sh" || echo "cockpit-sensors: skipped"
fi

# --- 7. Data dirs -------------------------------------------------------------
log "data dirs"
DATA_ROOT="${DATA_ROOT:-./data}"
[[ "$DATA_ROOT" = /* ]] || DATA_ROOT="$HERE/$DATA_ROOT"
if [[ "$DATA_ROOT" == /tank/* ]] && ! mountpoint -q "/tank" && ! mountpoint -q "$DATA_ROOT"; then
  # Never mkdir under /tank before the pool is mounted: the files would land on the system disk
  # and the later `zfs mount` would fail ("directory is not empty").
  echo "  !! $DATA_ROOT: the pool is not mounted, skipping. Unlock the pool and run this again."
else
  # Create ONLY the directories that are missing. Never chown -R existing ones: after the first
  # `compose up` they belong to the container users (www-data 33, postgres 70, netdata 201) and a
  # re-run of the bootstrap would break Nextcloud and Postgres.
  sudo mkdir -p "$DATA_ROOT"
  sudo chown "$USER:$USER" "$DATA_ROOT"          # the root only, not recursive
  for d in kuma gitea gitea-db syncthing nextcloud/html nextcloud/data nextcloud-db \
           vaultwarden restic netdata/config netdata/lib netdata/cache open-webui; do
    if [[ ! -d "$DATA_ROOT/$d" ]]; then
      mkdir -p "$DATA_ROOT/$d"
      if [[ "$d" == netdata/* ]]; then sudo chown 201:201 "$DATA_ROOT/$d"; fi
    fi
  done
fi

# --- 8. systemd timers (snapshots, restic maintenance, temperature guard) -----
log "systemd timers"
"$HERE/scripts/install-timers.sh"

# --- 9. Done -------------------------------------------------------------------
cat <<EOF

==========================================================================
 Bootstrap OK. Next steps:
   1. Tailscale admin -> Machines -> server -> approve subnet routes and exit node
   2. newgrp docker                 (or log out and in for the docker group)
   3. docker compose pull && docker compose up -d
   4. ./scripts/tailscale-serve.sh  (HTTPS on the tailnet for all services)
   5. make restic-user NAME=laptop  (a user for backups from another machine)
 Tailscale: $(tailscale ip -4 2>/dev/null || echo '?')   MagicDNS: $(tailscale status --json 2>/dev/null | jq -r '.Self.DNSName' | sed 's/\.$//')
==========================================================================
EOF
