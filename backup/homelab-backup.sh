#!/usr/bin/env bash
# /usr/local/sbin/homelab-backup.sh  (root:root 0700)
# Nightly restic backup to the external USB HDD: /srv/stacks, PostgreSQL dumps, /etc.
set -euo pipefail

export RESTIC_REPOSITORY=/mnt/backup/restic-homelab
export RESTIC_PASSWORD_FILE=/root/.config/restic/password
DUMP_DIR=/srv/backups/postgres
STACKS=/srv/stacks
# Pi-hole stays up: it is the home DNS (stopping it = no Internet for the family)
STOP_STACKS="uptime-kuma portainer dozzle beszel beszel-agent jellyfin"

# Refuse to run if the USB disk is not mounted (would fill the root FS instead)
mountpoint -q /mnt/backup || { echo "backup HDD not mounted"; exit 1; }

# 1. PostgreSQL: roles/tablespaces + one custom-format dump per database (pg_restore-able)
runuser -u postgres -- pg_dumpall --globals-only > "$DUMP_DIR/globals.sql"
for db in $(runuser -u postgres -- psql -Atc "SELECT datname FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres'"); do
  runuser -u postgres -- pg_dump -Fc "$db" > "$DUMP_DIR/$db.dump"
done

# 2. Stop the stacks for a consistent copy of their SQLite files; always restart them
restart_stacks() { for s in $STOP_STACKS; do (cd "$STACKS/$s" && docker compose start) || true; done; }
trap restart_stacks EXIT
for s in $STOP_STACKS; do (cd "$STACKS/$s" && docker compose stop); done

# 3. Backup, retention, integrity check
restic backup "$STACKS" "$DUMP_DIR" /etc --tag nightly --exclude-caches --exclude /srv/stacks/jellyfin/cache
restic forget --tag nightly --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
restic check
