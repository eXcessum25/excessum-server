# CLAUDE.md

Guidance for AI assistants (Claude Code, Hermes) working in this repository.
Last audited against the running host: 2026-11-08.

## Project Overview

Docker Compose infrastructure for a single Ubuntu home server (`excessum`, LAN IP in `docker/.env`).
Main use: Jellyfin media + *arr automation. Also Immich (photos).
Home Assistant, Zigbee2MQTT and Mosquitto are back ON (2026-11-21, fresh HA config; the old one is in
`docker/config/homeassistant.old-2026-11-21`). Frigate is still OFF: its compose file is kept but not listed in
`run.sh`/`stop.sh`. To re-enable, add `-f docker-compose.frigate.yml` to both scripts.

Privacy-sensitive download services route through ProtonVPN (WireGuard, port forwarding) via Gluetun. LAN-facing services use
host networking so they stay reachable when the VPN is down.

## Commands

**Start / update all services** (pulls images, then `up -d --remove-orphans`):
```bash
./run.sh
```
**Stop all services:** `./stop.sh`

**Status** (always pass the same env files and -f list as `run.sh`):
```bash
cd docker && docker compose --env-file .env --env-file .env.secrets \
  -f docker-compose.vpn.yml -f docker-compose.downloads.yml \
  -f docker-compose.mediaserver.yml -f docker-compose.admin.yml -f docker-compose.immich.yml \
  -f docker-compose.caddy.yml ps
```
If you add a compose file, update BOTH `run.sh` and `stop.sh`.

**Bootstrap a fresh Ubuntu server** (as root, in order):
`ubuntu-bootstrap/` 00-ubuntu, 01-ufw, 02-storage, 03-docker, 04-restic, 05-tailscale, 10-ssh-hardening (last).

**Hermes access layer** (after 03-docker and after this repo is cloned to its final path):
`ubuntu-bootstrap/hermes/install.sh`, as root. Sets up the `hermes` system user, its filesystem
ACLs, filtered Docker proxy and sudoers rules. See `ubuntu-bootstrap/hermes/README.md` for the
model, what it deliberately does NOT cover (installing `hermes-agent` itself and its gateway
service), and known gaps. Re-run `01-acls.sh` in that directory after the stack has been up a
while, to catch secrets newly created by services since the last run.

