# CLAUDE.md

Guidance for AI assistants (Claude Code, Hermes) working in this repository.
Last audited against the running host: 2026-11-08.

## Project Overview

Docker Compose infrastructure for a single Ubuntu home server (`excessum`, LAN IP in `docker/.env`).
Main use: Jellyfin media + *arr automation. Also Immich (photos).
Home Assistant, Zigbee2MQTT, Mosquitto and Frigate are switched OFF (2026-11-10): their compose files are kept
but not listed in `run.sh`/`stop.sh`. To re-enable, add `-f docker-compose.ha.yml` / `-f docker-compose.frigate.yml` back
to both scripts (Frigate needs Mosquitto from the ha file).

Privacy-sensitive download services route through NordVPN via Gluetun. LAN-facing services use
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

**TV session (Plasma Bigscreen)**: runs in an unprivileged **LXD container `tv` (Arch Linux)**, not on the host.
Read `ubuntu-bootstrap/tv/plan.md` first. Setup is `ubuntu-bootstrap/tv/00-host.sh` (root: LXD snap, ufw rules for `lxdbr0`,
nftables table `inet tv_container`, host logind power-key drop-in), then `01-container.sh` (as alan). tv's home is the host dir
`/home/alan/tv-home` (idmapped mount). Re-running `01-ufw.sh` wipes the `lxdbr0` rules, so re-run `tv/00-host.sh` after it.
Container commands: `lxc exec tv -- ...`; update with `lxc exec tv -- pacman -Syu`. `tv/host-install-fallback/` is the unused
KDE neon host-install alternative. Bluetooth input devices (mouse/gamepad) and HDMI audio each hit real container-specific
bugs to get working -- read `tv/bluetooth.md` and `tv/audio.md` before touching either again. BT input hotplug is the
host service `tv-udev-forward` (replays the host's udev events inside the container); the KWin script
`tv-controller-handback` lets the controller drive the home screen while Steam/Jellyfin hold it. Container memory limit is
6 GiB (`CT_MEMORY` in `tv/lib.sh`).

## Compose files

| File | Contents |
|------|----------|
| `docker-compose.vpn.yml` | `vpn` bridge network + Gluetun (NordVPN, currently OpenVPN) |
| `docker-compose.downloads.yml` | qBittorrent, Sonarr, Radarr, Prowlarr, Recyclarr, Unpackerr (all via Gluetun); qbit-force-seed (host net) |
| `docker-compose.mediaserver.yml` | Jellyfin, Jellyseerr (host net); Tuliprox (via Gluetun) |
| `docker-compose.ha.yml` | OFF: Home Assistant (host), Zigbee2MQTT, Mosquitto |
| `docker-compose.admin.yml` | Filebrowser (active). Portainer, Netdata, Dozzle, ntfy, Healthchecks, hc-heartbeat are commented out |
| `docker-compose.immich.yml` | Immich server, machine-learning, Redis (valkey), Postgres |
| `docker-compose.frigate.yml` | OFF: Frigate NVR (host net) |
| `docker-compose.caddy.yml` | Caddy reverse proxy with Tailscale HTTPS certs |

Plex, Overseerr, Tautulli and Emby have been removed (replaced by Jellyfin/Jellyseerr).

## Network design

- **Via Gluetun** (`network_mode: "service:gluetun"`): qBittorrent, Sonarr, Radarr, Prowlarr,
  Recyclarr, Unpackerr, Tuliprox. Their ports are published on the `gluetun` service.
  Gluetun has a healthcheck and a firewall kill-switch.
- **Known failure mode:** when Gluetun restarts/recreates, containers sharing its namespace lose
  networking and must be restarted too. (`depends_on: service_healthy` only helps at startup.)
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
```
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

## Custom projects

- `projects/qbit-force-seed/` — polls qBittorrent and force-seeds completed torrents for N days (H&R rules).
- `projects/restic-backup/` — see above.

## Conventions

- **No `env_file:` in compose services.** Pass variables via explicit `environment:` blocks.
- **No hardcoded config in compose files.** Ports, paths, credentials come from `${VAR}` in `.env`/`.env.secrets`.
  Container-internal constants (e.g. `FIREWALL=on`) are fine.
- Prefer pinned image versions (see `TULIPROX_VERSION`); many images still use `:latest` — pin when touching them.
- Never commit `.env.secrets`, `*.key`, `*.crt`.

## Notes for Hermes (home server assistant)

- Hermes runs as user `hermes` with restricted access: Docker via a filtered proxy, logs via `hermes-docker-logs <name>`.
  Exception: hermes is in group `lxd` and has full, unrestricted `lxc` access (Alan's explicit call, 2026-11-12) --
  root-equivalent, and not scoped to just `tv`. `hermes-tv {status|logs|restart}` (sudoers-based, narrower) still
  exists from an earlier attempt but is now redundant.
- Git needs `safe.directory` for this repo (ownership differs from the hermes user).
- Prefer read-only investigation first; propose changes to compose/.env as diffs for Alan to approve.
- Don't commit or run `./run.sh` without Alan's say-so.
