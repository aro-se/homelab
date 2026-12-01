# Backup scripts

The three restic scripts from the [main README](../README.md#backups), with host names,
users and a few personal paths replaced. They are meant to be read and adapted, not run
as they are.

Each script expects, outside the repo:

| File | Content |
|---|---|
| `~/.restic-env` (or `-anytype-env`, `-archiv-env`) | `RESTIC_REPOSITORY=sftp:user@host:/path` and `RESTIC_PASSWORD_FILE=...` |
| the password file | the repo password, `chmod 600` — and a copy in the password manager, or the backup is worthless |
| `~/.healthchecks-url` (or `-archiv`) | the Healthchecks.io ping URL, `chmod 600`. Optional: without it the script just doesn't report. |

The ping URL is kept out of the scripts on purpose: anyone who has it can send fake
"all good" pings.

Cron:

```cron
0 3 * * * /home/admin/backup.sh         >> /home/admin/backup.log 2>&1   # server1
0 4 * * * /home/admin/backup-anytype.sh >> /home/admin/backup-anytype.log 2>&1   # server2
0 5 * * * /home/admin/backup-archiv.sh  >> /home/admin/backup-archiv.log 2>&1    # server2
```
