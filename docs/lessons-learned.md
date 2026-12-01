# Lessons learned

Things that each cost me an evening or more. Roughly in order of how much they hurt.

## A backup that fails loudly into a log file is a silent backup

A 5-second power dip knocked the 4 TB USB disk off server2. The disk came back
immediately under a new device name, but systemd had already unmounted it, and because
the drop happened mid-write the ext4 journal was aborted. From that night on the backup
script did exactly the right thing — it checked the mount, wrote
`FATAL: /mnt/archive is not mounted - aborting` and exited. Into a log file nobody
reads. **30 days without backups** before I noticed during a routine check.

Fix: a dead man's switch (Healthchecks.io) with alerts to Telegram. The script pings
on start, on success and on failure, and Healthchecks alerts on its own if the ping
never comes. The disk needed one `e2fsck` (journal replay, two free-block counters
corrected) and was fine.

Bonus lesson: the USB enclosure has its own power supply, the mini PC rode through the
dip on its own. A UPS for both is on the list.

## restic exits with 3 when it couldn't read a file — and `set -e` kills your script

`restic backup` returns **3** ("some source files could not be read") for something
as harmless as a root-owned `lost+found`. Under `set -euo pipefail` the script died
right after the backup step, so `forget --prune` and `check` never ran — and the log
looked like a truncated success. Wrap the call in `set +e` / `set -e`, capture the exit
code, and treat only codes other than 0 and 3 as fatal.

## A "fast" disk that was secretly SMR

File copies to a Samba share on server2 topped out at ~260 Mbit/s on a 2.5 GbE link.
I ruled out, in order: the USB NIC and driver (`iperf3`: 2.36 Gbit/s), SMB signing,
Samba's `strict sync`. A small-block test found it:

```bash
dd if=/dev/zero of=test bs=4k count=2000 oflag=dsync   # ~1.3 MB/s
```

Large sequential writes ran at ~117 MB/s, synced small writes at 1.3 MB/s — the
signature of shingled (SMR) recording, which is exactly the pattern SMB generates. The
manufacturer's own documentation was inconsistent about whether that model is SMR.
**Test the workload, not the spec sheet**, and buy disks whose CMR status is confirmed
(e.g. WD Red *Plus*, not plain WD Red).

## Host-side ACLs don't survive an app that `chmod`s its own files

To let the backup user read Home Assistant's root-owned `.storage/`, I set an ACL plus a
default ACL. It worked — until HA rewrote `.storage/auth` with mode `0600` on a token
refresh. A `chmod` on a file with ACLs maps the group bits onto the **ACL mask**, the
mask became `---`, and the backup user's entry turned `#effective:---`. The file dropped
out of the backup with nothing but a generic restic warning.

Fix: stop fighting permissions on the host and tar from inside the container, which
runs as root anyway:

```bash
docker exec homeassistant tar cf - -C /config . > homeassistant-config.tar
```

## Docker publishes ports past ufw

A container with `ports: - "2283:2283"` is reachable from anywhere ufw would have
blocked, because Docker writes its own iptables rules ahead of ufw's. Behind a router
without port forwards that's harmless, but don't count on ufw for Docker services —
bind to a specific address or don't publish the port at all and use an internal network.

## Paperless-ngx branding env vars only work once

`PAPERLESS_APP_TITLE` and `PAPERLESS_APP_LOGO` only seed the `ApplicationConfiguration`
database row when it is first created. On an instance that already went through first-run
setup, changing them does nothing. Update the row directly (or use the admin UI). The
logo path is relative to `MEDIA_ROOT`.

## Pi-hole v6: Teleporter misses settings, and the CLI export corrupts the zip

- `pihole api teleporter` (CLI) pipes the binary response through a bash command
  substitution, which drops NULL bytes — the exported zip is corrupt. Use the web UI.
- The Teleporter export does **not** include the reverse-DNS / conditional forwarding
  setting (`dns.revServers`). After a migration the dashboard showed bare IPs instead of
  hostnames. Set it with `pihole-FTL --config dns.revServers '[...]'`.
- Pi-hole's installer can't be automated over a non-interactive SSH session:
  `--unattended` doesn't skip its dialog screens.

## iOS 18 sees Samba shares as read-only

Correct server-side permissions, writable from Windows, read-only in the iPhone Files
app. Known regression with default Samba configs. Fix: `vfs objects = streams_xattr` in
`[global]` **and** the share section, restart `smbd` — and then disconnect and reconnect
the share on the phone, possibly more than once, because iOS caches the state.

## Ollama's firewall dialog has no right answer

Covered in detail in [paperless-ai](https://github.com/aro-se/paperless-ai#the-windows-firewall-trap-when-starting-ollama):
"Allow" opens the port to the whole LAN, "Cancel" creates block rules that beat every
allow rule. Create narrow rules before the first start so the dialog never appears.

## Version control isn't optional, even for a one-person project

I edited the landing page from a second session that worked from an outdated picture
of the project — it rebuilt part of the page and silently reverted a day of animation
work. Server-side backups existed, but they don't give you history or a diff. Every
self-written project is in git now.
