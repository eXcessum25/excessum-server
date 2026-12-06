# Books stack: Bindery + MyAnonamouse (MAM)

Set up 2026-12-01 .. 2026-12-05. Ebooks and audiobooks, searched **manually only**, from one private tracker (MAM).

## Pieces

| Piece | Where | Notes |
|-------|-------|-------|
| Bindery (Go, Readarr replacement) | `docker-compose.downloads.yml`, `127.0.0.1:8787` | On the `vpn` network, **not** inside gluetun. Reaches Prowlarr at `http://gluetun:9696`, qBittorrent at `gluetun:8085`. Config in `docker/config/bindery` (gitignored). |
| Prowlarr | inside gluetun | Holds the MAM indexer. Indexer is tagged `mam-only`; Sonarr/Radarr have no such tag, so they never get it (MAM has no TV/movie categories anyway). |
| qBittorrent | inside gluetun | Categories `books` and `audiobooks`. |
| seedboxapi | `docker-compose.downloads.yml`, inside gluetun | Tells MAM the VPN's current IP (see below). Needs `MAM_ID` in `docker/.env.secrets`. |
| Library | `/srv/storage/media/books` (mounted as `/books`) | Ebooks and audiobooks share one tree on purpose (Storyteller pairs an EPUB and an audiobook found in the same folder). |

## MAM rules that shape this setup (read the site rules, they change)

- **Rule 1.7 (updated 2026-11-26): no automation of site functions except what the API documentation lists or staff approve.** That page is login-only, so whether Prowlarr/Bindery are approved is **unconfirmed**. Hence Bindery is manual-only (below). Never turn automatic searching/grabbing on without Alan's say-so.
- **Never hand the `mam_id` cookie to any AI tool** (it is named in rule 1.7). Alan pastes it into Prowlarr's web UI and `.env.secrets` himself. Hermes never opens `config/seedboxapi/MAM.cookies`.
- One account for life. Seed each torrent 72 h within 30 days; keep a global ratio of 1.0. Unsatisfied-torrent limit is 20 for new members.
- Browsing the site from home is fine; the VPN only has to be registered (below). No Tor, no per-connection-changing VPN IPs.

## The IP problem and seedboxapi

MAM ties a session (`mam_id`) to one IP. We browse from home but download through gluetun/NordVPN, so MAM must learn the VPN's IP, and gluetun can change it on reconnect.

`seedboxapi` (image `myanonamouse/seedboxapi`, ~100-line shell script, read it first) runs in gluetun's network and every `interval` minutes (1) asks `ip4.me` for its IP. Only when it changes does it call MAM's `dynamicSeedbox.php`. The cookie it is given rotates on every call, so `MAM_ID` is only the bootstrap value; the live one is in `docker/config/seedboxapi/MAM.cookies`.