**Remote access (Herdr)**: `ubuntu-bootstrap/herdr/install.sh`, as root, after this repo is cloned to its final
path. Installs [herdr-core](https://herdr.dev) (`hc`) for alan as a systemd `--user` service (plus login
lingering, so it's up right after a reboot with nobody logged in) -- a persistent terminal/agent server that
a Herdr phone or desktop app reaches over plain SSH. See `ubuntu-bootstrap/herdr/README.md` for what it does
NOT cover (pairing a specific app, Tailscale -- deferred for now, LAN-only).

**TV session: retired (2026-11-21).** The Plasma Bigscreen LXD container `tv` was replaced by a separate TV box (a laptop).
The container, LXD snap, its ufw/nftables rules, `tv-udev-forward`, the power-key drop-in and `/home/alan/tv-home` were
removed from the host. `ubuntu-bootstrap/tv/` is kept for reference only; don't run it unless Alan wants the container back.

## Compose files

| File | Contents |
|------|----------|
| `docker-compose.vpn.yml` | `vpn` bridge network + Gluetun (ProtonVPN WireGuard, port forwarding) |
| `docker-compose.downloads.yml` | qBittorrent, Sonarr, Radarr, Prowlarr, Recyclarr, Unpackerr, seedboxapi (MAM IP updater) (all via Gluetun); Bindery (ebooks/audiobooks, `vpn` network, manual-only, see `projects/books-stack/README.md`); qbit-force-seed (host net) |
| `docker-compose.mediaserver.yml` | Jellyfin, Jellyseerr (host net); Tuliprox (via Gluetun) |
| `docker-compose.ha.yml` | Home Assistant (host), Zigbee2MQTT, Mosquitto |
| `docker-compose.admin.yml` | Filebrowser (active). Portainer, Netdata, Dozzle, ntfy, Healthchecks, hc-heartbeat are commented out |
| `docker-compose.immich.yml` | Immich server, machine-learning, Redis (valkey), Postgres |
| `docker-compose.frigate.yml` | OFF: Frigate NVR (host net) |
| `docker-compose.caddy.yml` | Caddy reverse proxy with Tailscale HTTPS certs |

Plex, Overseerr, Tautulli and Emby have been removed (replaced by Jellyfin/Jellyseerr).

## Network design

- **Via Gluetun** (`network_mode: "service:gluetun"`): qBittorrent, Sonarr, Radarr, Prowlarr,
  Recyclarr, Unpackerr, seedboxapi, Tuliprox. Their ports are published on the `gluetun` service.
  Gluetun has a healthcheck and a firewall kill-switch.
- **Known failure mode:** when Gluetun restarts/recreates, containers sharing its namespace lose
  networking and must be **recreated** by compose, not just restarted (`docker restart` fails with "No such container"). (`depends_on: service_healthy` only helps at startup.)
- VPN is **ProtonVPN** over WireGuard with NAT-PMP port forwarding, Netherlands (Nord replaced 2026-12-06); `LAN_SUBNETS` must NOT include 10.0.0.0/8 (it swallows Proton's gateway 10.2.0.1). Details, key retrieval, port script and MAM IP caveats in `projects/books-stack/README.md`. `excessum-vpn-watch` (15 min) alerts on a VPN outage or lost connectability.
- **Host network:** Jellyfin, Jellyseerr, Caddy, qbit-force-seed.
- VPN trouble is caught by Hermes' daily health check (`projects/health-check/health_check.py`, 07:30, Telegram), not by Healthchecks/ntfy (removed).
- Jellyfin: VAAPI hardware transcoding on, Trakt plugin removed, UDP 7359 open for client discovery. Subtitles are embedded in releases (no Bazarr).
- Quality profiles: Radarr has only "HD Bluray + WEB", Sonarr only "WEB-1080p" (both Recyclarr-managed). "Any" and other defaults were deliberately deleted so nothing can be added on the wrong profile -- do not recreate them.

## Storage

```
/                      ubuntu-vg LV, ~231G  (Docker, this repo + app configs)
/srv/storage/disks/das1, das2   physical data disks (~13T each)
/srv/storage/media     mergerfs pool of das1+das2 (movies, tv, tv-uk, personal, backups, roms)
/srv/storage/downloads dedicated disk (qBittorrent)
/srv/storage/cctv      dedicated disk (Frigate)
/srv/storage/adult     5 TB USB disk, LUKS-encrypted, NOT in mergerfs or backups, alan-only (0700)
```
`/srv/storage/adult` stays locked after a reboot until Alan runs `sudo adult unlock` (passphrase in his Google Password
Manager under `server-adult.invalid`). LAN-only Samba share `adult` for his Mac. Setup and rebuild: `ubuntu-bootstrap/adult-drive/README.md`.
Hermes has no access, by design -- don't add any.
App configs live in `docker/config/<service>` (git-ignored except `recyclarr.yml` and `recyclarr/includes/`).

## Configuration

| File | Contents | In git? |
|------|----------|---------|
| `docker/.env` | Paths, ports, TZ, VPN country, PUID/PGID, image versions | Yes |
| `docker/.env.secrets` | VPN credentials, DB passwords etc. | No (`.env.secrets.example` is the template) |

All services run as PUID:PGID 1000:1000 unless the image requires otherwise.

## Backups

`projects/restic-backup/` runs daily at 05:00 (`/etc/cron.d/restic-backup`) and snapshots this directory to
`/srv/storage/media/backups/server` (unencrypted restic repo, 7 daily / 4 weekly / 6 monthly).
**Limitations:** the repo is on the same mergerfs pool as the media (not offsite); the Immich DB and
Immich uploads are NOT covered by this job.

## Home network / router

Since 2026-12-21 the router is a GL.iNet Flint 2 on vanilla **OpenWrt 25.12** (PPPoE straight to the Openreach ONT;
EE hub kept only as a fallback). LAN 192.168.1.0/24, router 192.168.1.254, Wi-Fi `Battersea` (+ isolated `-Work`, `-IoT`, `-Guest` networks); the server's
.211/.139 are DHCP reservations on the router. Administer with `ssh flint` from alan (key-only, LAN-only).
Everything else -- backups, safe-change procedure, recovery, known MT6000 issues -- is in `projects/router/README.md`.
After changing the router, run `projects/router/export-config.sh` and commit the secret-free diff.

## Custom projects

- `projects/qbit-force-seed/` — polls qBittorrent and force-seeds completed torrents for N days (H&R rules).
- `projects/restic-backup/` — see above.
- `projects/router/` — OpenWrt router docs, daily config backup (04:45, `/etc/cron.d/router-backup`), secret-free config export.
- `projects/heating/` — Hive receiver + thermostat on Zigbee2MQTT. The receiver won't fire without the thermostat linked; the README has the re-setup procedure (re-pair + explicit bind, fixed 12 Dec 2026) and the incident history.

## Conventions

- **No `env_file:` in compose services.** Pass variables via explicit `environment:` blocks.
- **No hardcoded config in compose files.** Ports, paths, credentials come from `${VAR}` in `.env`/`.env.secrets`.
  Container-internal constants (e.g. `FIREWALL=on`) are fine.
- Prefer pinned image versions (see `TULIPROX_VERSION`); many images still use `:latest` — pin when touching them.
- Never commit `.env.secrets`, `*.key`, `*.crt`.

## Notes for Hermes (home server assistant)

- Hermes runs as user `hermes` with restricted access: Docker via a filtered proxy, logs via `hermes-docker-logs <name>`.
- Git needs `safe.directory` for this repo (ownership differs from the hermes user).
- Prefer read-only investigation first; propose changes to compose/.env as diffs for Alan to approve.
- Don't commit or run `./run.sh` without Alan's say-so.
