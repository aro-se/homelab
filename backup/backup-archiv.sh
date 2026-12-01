#!/bin/bash
# Sichert das Archiv (4-TB-HDD) und die Ablage (Samba) von server2 auf die
# XS1000 an server1. Original und Kopie liegen so auf verschiedenen Boxen.
# SmartWare (alte WD-PC-Sicherungen, ~590 GB) ist bewusst ausgenommen.
set -euo pipefail

set -a
source /home/admin/.restic-archiv-env
set +a

LOGFILE=/home/admin/backup-archiv.log
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# Healthchecks.io: /start beim Beginn, Erfolg oder /<exit-code> am Ende.
# Bleibt der Ping ganz aus (Box aus, cron tot), alarmiert Healthchecks selbst.
# Die URL liegt ausserhalb des Skripts, weil es in ein Git-Repo kopiert wird.
HC_URL=$(cat /home/admin/.healthchecks-url-archiv 2>/dev/null || true)
hc() {
    [ -n "$HC_URL" ] || return 0
    curl -fsS -m 10 --retry 3 -o /dev/null --data-raw "${2:-}" "$HC_URL$1" || true
}
on_exit() {
    local rc=$?
    if [ "$rc" -eq 0 ]; then
        hc ""
    else
        log "FAILED with exit code $rc"
        hc "/$rc" "$(tail -n 15 "$LOGFILE" 2>/dev/null)"
    fi
}
trap on_exit EXIT
hc /start
log "Starting Archiv/Ablage backup"

# Eine fehlende Quellplatte wuerde restic als "alles geloescht" sichern,
# ein fehlendes Ziel als neues leeres Repo auf der Systemplatte von server1.
log "Verifying source and target disks are mounted"
for m in /mnt/archive /mnt/backup-hdd; do
    if ! mountpoint -q "$m"; then
        log "FATAL: $m is not mounted - aborting"
        exit 1
    fi
done
if ! ssh -o BatchMode=yes -o ConnectTimeout=10 backup@server1 \
        'mountpoint -q /mnt/immich-library'; then
    log "FATAL: /mnt/immich-library is not mounted on server1 - aborting"
    exit 1
fi

log "Running restic backup"
set +e
restic backup \
    /mnt/archive \
    /mnt/backup-hdd/share \
    --exclude /mnt/archive/shares/SmartWare \
    --exclude /mnt/archive/restic-repo \
    --exclude /mnt/archive/lost+found \
    --exclude-caches \
    --tag automated
BACKUP_EXIT=$?
set -e
# Exit code 3 = some source files could not be read, not fatal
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

log "Archiv/Ablage backup finished successfully"