**One-time setup (Alan, in the MAM web UI):**
1. Find the IP MAM sees for gluetun. Do not trust gluetun's own log line: MAM saw `.85` where gluetun logged `.86` (same ASN), which gave `Invalid session - IP mismatch`. The reliable way is to run the one-off request from gluetun's network (`docker run --rm --network container:gluetun curlimages/curl -s https://t.myanonamouse.net/json/dynamicSeedbox.php -b "mam_id=..."` prints MAM's JSON, which contains the IP). Hermes cannot do this itself: the Docker proxy returns Forbidden for `docker run`.
2. MAM > Preferences > Security: create a session for that IP and tick "Allow session to set dynamic seedbox IP". Copy the `mam_id`.
3. Put `MAM_ID=...` in `docker/.env.secrets`.
4. Start only the new container, leaving gluetun (and its IP) alone, from `docker/`:
   `docker compose --env-file .env --env-file .env.secrets -f docker-compose.vpn.yml -f docker-compose.downloads.yml up -d --no-deps seedboxapi`
5. `docker logs seedboxapi` should say `New session created.` then `Response: {"Success":true,...}`, then `No IP change detected` every minute.

Changing `MAM_ID` needs the container **recreated** (same command; `docker start` keeps the old value). Delete `config/seedboxapi/MAM.cookies` first if a failed run left one. If the container shows only `mam_id passed on command line is invalid`, run the one-off request above to see MAM's real error text (the script throws the reply away).

Do **not** set `DEBUG` on the container: it enables `set -x` and prints the cookie into the logs.

**Prowlarr's MAM indexer needs its own, separate session** (MAM: one cookie per tool; sharing one invalidates both). Prowlarr is also behind gluetun, so create that session for the same VPN IP, without the dynamic-seedbox tick. Open question: whether that second session survives a VPN IP change. If Prowlarr's MAM test starts failing weeks later, look there; the morning health check does not cover it.

## Bindery settings (done via `PUT /api/v1/setting/<key>`, API key = `BINDERY_API_KEY` in Hermes' env)

| Setting | Value | Why |
|---------|-------|-----|
| `autoGrab.enabled` | `false` | Everything manual. With it off, scheduled/monitor searches are skipped and a `search` action is refused; interactive search (`GET /indexer/search?q=`) still works. |
| `search.interval` | `168h` | The maximum; cannot be set to "off". |
| `metadata.primary_provider` | `hardcover` | Open Library gave duplicates, box sets and no series. Needs `hardcover.api_token` (free hardcover.app account; `HARDCOVER_API_TOKEN` is kept in Hermes' private env; tokens may expire). |
| `hardcover.enhanced_series_enabled` | `true` | Series linking (Thursday Murder Club etc.). |
| `default.media_type` | `both` | Ebook and audiobook per book. |
| `library.defaultRootFolderId` / `...AudiobookRootFolderId` | `1` / `1` | Both formats under `/books`. |
| `author.default_quality_profile_id` | `1` ("Any") | Accepts either format. |
| `author.default_monitor_mode` / `..._new_items` | `all` / `all` | Add dialog is search-and-click. Junk (quiz books, placeholders) can be unmonitored afterwards; harmless with auto-grab off. |
| Download client (qBittorrent) | categories `books` + `audiobooks`, both enabled | Created `audiobooks` in qBittorrent too. |
| Indexers | **only MyAnonamouse enabled** | IPTorrents/TorrentLeech imported earlier were *disabled* in place (not deleted); a re-sync did not re-enable them. A "Sync from Prowlarr" imports new indexers, so re-check afterwards. |

Authors are added from Hardcover ids (`hc:<slug>`). To reset Bindery to blank while keeping settings: `DELETE /author/<id>?deleteFiles=false` per author, then delete leftover series, queue (`POST /queue/bulk-delete` with `removeFromClient:false`) and history (`DELETE /history/<id>`).

## Searching and grabbing by hand

Search: `GET /api/v1/indexer/search?q=<author title>`. MAM labels releases by format in the title (`[ENG / EPUB]`, `[ENG / M4B]`), and `[VIP]` ones are believed to cost bonus points. Ebooks are a few MB; audiobooks 300-700 MB, each owing 72 h of seeding, so build ratio before grabbing many audiobooks.

## Monitoring

`projects/health-check/health_check.py` (`check_mam`) reads the seedboxapi log via `hermes-docker-logs` each morning: heartbeat within 5 min, no error lines, every "New IP detected" followed by a success, at most 3 IP changes in 24 h. It reports which IP MAM currently sees. It does not read the cookie.

## Storyteller (readaloud: ebook + audiobook sync)

Container `storyteller` in `docker-compose.mediaserver.yml`, `http://192.168.1.211:8001`, data in `config/storyteller` (gitignored, includes the auth secret file). Memory capped at 4 GB / 2 CPUs. Uses `PUID`/`PGID` env vars: its entrypoint **refuses** a compose `user:` and restart-loops. The Bindery library is mounted **read-write** at `/library`. A read-only trial failed at the last step: alignment of The Dry completed (all 43 tracks transcribed on the gaming PC in ~12 min), then Storyteller tried to copy `The Dry (readaloud).epub` into the book's folder and got `EROFS`. In "reference" import mode it writes beside the source files. It also writes metadata edits made in its UI into the files. (Alternative if that causes trouble: import mode `copy`, so it works from its own copies under `config/storyteller/assets`; the root disk is only ~120 GB free and a book costs ~1 GB there.) Each book must sit in its own folder; Bindery's `Author/Title (Year)/` layout pairs an `.epub` and an audiobook automatically.

Settings are **declarative**: `docker/storyteller.config.json` (tracked) is mounted read-only and loaded via `STORYTELLER_CONFIG`. It sets the `/library` watch rule (import mode "reference", i.e. files are read in place), the `whisper-server` transcription engine and `http://192.168.1.207:8080` (the gaming PC; see `projects/gaming-pc/README.md`, whisper.cpp section). Storyteller says settings in that file override the database and cannot be changed in its UI, so edit the file and recreate the container instead. This was chosen because the web UI's import-rule folder picker did not list the mounted `/library`, only the container's standard Linux folders. Alignment takes roughly 1-4 h per book; the finished readaloud EPUB is about 300 MB.

Status: container running, admin account created. Verified 2026-12-05 with The Dry (a ~10 h audiobook, 43 tracks): the `/library` watch rule imports the epub + audiobook as one book; all 43 tracks transcribed on the PC GPU in ~12 min; the epub-vs-transcript matching on the server (2 CPUs) then took ~2 min; the finished `The Dry (readaloud).epub` was written into the book's folder (needs the rw mount). If the matching step fails, use "Reprocess using cached files" / restart from sync, which keeps the transcripts (a plain "Create readaloud" after a failure only rescans). Bindery's library scan afterwards reports the readaloud epub as 1 unmatched file and leaves the book's ebook + audiobook records alone. Harmless, but the unmatched count will show it.
Still to confirm: playback in the Storyteller Android app (server URL `http://192.168.1.211:8001`, LAN only) and the alignment quality. The log warned "Could not find chapter #49 in the transcription" (likely front/back matter).

## VPN: WireGuard (NordLynx), Netherlands (changed 2026-12-06)

Gluetun was on OpenVPN to NordVPN and stopped logging in (`AUTH_FAILED` loop from ~01:58 UTC; cause unknown, the service credentials were not checked). It now uses **WireGuard**: `VPN_TYPE=wireguard` and `VPN_COUNTRIES=Netherlands` in `docker/.env`, `WIREGUARD_PRIVATE_KEY` in `docker/.env.secrets`. The OpenVPN variables are still in the compose file, so reverting is `VPN_TYPE=openvpn`.

- **Getting the key:** Nord has no page for it. In Nord Account > NordVPN > Advanced settings > Get access token (needs an emailed code), generate a token (30-day temporary is fine; the key does not expire with it), then `curl -s -u 'token:<TOKEN>' https://api.nordvpn.com/v1/users/services/credentials`; the key is `nordlynx_private_key`. Alternatively download a WireGuard `.conf` from Nord's manual-configuration page and take `PrivateKey` from `[Interface]`. Never paste the key into chat.
- **Server choice:** gluetun picks a random server from the `SERVER_COUNTRIES` pool at each VPN (re)start. OpenVPN stuck on one server because its own `SIGUSR1 soft-restart` loop retried forever and gluetun never got to re-pick (inference from the logs). WireGuard has no such inner loop; a failed health check restarts the VPN loop and re-picks (not yet seen to happen here). `HEALTH_TARGET_ADDRESSES` uses IPs so a DNS blip does not restart the tunnel.
- **No port forwarding on Nord** (either protocol): qBittorrent shows "firewalled" and only makes outgoing connections. That is acceptable for MAM. The listen port (50123, any 40000-60000 per MAM) is therefore cosmetic.
- **After ANY gluetun recreate, recreate everything behind it.** Containers with `network_mode: service:gluetun` (qBittorrent, Prowlarr, Sonarr, Radarr, Recyclarr, Unpackerr, Tuliprox, seedboxapi) keep a reference to the old container id; `docker restart` then fails with `joining network namespace of container: No such container` (exit 128). Fix: recreate them with compose, e.g. `docker compose --env-file .env --env-file .env.secrets -f docker-compose.vpn.yml -f docker-compose.downloads.yml -f docker-compose.mediaserver.yml up -d`. Hermes cannot do this (the Docker proxy refuses container creation), so Alan runs it.
- **MAM and a changed exit network:** seedboxapi updated MAM fine for same-network IP changes, but after the move from a UK Hydra IP (AS25369) to a Dutch Datacamp IP (AS212238) it got `Invalid session - IP mismatch`. Recreate the sessions for the new IP: one for seedboxapi (tick "Allow session to set dynamic seedbox IP", put in `.env.secrets` as `MAM_ID`, delete `config/seedboxapi/MAM.cookies`, recreate the container with `--no-deps`) and a separate one in Prowlarr's MyAnonamouse indexer (no dynamic tick). Theory, unconfirmed: MAM accepts dynamic updates only within the same network (ASN); MAM's "ASN locked session" option may then avoid repeats, and MAM staff can say which they prefer.
- **Prowlarr auto-suspends failing indexers** (here IPTorrents and TorrentLeech, until 13:05) after an outage. They show "enabled" but are blocked. Clear by running each indexer's test (`POST /api/v1/indexer/test` with the indexer's JSON) once the VPN is back.

### Monitoring
- `projects/health-check/health_check.py` (07:30 daily, `excessum-health`) did catch this outage (gluetun unhealthy, AUTH_FAILED, no MAM heartbeat, indexers disabled) and delivered it, but only ~5.5 h after it began.
- `projects/health-check/vpn_watch.py` (cron `excessum-vpn-watch`, every 15 min, silent when fine, wrapper `~/.hermes/scripts/vpn_watch.py`) alerts when gluetun is down/unhealthy or any container behind it is not running on two consecutive runs, repeats every 6 h, and says when it recovers. It cannot restart anything.

## Not done yet / loose ends

- `/srv/storage/media/books/Richard Osman/` still holds two test ebooks from before the Bindery reset (owned by another user; Hermes cannot open it).
- Whether Prowlarr/Bindery are on MAM's approved-tools list: check the API Documentation page when logged in.
