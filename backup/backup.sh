#!/bin/bash
set -euo pipefail

set -a
source /home/admin/.restic-env
set +a

LOGFILE=/home/admin/backup.log
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# Healthchecks.io: /start beim Beginn, Erfolg oder /<exit-code> am Ende.
# Bleibt der Ping ganz aus (Box aus, cron tot), alarmiert Healthchecks selbst.
# Die URL liegt ausserhalb des Skripts, weil es in ein Git-Repo kopiert wird.
HC_URL=$(cat /home/admin/.healthchecks-url 2>/dev/null || true)
hc() {
    [ -n "$HC_URL" ] || return 0
    curl -fsS -m 10 --retry 3 -o /dev/null --data-raw "${2:-}" "$HC_URL$1" || true
}
VW_STOPPED=0
on_exit() {
    local rc=$?
    # Vaultwarden darf nie gestoppt zurueckbleiben, egal wo das Skript abbricht
    if [ "$VW_STOPPED" -eq 1 ]; then docker start vaultwarden-vaultwarden-1 >/dev/null 2>&1 || true; fi
    if [ "$rc" -eq 0 ]; then
        hc ""
    else
        log "FAILED with exit code $rc"
        hc "/$rc" "$(tail -n 15 "$LOGFILE" 2>/dev/null)"
    fi
}
trap on_exit EXIT
hc /start
log "Starting backup"

# Das Repo liegt auf einer USB-Platte an server2, die nach einem Neustart
# nicht zwangslaeufig anlaeuft. Ohne diese Pruefung wuerde restic bei
# fehlender Platte klaglos ein neues, leeres Repo im Mountpoint anlegen.
log "Verifying backup target is mounted"
if ! ssh -o BatchMode=yes -o ConnectTimeout=10 backup@server2 \
        'mountpoint -q /mnt/archive'; then
    log "FATAL: /mnt/archive is not mounted on server2 - aborting"
    exit 1
fi

# Die Immich-Originale liegen auf einer USB-SSD. Fehlt sie, waere der
# Mountpoint leer und restic wuerde einen Snapshot ohne Fotos anlegen.
log "Verifying Immich library disk is mounted"
if ! mountpoint -q /mnt/immich-library; then
    log "FATAL: /mnt/immich-library is not mounted - aborting"
    exit 1
fi

log "Dumping Immich Postgres database"
docker exec -t immich_postgres pg_dumpall --clean --if-exists --username=postgres > /home/admin/immich/db-backups/immich-dump.sql

log "Dumping Paperless Postgres database"
mkdir -p /home/admin/paperless/db-backups
docker exec -t paperless-db-1 pg_dumpall --clean --if-exists --username=paperless > /home/admin/paperless/db-backups/paperless-dump.sql

log "Archiving Paperless media/data volumes"
docker exec paperless-webserver-1 tar cf - -C / usr/src/paperless/media usr/src/paperless/data > /home/admin/paperless/db-backups/paperless-volumes.tar

log "Archiving Home Assistant config"
# HA rewrites .storage files with mode 600, which collapses the ACL mask and
# makes them unreadable to the backup user again. Tar from inside the container
# (runs as root) instead of relying on host-side ACLs holding.
mkdir -p /home/admin/homeassistant/db-backups
docker exec homeassistant tar cf - -C /config . > /home/admin/homeassistant/db-backups/homeassistant-config.tar

log "Snapshotting Vaultwarden data"
# SQLite must not be copied while written to. Stop the container for the copy
# (~1s downtime); on_exit guarantees it comes back up even if the copy fails.
mkdir -p /home/admin/vaultwarden/db-backups
VW_STOPPED=1
docker stop vaultwarden-vaultwarden-1 >/dev/null
rm -rf /home/admin/vaultwarden/db-backups/data
cp -a /home/admin/vaultwarden/data /home/admin/vaultwarden/db-backups/data
docker start vaultwarden-vaultwarden-1 >/dev/null
VW_STOPPED=0

log "Running restic backup"
set +e
restic backup \
    /home/admin/immich/db-backups \
    /home/admin/immich/docker-compose.yml \
    /home/admin/immich/.env \
    /mnt/immich-library \
    /mnt/immich-derived \
    /home/admin/homeassistant \
    /home/admin/expense-app \
    /home/admin/landingpage \
    /home/admin/paperless \
    /home/admin/vaultwarden \
    --exclude /home/admin/vaultwarden/data \
    --exclude /home/admin/homeassistant/config \
    --exclude /mnt/immich-library/restic-server2-archiv \
    --exclude-caches \
    --tag automated
BACKUP_EXIT=$?
set -e
# Exit code 3 = some source files could not be read (e.g. lost+found), not fatal
if [ "$BACKUP_EXIT" -ne 0 ] && [ "$BACKUP_EXIT" -ne 3 ]; then
    log "restic backup failed with exit code $BACKUP_EXIT"
    exit "$BACKUP_EXIT"
fi
if [ "$BACKUP_EXIT" -eq 3 ]; then
    log "Warning: some source files could not be read (exit 3), continuing"
fi

log "Applying retention policy"
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune

log "Checking repository integrity"
restic check

log "Backup finished successfully"
