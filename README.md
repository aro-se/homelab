# homelab

My self-hosted setup at home: three small, quiet machines that hold my photos,
documents, passwords and notes, and run a few tools I built for myself.

The rules I try to follow:

- **No open ports on the router.** Everything that is reachable from outside goes
  through a Cloudflare Tunnel with Cloudflare Access in front; everything else is
  LAN- or Tailscale-only.
- **Every machine's data lives on the other machine too**, and a failed backup is
  noticed the same day, not a month later.
- **Data stays at home.** No cloud photo service, no cloud password manager, document
  tagging with a local LLM.

## Hardware

| Box | What it is | Role |
|---|---|---|
| **server1** | Lenovo ThinkCentre M920q, i5-9500T, 32 GB RAM, NVMe + SATA SSD + 2 TB USB SSD | main services |
| **server2** | Lenovo ThinkCentre M920q, i5-9500T, 16 GB RAM, NVMe + 1 TB HDD + 4 TB USB HDD | notes sync, file shares, backup target |
| **pi** | Raspberry Pi 4 (2 GB) | DNS |
| desktop | Windows PC with an RTX 5080 | local LLM on demand |

Both servers sit on 2.5 GbE (USB adapters, RTL8156) behind a 2.5 GbE switch —
measured 2.36 Gbit/s between them with `iperf3`.

## What runs where

```mermaid
flowchart LR
    internet((Internet)) -->|Cloudflare Tunnel + Access| cf[cloudflared]
    phone[iPhone / laptop] -->|Tailscale| ts{{tailnet}}

    subgraph server1
        cf --> landing[Landing page]
        cf --> expense[Expense tracker]
        cf --> paperless[Paperless-ngx]
        immich[Immich]
        vault[Vaultwarden]
        ha[Home Assistant]
    end

    subgraph server2
        anytype[Anytype sync node]
        smb[Samba shares]
    end

    subgraph pi
        dns[Pi-hole + Unbound]
    end

    ts --> vault
    ts --> anytype
    paperless -. batch runs .-> ollama[Ollama on desktop GPU]
```

| Service | Box | Reached via |
|---|---|---|
| [Immich](https://immich.app) – photo library | server1 | LAN, Tailscale |
| [Paperless-ngx](https://docs.paperless-ngx.com) – document archive | server1 | Cloudflare Tunnel + Access |
| [Vaultwarden](https://github.com/dani-garcia/vaultwarden) – password manager | server1 | Tailscale only (HTTPS via `tailscale serve`) |
| [Home Assistant](https://www.home-assistant.io) | server1 | LAN |
| [Expense tracker](https://github.com/aro-se/expense-tracker) (own) | server1 | Cloudflare Tunnel + Access |
| [Landing page](https://github.com/aro-se/landingpage) (own) | server1 | Cloudflare Tunnel, public |
| [Anytype](https://anytype.io) self-hosted sync | server2 | Tailscale only |
| Samba file shares | server2 | LAN |
| [Pi-hole](https://pi-hole.net) + [Unbound](https://nlnetlabs.nl/projects/unbound/) | pi | LAN |
| [paperless-ai](https://github.com/aro-se/paperless-ai) + Ollama (own setup) | server1 + desktop | on demand |

**Why two remote-access paths?** They solve different problems. The Cloudflare Tunnel
is for ordinary HTTPS web apps and puts a login in front of them. Tailscale is for
everything the tunnel structurally can't carry: Anytype's sync is plain TCP/QUIC on
several ports, and native apps like the Bitwarden client can't get past a browser-based
Access login.

## Backups

All backups use [restic](https://restic.net) (encrypted, deduplicated) and run from cron.

| Script | Runs on | What | Where to | When |
|---|---|---|---|---|
| [`backup.sh`](backup/backup.sh) | server1 | Immich, Paperless, Vaultwarden, Home Assistant, own apps | server2, 4 TB disk | daily 03:00 |
| [`backup-anytype.sh`](backup/backup-anytype.sh) | server2 | Anytype (MongoDB dump + object storage) | server1 | daily 04:00 |
| [`backup-archiv.sh`](backup/backup-archiv.sh) | server2 | file archive + Samba share | server1, 2 TB SSD | daily 05:00 |

Details worth copying:

- **Databases are dumped, not copied.** Postgres via `pg_dumpall`, MongoDB via
  `mongodump`. SQLite (Vaultwarden) is copied while the container is stopped for about
  a second, with a trap that guarantees it comes back up even if the copy fails.
- **Volumes that are root-only on the host are tarred from inside the container**
  instead of fighting host permissions (see lessons learned on why ACLs didn't hold).
- **Every source and target disk is checked with `mountpoint -q` first.** A missing
  USB disk would otherwise look like "everything was deleted" to the source side, or
  silently create a fresh, empty repo on the system disk on the target side.
- **Healthchecks.io dead man's switch** – each script pings `/start`, then success or
  `/<exit-code>` with the last log lines. If a ping never arrives (box off, cron dead),
  Healthchecks alerts on its own. Alerts go to Telegram.
- **restic exit code 3 is tolerated explicitly.** It means "some files could not be
  read" (e.g. `lost+found`) and is not a failure, but under `set -e` it silently kills
  the script before `forget`, `prune` and `check` run.
- Retention: 7 daily, 4 weekly, 6 monthly. Every run ends with `restic check`.

What's still missing for a proper 3-2-1: an **off-site copy**. Both servers are in the
same flat.

## Monitoring

- [Netdata](https://www.netdata.cloud) on every box, local dashboards only — no Netdata
  Cloud, by choice.
- Backup alerting through Healthchecks.io → Telegram (see above).

## Lessons learned

The most useful part of this repo is probably [docs/lessons-learned.md](docs/lessons-learned.md):
the things that cost me an evening each, from a silent 30-day backup outage to a hard
disk that was secretly SMR.
