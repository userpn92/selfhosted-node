# Architecture

One Ubuntu Server machine runs a set of self-hosted services with Docker Compose. Tailscale is the
only way in. Everything that is not data lives in this repository, so a lost machine is rebuilt
with a clone, one script and a restore.

## Request path

```mermaid
flowchart LR
  subgraph TN["Tailnet (WireGuard)"]
    C["Laptop / phone"]
  end
  C -- "HTTPS :443 ... :15443" --> TS["tailscale serve<br/>TLS, Let's Encrypt cert"]
  TS -- "http://127.0.0.1:PORT" --> S
  subgraph S["Docker Compose on the server"]
    NC["Nextcloud + Postgres + Redis + cron"]
    GT["Gitea + Postgres"]
    VW["Vaultwarden"]
    UK["Uptime Kuma"]
    ST["Syncthing"]
    ND["Netdata (host network)"]
    HP["Homepage"]
    DZ["Dozzle (logs, localhost only)"]
    OW["Open WebUI (profile llm)"]
    RS["restic rest-server (append-only)"]
  end
  L["LAN (fallback, plain HTTP)"] -. "LAN_IP:PORT" .-> S
```

Nothing is forwarded on the router. `tailscale serve` terminates TLS with a valid certificate for
the machine's tailnet name and proxies to localhost, one HTTPS port per service. The same ports
also answer on the LAN as a fallback, without TLS. Nextcloud and Vaultwarden are only usable over
the HTTPS path.

## Config and data

| | Lives in | Backed up by |
|---|---|---|
| Compose file, scripts, units, configs | this repository | git |
| Secrets | `.env` (git-ignored) | restic, together with the data |
| Service data | `${DATA_ROOT}` (`./data`, or a ZFS dataset such as `/tank/homelab`) | ZFS snapshots, restic |

`bootstrap.sh` creates only the directories that are missing and never runs a recursive `chown`.
After the first `compose up` those directories belong to the container users (www-data, postgres,
netdata), and a recursive chown on a re-run would break Nextcloud and Postgres.

## Boot and unlock

With data on an encrypted ZFS pool, the machine boots without the data. `docker.service` has a
drop-in (`config/systemd/docker-wait-data.conf`) that refuses to start until `DATA_ROOT` is a
mountpoint, so no container ever writes into an empty directory on the system disk. After a reboot
`make unlock` loads the key, mounts the pool, starts Docker and brings the services up.

## Scheduled work

| Timer | When | What |
|---|---|---|
| `homelab-snapshot` | hourly | ZFS snapshot, label chosen from the clock (hourly, daily, weekly, monthly), with retention |
| `homelab-backup` | 03:30 daily | database dumps, restic to the second destination. Enabled by hand once `SERVER_RESTIC_REPOSITORY` is set |
| `homelab-restic-maint` | Sunday 04:00 | prune each client repository, then check a data subset |
| `homelab-disk-health` | 08:00 daily | ZFS status and SMART attributes, push alert only on a problem |
| `homelab-tempguard` | every minute | CPU temperature, notify only by default |
| `homelab-heartbeat` | every 5 minutes | ping an external checker, so a dead server is noticed from outside |
| `smartd` | 02:00 short test, Saturday 03:00 long test | SMART self-tests, alerts through ntfy |

## Decisions

- **Compose, not Kubernetes.** One host, a handful of services. A cluster would add failure modes
  without adding availability.
- **No Portainer.** Changes made in a UI do not reach git. Dozzle gives read-only logs instead.
- **Temperature guard notifies, it does not kill.** An earlier version killed the heaviest process.
  It killed containerd during every `docker pull`, because unpacking layers pins the CPU. The CPU
  throttles and powers off by itself at its critical limit, so killing protects nothing. Killing is
  an opt-in (`TEMP_GUARD_KILL=1`) with a protected-process list and a three-minute streak.
- **sshd drop-in is named `01-homelab.conf`.** sshd keeps the first value it reads. Ubuntu's
  `50-cloud-init.conf` enables password login, and a drop-in sorted after it is ignored.
- **The heartbeat lives outside the server.** A monitor that runs on the machine it watches cannot
  report that the machine is gone.
- **Homepage runs with `PGID` set to the docker group.** `group_add` is not enough because the
  image's entrypoint drops supplementary groups.
- **Nextcloud trusts the Docker network as a proxy.** Without `TRUSTED_PROXIES` every client
  appears as the Docker gateway and the brute-force throttle locks everybody out at once.
- **Gitea installs non-interactively.** The web wizard sends an empty database password.

## Limits

- Single host: a hardware failure means downtime until the restore finishes.
- Container tags are `latest` or a major version. Pin them after the first successful start
  (`docker compose images`).
- The Docker socket is mounted read-only into Homepage, Uptime Kuma, Dozzle and Netdata. Read-only
  access to the socket still exposes the Docker API. See [SECURITY.md](SECURITY.md).
