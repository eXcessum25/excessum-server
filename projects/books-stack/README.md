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

## VPN: ProtonVPN (WireGuard, port forwarding), Netherlands (changed 2026-12-06)

History of 2026-12-06: gluetun was on NordVPN/OpenVPN and its login started failing (`AUTH_FAILED` loop from ~01:58 UTC; cause never found, the service credentials were not compared). First fix was Nord over WireGuard (NordLynx). Then, because MAM showed qBittorrent as *Not Connectable* and **Nord has no port forwarding on any protocol**, the stack moved to **ProtonVPN Plus** (2-year plan, about GBP 48, renews about GBP 67/year; auto-renew should be off). Nord is paid until April 2028 and is no longer configured here (its key is gone from `.env.secrets`; reverting means `VPN_PROVIDER=nordvpn` and fetching a Nord key again).

**Current settings** (`docker/.env`, `docker-compose.vpn.yml`): `VPN_PROVIDER=protonvpn`, `VPN_TYPE=wireguard`, `VPN_COUNTRIES=Netherlands`, `VPN_PORT_FORWARDING=on`, `PORT_FORWARD_ONLY=on` (only Proton's P2P servers), `WIREGUARD_PRIVATE_KEY` from `.env.secrets`, `LAN_SUBNETS=192.168.0.0/16`, `HEALTH_TARGET_ADDRESSES=1.1.1.1:443,8.8.8.8:443`.

### Getting the Proton key
account.protonvpn.com > Downloads > WireGuard configuration. Options used: **NAT-PMP (port forwarding) ON**, moderate NAT OFF (Proton says it cannot be combined with port forwarding), NetShield OFF (gluetun uses its own DoT resolver, so NetShield would do nothing, and ad lists could block tracker hostnames), VPN Accelerator off (on for the first attempt, off for the second; neither was the cause of the failure below). Pick a Dutch server with the P2P double-arrow icon. Only the `PrivateKey` is used (gluetun picks its own server and uses Proton's standard `10.2.0.2/32`); put it in `docker/.env.secrets` as `WIREGUARD_PRIVATE_KEY`. Never paste it into chat. (Nord needed an access token and a curl to its API for the same thing.)

### The 10.0.0.0/8 trap (cost ~2 h)
`LAN_SUBNETS` used to be `192.168.0.0/16,10.0.0.0/8`. gluetun turns that into `FIREWALL_OUTBOUND_SUBNETS` and routes those ranges via the LAN, **outside the tunnel**. Proton's NAT-PMP gateway is `10.2.0.1`, inside 10.0.0.0/8, so every request left from the container's `172.x` address and timed out on every server. Symptom: `ERROR [vpn] starting port forwarding service: ... read udp 172.19.0.2:...->10.2.0.1:5351: i/o timeout`. The giveaway is the source address in that line: it must be `10.2.0.2`. After the fix the first try still timed out once at the "adding UDP port mapping" step and the retry ~30 s later got `port forwarded is 52662`; occasional first-try timeouts on that step look normal (others report Proton NAT-PMP flakiness).

### Port push into qBittorrent
Proton hands out a new random port at every (re)connect. `docker/gluetun-qbit-port.sh` (mounted into gluetun, run via `VPN_PORT_FORWARDING_UP_COMMAND=/bin/sh /scripts/gluetun-qbit-port.sh {{PORTS}}`) POSTs `listen_port` to qBittorrent's WebUI at `127.0.0.1:8085` (same network namespace). It retries every 5 s for 5 min because qBittorrent starts after gluetun (tested against a late-starting local server; in production it worked on attempt 1). It needs no password because qBittorrent's **"Bypass authentication for clients on localhost"** is on (`bypass_local_auth`, set through the API; it also lets the other containers in gluetun's namespace call qBittorrent unauthenticated, though they already hold the login). If it ever stops working, check that setting first. Verified 2026-12-06: gluetun log `port forwarded is 52662`, `qbit-port: qBittorrent listen_port set to 52662 (attempt 1)`, qBittorrent `connection_status: connected`. MAM's connectability test must be given the **current** port (it changes on reconnect).

### Server choice and failover
gluetun picks a random server from the filtered pool at every VPN (re)start. OpenVPN had stuck on one server because its own `SIGUSR1 soft-restart` loop kept retrying and gluetun never re-picked (inference from logs). WireGuard has no such loop. A failed health check restarts the loop and re-picks; not yet seen to happen here. gluetun does **not** move servers when only port forwarding fails (feature request open upstream): fix by restarting gluetun.

### After ANY gluetun change: recreate everything behind it
Containers with `network_mode: service:gluetun` (qBittorrent, Prowlarr, Sonarr, Radarr, Recyclarr, Unpackerr, Tuliprox, seedboxapi) hold the old container id. After a gluetun *recreate* `docker restart` fails with `joining network namespace of container: No such container` (exit 128). Recreate with compose (Alan runs it; Hermes cannot create containers through the Docker proxy):
`docker compose --env-file .env --env-file .env.secrets -f docker-compose.vpn.yml -f docker-compose.downloads.yml -f docker-compose.mediaserver.yml up -d`
A plain `docker restart gluetun` keeps the container id, and then `docker restart` of the dependents is enough. Any compose `up` recreates seedboxapi, which will fail against MAM and restart-loop (about every 30 s) until its session matches the current IP: stop it (`docker stop seedboxapi`) until the sessions are fixed.

### MAM sessions after the IP / network changes
Two separate sessions, both in MAM Preferences > Security, created for the VPN IP (MAM shows the IP it sees in the seedboxapi log `Response:`):
1. **seedboxapi**: tick "Allow session to set dynamic seedbox IP", put it in `.env.secrets` as `MAM_ID`, delete `config/seedboxapi/MAM.cookies`, recreate with `up -d --no-deps seedboxapi` (needs a recreate; `docker start` keeps the old value).
2. **Prowlarr's MyAnonamouse indexer**: its own session (no dynamic tick), pasted into the indexer's settings in Prowlarr's web UI. Nothing updates this one when the IP changes, so it breaks at every IP change unless the session is ASN-locked (MAM's "Switch to ASN locked session" button; whether that is acceptable to MAM staff is unconfirmed).
Working state 2026-12-06: MAM sees `205.147.16.230`, Proton AG (AS208172); seedboxapi `Success:true`; Prowlarr's three indexer tests pass. seedboxapi followed same-network IP changes on Nord (AS25369) but failed with `Invalid session - IP mismatch` when the exit moved to another network (Hydra UK > Datacamp NL > NForce NL > Proton); it has not yet been seen to handle a Proton-to-Proton change. Never hand the cookie to any AI tool; do not enable `DEBUG` on seedboxapi.

### Prowlarr auto-suspends failing indexers
After the outage IPTorrents and TorrentLeech showed "enabled" but were blocked until 13:05 (Prowlarr disables indexers with repeated failures). Clear by running each indexer's test (`POST /api/v1/indexer/test` with the indexer's JSON) once the VPN is back.

### Not connectable vs connectable
Before Proton, qBittorrent was "firewalled" (MAM: Not Connectable, timeout). That does not violate any MAM rule we found and cost only some seeding and the unconnectable-to-unconnectable part of swarms; Proton forwarding fixed it.

### Monitoring
- `projects/health-check/health_check.py` (07:30, `excessum-health`): caught the Nord outage and was delivered, but ~5.5 h after it began.
- `projects/health-check/vpn_watch.py` (cron `excessum-vpn-watch`, every 15 min, silent when fine; wrapper `~/.hermes/scripts/vpn_watch.py`): alerts after two consecutive bad runs, repeats every 6 h, reports recovery, and covers: gluetun missing/unhealthy (with AUTH_FAILED count), containers behind gluetun not running, and **gluetun healthy but qBittorrent "firewalled"/"disconnected"** (port forwarding broken). It only reports; it cannot restart anything.
- Updating: weekly `./run.sh` is fine and recreates dependents correctly (it pulls images first; Tuliprox is version-pinned, the Jellyfin Desktop app is pinned on the laptop).

## Not done yet / loose ends

- `/srv/storage/media/books/Richard Osman/` still holds two test ebooks from before the Bindery reset (owned by another user; Hermes cannot open it).
- Whether Prowlarr/Bindery are on MAM's approved-tools list: check the API Documentation page when logged in.
