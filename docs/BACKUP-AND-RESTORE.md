# Backup and restore

The aim is 3-2-1: three copies, two kinds of storage, one off the machine. The design assumes a
client can be compromised and that the server's own disk can die.

## What protects what

| Layer | Protects against | Where |
|---|---|---|
| ZFS snapshots, hourly | a bad update, an accidental delete | same pool, `scripts/zfs-snapshot.sh` |
| restic rest-server, append-only | ransomware or a mistake on a client machine | `${DATA_ROOT}/restic`, one private repository per client |
| Pruning only on the server | a compromised client deleting history | `scripts/restic-maintenance.sh`, Sunday 04:00 |
| restic to a second destination | losing the server | `scripts/server-backup.sh`, 03:30 daily |
| Heartbeat and push alerts | silent failure | healthchecks.io, ntfy |

Retention is 14 daily, 8 weekly and 12 monthly snapshots for restic, and 24 hourly, 14 daily,
8 weekly, 6 monthly, 10 manual and 5 pre-update snapshots for ZFS.

## Clients

```
make restic-user NAME=laptop        # creates the user and prints the repository URL
restic -r rest:http://laptop:<pass>@<host>:8000/laptop init
restic -r rest:http://laptop:<pass>@<host>:8000/laptop backup ~/Documents
```

The server is started with `--append-only --private-repos`. A client can add snapshots but cannot
forget or prune, and it cannot read another client's repository. Put each repository password in
`${DATA_ROOT}/restic/<user>.password` (mode 600) so the weekly maintenance can prune and check.

## The server's own data

`make backup` does this, in order:

1. `pg_dump -Fc` of the Nextcloud and Gitea databases into `${DATA_ROOT}/_dumps/`.
2. `vaultwarden backup`, which writes a consistent SQLite copy. The live database with its WAL is
   not safe to copy while the service runs. The 7 newest copies are kept.
3. Nextcloud maintenance mode on, so files and database stay consistent.
4. `restic backup` of `${DATA_ROOT}` and `.env`, excluding the client repositories (they already
   have a copy on the clients), Netdata's cache and Nextcloud's image previews.
5. Maintenance mode off, then `restic forget --prune` with the retention above.

Keep the value of `SERVER_RESTIC_PASSWORD` somewhere off this machine. Without it the backup cannot
be opened.

## Restore

These steps follow from the scripts. Rehearse them on a spare machine before you need them.

**A file or a bad update.** Roll back the dataset or copy from a snapshot:

```
zfs list -t snapshot tank/homelab
sudo zfs rollback tank/homelab@pre-update-YYYYMMDD-HHMM       # whole dataset, newer snapshots are lost
ls /tank/homelab/.zfs/snapshot/                                # or copy single files out
```

**A client machine.** From the client: `restic -r rest:http://<user>:<pass>@<host>:8000/<user> restore latest --target /restore`.

**A database.**

```
restic -r "$SERVER_RESTIC_REPOSITORY" restore latest --target /restore --include '*/_dumps/*'
docker compose exec -T nextcloud-db pg_restore -U nextcloud -d nextcloud --clean --if-exists < /restore/.../nextcloud.pgdump
docker compose exec -T gitea-db    pg_restore -U gitea    -d gitea     --clean --if-exists < /restore/.../gitea.pgdump
```

**Vaultwarden.** Stop the container, copy the newest `db_*.sqlite3` to `db.sqlite3` in
`${DATA_ROOT}/vaultwarden/` next to `rsa_key.pem`, start it.

**The whole server.**

1. Fresh Ubuntu Server, `git clone`, `./bootstrap.sh`. It stops once to ask you to fill in `.env`.
2. Unlock and mount the pool if used (`./scripts/unlock.sh`) so `${DATA_ROOT}` exists on the
   pool and not on the system disk.
3. Restore `.env` and `${DATA_ROOT}` from the second destination with `restic restore latest`,
   then `docker compose up -d` and
   `./scripts/tailscale-serve.sh`.
4. Approve the subnet routes and the exit node again in the Tailscale admin.
