# Security model

The server holds files, passwords and source code, so the model is simple and strict: reach it
only through an authenticated overlay network, keep secrets out of git, and assume any one
machine or credential can be lost.

## Exposure

- **No port forwarding.** The router exposes nothing. Reachability comes from Tailscale.
- **Valid TLS inside the tailnet.** `tailscale serve` terminates HTTPS with a Let's Encrypt
  certificate for the machine's tailnet name. Services that need a secure context, such as
  Nextcloud and Vaultwarden, are used through it.
- **Listening addresses.** Web UIs bind to `BIND_ADDR` (default 127.0.0.1) and are reached
  through `tailscale serve`. Services that other machines must reach directly (rest-server,
  Gitea SSH, Syncthing sync) bind to `TS_IP`, the tailnet address. Nothing binds to 0.0.0.0, so
  the LAN sees none of them unless you set `BIND_ADDR` to the LAN address on purpose.
- **Root units run scripts from the user checkout.** The systemd units run as root and execute
  scripts in the repository directory. Whoever can write there can run code as root, so keep it
  owned by the admin user and not group-writable.
- **Known limitation: Netdata.** It runs with `network_mode: host` and listens on port 19999 on
  every interface, including the LAN, because host networking ignores the compose `ports`
  setting. Block it with the host firewall (`ufw deny 19999` from the LAN) or drop the service if
  that is not acceptable.
- **Access policy.** `config/tailscale/acl.hujson` is an example: the owner reaches everything, a
  tagged appliance never starts a connection, and a guest gets one port on one device. It
  includes `tests`, which Tailscale runs on every save, and a warning not to use
  `autogroup:member` as a source with destination `*`.

## Host

- **sshd is key-only.** The drop-in is installed as `01-homelab.conf` so it wins over cloud-init's
  file. The bootstrap refuses to disable passwords if `~/.ssh/authorized_keys` is empty.
  Tailscale SSH (`--ssh`) is on as well, with check mode in the example policy.
- **Automatic security updates** through `unattended-upgrades`.
- **Disk health** is monitored (SMART self-tests, ZFS status) and a failing disk raises a push alert.
- **Optional disk encryption.** With a ZFS-encrypted data pool the machine cannot serve data after a
  theft or a reboot until someone unlocks it (`make unlock`).

## Secrets

- Every push is scanned for committed secrets by gitleaks over the full history (see the README).
  A finding fails the build. A leaked secret must be rotated, not only deleted.
- `.env` is git-ignored, and `.env.example` holds only placeholders. The bootstrap writes the
  Docker group id into `.env`, nothing else.
- `.env` is included in the restic backup, so the backup repository password is the root of trust.
  Store it off the machine.
- The Vaultwarden admin panel is off unless `VW_ADMIN_TOKEN` is set, and signups can be closed
  after the first account.
- Gitea registration is disabled. Accounts are created by an admin.

## Backups

The rest-server is append-only and uses private repositories. A compromised client can add data
but cannot delete history or read another client's repository. Pruning runs only on the server.
See [BACKUP-AND-RESTORE.md](BACKUP-AND-RESTORE.md).

## Known limits

- **The Docker socket is mounted into four containers**, read-only. Read-only on a socket still
  allows API calls that list containers and their environment. An attacker who owns one of these
  containers learns a lot, and in some setups can escalate. A socket proxy that allows only the
  needed endpoints would narrow this.
- **LAN fallback ports are plain HTTP.** Use the HTTPS names.
- **ntfy.sh is a public service.** The topic name is the only secret. Use a random one and keep
  alert text free of credentials.
- **Images track `latest` or a major tag** until pinned.
- **Single host.** There is no redundancy for the services themselves.
