#!/bin/bash
set -euo pipefail

set -a
source /home/admin/.restic-anytype-env
set +a

LOGFILE=/home/admin/backup-anytype.log
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# Healthchecks.io: /start beim Beginn, Erfolg oder /<exit-code> am Ende.
# Bleibt der Ping ganz aus (Box aus, cron tot), alarmiert Healthchecks selbst.
# Die URL liegt ausserhalb des Skripts, weil es in ein Git-Repo kopiert wird.
HC_URL=$(cat /home/admin/.healthchecks-url 2>/dev/null || true)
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
log "Starting Anytype backup"

log "Dumping Anytype MongoDB"
mkdir -p /home/admin/anytype/db-backups
docker exec anytype-mongo-1-1 mongodump --port 27001 --archive --gzip > /home/admin/anytype/db-backups/anytype-mongo.archive.gz

log "Running restic backup"
set +e
restic backup \
    /home/admin/anytype/db-backups \
    /home/admin/anytype/etc \
    /home/admin/anytype/storage \
    /home/admin/anytype/.env \
    /home/admin/anytype/docker-compose.yml \
    --exclude /home/admin/anytype/storage/mongo-1 \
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

log "Anytype backup finished successfully"
