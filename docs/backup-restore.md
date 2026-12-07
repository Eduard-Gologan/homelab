# Backup and restore

## What is backed up

| Data | How |
|---|---|
| `/etc` | files (system config, netplan, sshd, PostgreSQL conf) |
| `/srv/stacks` | compose files, `.env`, app data (SQLite DBs, Pi-hole config) |
| PostgreSQL | `pg_dumpall --globals-only` (roles) + `pg_dump -Fc` per database in `/srv/backups/postgres` |

Excluded: Jellyfin transcoding cache and directories tagged as caches (`--exclude-caches`). The media library itself is not
backed up (it can be re-ripped/re-downloaded; it lives on the same USB disk).

## Install

```bash
# external disk: find the UUID and mount it by UUID with nofail
sudo blkid
sudo mkdir -p /mnt/backup   # add the line from host/fstab.example
sudo systemctl daemon-reload && sudo mount -a && findmnt /mnt/backup

sudo apt install -y restic
sudo install -d -m 700 /root/.config/restic
sudo sh -c 'openssl rand -base64 32 > /root/.config/restic/password'
sudo chmod 600 /root/.config/restic/password
# store a copy of this password OUTSIDE the server (password manager)

sudo env HOME=/root RESTIC_PASSWORD_FILE=/root/.config/restic/password \
  restic init --repo /mnt/backup/restic-homelab

sudo install -m 700 backup/homelab-backup.sh /usr/local/sbin/
sudo cp backup/homelab-backup.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now homelab-backup.timer
sudo systemctl start homelab-backup.service     # first run
journalctl -u homelab-backup.service -n 50
```

## Restore test (done and verified)

```bash
sudo -i     # sudo-rs has no "sudo -E": use a root shell or "sudo env VAR=..."
export RESTIC_REPOSITORY=/mnt/backup/restic-homelab
export RESTIC_PASSWORD_FILE=/root/.config/restic/password
restic snapshots
restic restore latest --target /tmp/restore-test --include /srv/stacks/uptime-kuma
diff -r /tmp/restore-test/srv/stacks/uptime-kuma/compose.yaml /srv/stacks/uptime-kuma/compose.yaml
pg_restore --list /tmp/restore-test/srv/backups/postgres/<db>.dump | head
rm -rf /tmp/restore-test
```

### Full service restore
```bash
docker compose -f /srv/stacks/<svc>/compose.yaml down
restic restore latest --target / --include /srv/stacks/<svc>
docker compose -f /srv/stacks/<svc>/compose.yaml up -d
```

### Database restore
```bash
restic restore latest --target /tmp/pg --include /srv/backups/postgres
sudo -u postgres psql -f /tmp/pg/srv/backups/postgres/globals.sql          # roles
sudo -u postgres pg_restore -C -d postgres /tmp/pg/srv/backups/postgres/<db>.dump
```
