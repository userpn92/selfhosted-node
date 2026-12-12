# homelab

A self-hosted services node on one Ubuntu Server machine, kept entirely in git.

Principles:

- **Everything in git, config is not data.** Compose file, scripts, units and configs live here. Service data lives under `DATA_ROOT` and is backed up, never committed.
- **Remote access only through Tailscale.** No port forwarding. HTTPS with valid certificates comes from `tailscale serve`. Web UIs listen on 127.0.0.1; rest-server, Gitea SSH and Syncthing sync listen on the Tailscale address.
- **Backups that survive a compromised client.** The backup target is an append-only restic server. Pruning happens only on the server itself.
- **The box tells you when it is unwell.** Disk health, CPU temperature and a heartbeat to an external checker send push alerts, and a dead server is noticed from outside.

```
fresh Ubuntu Server  ->  git clone  ->  ./bootstrap.sh  ->  edit .env  ->  docker compose up -d  ->  ./scripts/tailscale-serve.sh
```

## What is in it

| Path | Purpose |
|---|---|
| `bootstrap.sh` | Idempotent setup: Docker, Tailscale (SSH, subnet router, exit node), restic, ZFS tools, key-only sshd, sysctl, SMART monitoring, timers |
| `docker-compose.yml` | Nextcloud, Gitea, Syncthing, Uptime Kuma, Vaultwarden, Netdata, restic rest-server, Homepage, Dozzle, Open WebUI (profile `llm`) |
| `.env.example` | Every secret and path. Copy to `.env`, which is git-ignored |
| `Makefile` | `make up / update / logs / serve / restic-user / snapshot / backup / check / unlock / disks` |
| `scripts/` | ZFS snapshots with retention, server backup, restic maintenance, disk health, temperature guard, ntfy alerts, tailscale serve, unlock after reboot |
| `systemd/` | Services and timers for the scripts above, installed by the bootstrap |
| `config/` | Homepage dashboard, ZFS ARC cap, Docker daemon, sshd, sysctl, smartd, Nextcloud HSTS, an example Tailscale policy |
| `docs/` | [Architecture](docs/ARCHITECTURE.md), [backup and restore](docs/BACKUP-AND-RESTORE.md), [security model](docs/SECURITY.md) |

## Access (inside the tailnet)

| Service | HTTPS port | Local port |
|---|---|---|
| Nextcloud | 443 | 8080 |
| Gitea | 8443 | 3000 (git over SSH: 222) |
| Uptime Kuma | 9443 | 3001 |
| Syncthing | 10443 | 8384 |
| Vaultwarden | 11443 | 8222 |
| Netdata | 12443 | 19999 |
| Homepage | 13443 | 3002 |
| Dozzle (logs) | 14443 | 127.0.0.1 only |
| Open WebUI | 15443 | 127.0.0.1 only |
| restic rest-server | n/a | 8000 (`rest:http://<user>:<pass>@<host>:8000/<user>`) |

## Day-to-day

```
make update      # ZFS snapshot, pull new images, restart changed services
make backup      # DB dumps + restic to the second destination
make check       # restic integrity check on every client repository
make disks       # ZFS and SMART health table
make unlock      # after a reboot: load the ZFS key, mount, start Docker and services
```

## Notes

- Single host by design. This is not a cluster.
- The scripts are plain bash, checked with `bash -n` and shellcheck in CI. The compose file is validated against `.env.example` in CI.
- Secrets never enter git: `.env`, the rest-server `.htpasswd` and any scratch notes are ignored.

## Secret scanning

Every push and pull request runs [gitleaks](https://github.com/gitleaks/gitleaks) over the whole git
history and the working tree (`.github/workflows/gitleaks.yml`), and it runs weekly as well so newer
rules also check old commits. The binary is pinned to a version and verified against a SHA-256
checksum stored in the workflow, and findings are redacted in the public log. Rules are the gitleaks
defaults, extended in `.gitleaks.toml`; allow-list only confirmed false positives there.

To check before a commit leaves your machine, install gitleaks and the optional hook:

```
pip install pre-commit && pre-commit install
gitleaks git . --redact          # or scan the history by hand
```

If a scan ever finds a real secret, rotate it first. Removing it from git history does not undo
the exposure.

## Licence

MIT
