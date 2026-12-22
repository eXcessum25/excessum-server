# Router: GL.iNet Flint 2 (GL-MT6000) on vanilla OpenWrt

Replaced the EE Smart Hub on 2026-12-21. The EE hub is kept, unconfigured-for-change, as a fallback.

| | |
|---|---|
| Firmware | OpenWrt **25.12.7** (r33553), stock image from downloads.openwrt.org, `apk` package manager. 25.12 security support ends ~2027-02-28: plan the move to the next stable then. |
| WAN | Port marked WAN (2.5G, `eth1`) -> Openreach ONT. PPPoE `bthomehub@btbroadband.com` / `BT`, no VLAN, MTU 1492. Public IPv4 from EE, IPv6 /56 by DHCPv6-PD (LAN gets a /60 slice). |
| LAN | `br-lan` = lan1 (2.5G) + lan2-5 (1G). Router **192.168.1.254/24**, DHCP .64-.253, domain `lan`. |
| Radios | 2.4 GHz (auto ch, HE20) and 5 GHz (ch 36, HE80), country GB. Every SSID below is on both bands. |
| Reservations | .211 server Ethernet, .139 server Wi-Fi, .207 gaming PC `eXcessum`, .252 laptop `eXcessumTV`. DNS names `server` -> .211, `pc` -> .207, `tvbox` -> .252 (`tv` -> IoT .30.79, see below). |
| Watchdog | `watchcat`: reboots if 1.1.1.1 and 9.9.9.9 both unreachable for 20 min (see Known issues). |

## Networks (added 2026-12-21)

| Zone | SSID | Subnet | Security | Can reach | Reachable from |
|------|------|--------|----------|-----------|----------------|
| `lan` (trusted) | `Battersea` + all wired LAN ports | 192.168.1.0/24 | WPA2/WPA3 | everything | -- |
| `work` | `Battersea-Work` | 192.168.20.0/24 | WPA2/WPA3, client isolation | internet only | nothing |
| `iot` | `Battersea-IoT` | 192.168.30.0/24 | **WPA2 only** (old devices), client isolation | internet only | `lan` (one-way: replies allowed, IoT can't start connections) |
| `guest` | `Battersea-Guest` | 192.168.40.0/24 | WPA2/WPA3, client isolation, 2 h leases | internet only | nothing |
| `vpn` | `Battersea-VPN` | 192.168.50.0/24, **IPv4 only** | WPA2/WPA3, client isolation | internet **via Proton only** | nothing |

### Battersea-VPN (Proton WireGuard, added 2026-12-21)

- Tunnel: interface `proton` (WireGuard, Proton **NL#477**, 103.69.224.6:51820), own key/config
  `flint-battersea-vpn` in the Proton dashboard (NetShield 2 = ads/trackers/malware blocked, VPN Accelerator on,
  NAT-PMP off). Separate from Gluetun's key. MTU 1412 (PPPoE 1492 - WireGuard overhead), MSS clamping on zone `proton`.
- Only this subnet uses the tunnel: `route_allowed_ips=0`; netifd route `0.0.0.0/0 dev proton table 100` +
  rule `from 192.168.50.0/24 lookup 100` (prio 100). The router itself and every other network keep using EE.
- **Kill switch, two layers:** rule `from 192.168.50.0/24 unreachable` (prio 101) catches the subnet if table 100
  is empty (tunnel down); and firewall zone `vpn` forwards only to zone `proton`, never `wan`/`lan`.
  Tested 2026-12-21: tunnel down -> `Network unreachable`.
- DNS: clients get Proton's resolver 10.2.0.1 via DHCP option 6 (through the tunnel, NetShield applies); the router's
  dnsmasq is not reachable from `vpn`. No IPv6 on this network (no RA/DHCPv6), so no IPv6 leak path.
- `watchcat` section `proton`: restarts the tunnel if 10.2.0.1 stops answering for 5 min.
- **Changing server / renewing the key:** create a new Router config in the Proton dashboard, then update
  `network.proton.private_key`, `network.proton_peer.public_key/endpoint_host/endpoint_port` and `ifup proton`.
  If NL#477 is retired the network simply goes offline (by design) until this is done.
- Installing `kmod-wireguard` needs a netifd restart (`/etc/init.d/network restart`, ~10 s outage) before the
  `wireguard` proto works -- relevant after a sysupgrade that drops the package.

Each non-LAN network is a Wi-Fi-only bridge (`br-work`, `br-iot`, `br-guest`) with its own firewall zone:
input REJECT except DHCP (67/udp), DNS (53) and DHCPv6/ICMPv6 to the router; forward only to `wan`. Each gets
its own IPv6 /64 from the EE prefix. Wi-Fi passwords: router (LuCI -> Network -> Wireless) and Alan's Google
Password Manager (`wifi-<ssid>.invalid`). No mDNS/SSDP relaying between networks, so casting/discovery does not
cross from `lan` into `iot`; add avahi reflector or specific rules only when a concrete need comes up.
Home Assistant's Ring/Alexa integrations are cloud-based and need no path into `iot`.
Fixed IoT addresses (DHCP reservations, names resolve as `<name>` / `<name>.lan` via the router's dnsmasq):
`tv` = living-room TV, 192.168.30.79 (14:ea:63:59:d4:5b, announces itself as `Living-Room-TV`).
`bedroom-tv` = bedroom Samsung TV, 192.168.30.158 (4c:57:39:c9:cc:dd).
Wired VLANs (e.g. CCTV) will need `br-lan` converted to a VLAN-filtering bridge (bridge-vlan); the Wi-Fi-only
bridges above are unaffected by that.

`config/` holds the live UCI config with secrets replaced by `<secret>` (regenerate with `./export-config.sh`,
review the diff, commit). It is documentation and a rebuild reference, not something to copy back blindly.

## Access

- **SSH (Claude/automation):** from the server as alan: `ssh flint` (alias in `~/.ssh/config`, key
  `~/.ssh/id_ed25519_flint`, host key pinned in `~/.ssh/known_hosts_flint`). Key-only: password login is off.
  SSH and the web UI are reachable from the LAN only (WAN zone input = REJECT).
- **Web UI (Alan):** `https://192.168.1.254` (self-signed cert), user `root`, password in Alan's password manager.
- Config changes: prefer `uci` over hand-editing files; `uci changes` before `uci commit`.
  Anything that touches `network` or `firewall` can cut off access -- see "Safe changes" below.

## Backups

- `backup.sh` runs daily 04:45 (`/etc/cron.d/router-backup`) and saves `sysupgrade -k -b` archives to
  `/srv/storage/media/backups/router/config/` (90 days). They contain secrets: never put them in git.
  Restore: `scp` one to the router, `sysupgrade -r <file>`, reboot (or in LuCI: System -> Backup / Flash).
- `/srv/storage/media/backups/router/stock-4.8.4-emmc-2026-12-21/`: full eMMC image of the router as
  delivered (GL firmware 4.8.4), plus separate copies of each partition. The `factory` partition (Wi-Fi
  calibration + MACs) is irreplaceable; see the README in that folder.

## Internet-facing hardening (2026-12-22)

- WAN zone: input REJECT, forward DROP, no port forwards, no UPnP. Still open from WAN: OpenWrt's defaults for
  ping, DHCP/DHCPv6, IGMP/MLD and ICMPv6 (IPv6 needs it). The default `Allow-IPSec-ESP` / `Allow-ISAKMP`
  rules were deleted (not used; over IPv6 they let ESP/IKE reach LAN hosts).
- dropbear (`Interface lan`) and uhttpd/LuCI (`192.168.1.254:80/443` only) listen on the LAN only, so they no
  longer rely on the firewall alone. LuCI over IPv6 is therefore gone; use `http://192.168.1.254`.
- IoT, Guest and Work may ping the router (`*-Ping-Router` rules); devices use it as a gateway check.

## Logging (added 2026-12-22)

The router's own log (`logread`, 128 KB in RAM, lost on reboot) is also sent over TCP to rsyslog on the
server (`system.log_ip/log_port/log_proto`). On the server, in `/var/log/router/` (syslog:adm 0640, daily
rotation, 365 days, included in the restic backup):
- `router.log`: everything else (DHCP, Wi-Fi joins/leaves, dropbear logins, PPPoE, netifd).
- `firewall.log`: lines tagged `fwlog`, from the nft snippets in `logging/nft/` (fw4 `include` sections
  `fwlog_*`, files in `/etc/firewall-log/` on the router, listed in `/etc/sysupgrade.conf`):
  - `fwlog blocked <zone>->router` / `<zone>->other`: new connections from iot/guest/work/vpn about to be
    rejected (placed just before each zone's reject jump).
  - `fwlog lan->iot`: every new connection from the trusted LAN into IoT (allowed, logged only).
  - `fwlog blocked wan->router-admin`: internet-side attempts on the router's SSH/web admin (22/80/443).
    The rest of the internet scanning (~40 packets/min, all blocked) is deliberately not logged.
  - `fwlog ALLOWED wan->inside`: new connections from the internet that the firewall let THROUGH (a chain
    after fw4's, so it sees only accepted packets; ICMPv6 excluded). There are no port forwards, so this
    should stay empty: any line here needs a look.
  - The rule is a blocklist: everything is logged except broadcast/multicast (`meta pkttype unicast`, which
    nft shows as `pkttype host`). Add exclusions for proven-harmless noise in the `.nft` files. Each rule is
    rate-limited (10/min, lan->iot 30/min), and the limit is shared per rule, so a chatty device can hide others.
- Set up / rebuild: `sudo logging/install-server.sh` (rsyslog receiver on 514/tcp, ufw allows the router only,
  logrotate), then `logging/push-router.sh` as alan (copies the snippets, (re)creates the includes, `fw4 check`,
  reloads, points logd at the server). Both are idempotent.
- Read: `sudo tail -f /var/log/router/firewall.log`; older days are `*.log-YYYYMMDD.gz` (`zgrep`).

## Upgrading OpenWrt

Service releases (25.12.x): `owut` is installed (`owut check`, `owut upgrade`), or manually:
download `openwrt-<ver>-mediatek-filogic-glinet_gl-mt6000-squashfs-sysupgrade.bin`, check it against the
release's `sha256sums`, copy to `/tmp`, `sysupgrade -v /tmp/<file>` (keeps config). Take a `backup.sh` run first.
Re-install `watchcat` afterwards if a plain image was used (see `config/extra-packages.txt`).
The GL web-UI firmware upgrade is gone; GL's U-Boot recovery (below) is still there.

Note for running long commands detached on the router: use `(trap "" HUP; cmd) </dev/null >log 2>&1 &`
-- there is no `nohup`.

## Safe changes

- For risky network/firewall edits, schedule an automatic undo first, then apply, then cancel it. The timer
  must survive the SSH session closing (plain `&` or `nohup` does not: there is no `nohup`, and the job dies
  with the session), so detach it with `setsid` and check it is really running:
  `ssh flint 'sysupgrade -b /tmp/pre.tar.gz; (setsid sh -c "sleep 300; sysupgrade -r /tmp/pre.tar.gz; reboot" </dev/null >/dev/null 2>&1 &); sleep 1; pgrep -f "sleep 300"'`
  ... apply, test from a NEW ssh session ... cancel with `ssh flint 'for p in $(ps w | grep "[s]leep 300" | awk "{print \$1}"); do kill $p; done'`
  (no `pkill` on the router).
- 25.12 dnsmasq bug (openwrt#25067): every `dhcp` section must have `option dhcpv4 'server'` explicitly,
  or DHCP silently does nothing on that network. Matters when adding VLANs.

## Recovery (for Alan)

1. **Back to the EE hub (~3 min):** ONT cable back into the EE hub's WAN port, LAN cables back into the hub, power it
   on. Its settings are unchanged; old Wi-Fi `Elsa` returns. The server's Wi-Fi is now configured for `Battersea`
   (old netplan: `/root/50-cloud-init.yaml.pre-flint-2026-12-21`), Ethernet just works. Never cable a Flint LAN port
   to the EE hub (two DHCP servers on one network).
2. **Router reachable but broken config:** LuCI -> System -> Backup / Flash -> restore a backup from the folder above.
3. **Factory reset:** hold reset ~10 s while running. Comes back as plain OpenWrt at 192.168.1.1, Wi-Fi off,
   no SSH key: plug a PC into a LAN port, then restore a backup.
4. **GL U-Boot recovery (won't boot):** power off, hold reset, power on; keep holding until the blue LED has
   flashed 6 times and turns white. PC on **LAN 2-4** (not LAN 1) with static 192.168.1.2/24, browse
   `http://192.168.1.1`, upload OpenWrt `factory.bin` (or GL stock firmware). Disable Tailscale/VPNs on the PC first.

## Known MT6000 issues (as of 2026-12)

- Ethernet RX silently stalls after days/weeks, only a reboot fixes it (openwrt#26976, #17624). Mitigation:
  `watchcat`; hardware flow offloading left OFF (default). If it happens, note uptime and `logread` before rebooting.
- 2.5G WAN port drops on some units (forum reports); ONT link is 1G anyway. Fallback: make `lan5` the WAN port.
- Kernel BUG with GRETAP mirroring + `tx-gso-list` (#24194): don't build mirroring on this box.
- 2.4 GHz Wi-Fi a bit slower than GL's proprietary driver.

## Planned (not built yet)

Wired CCTV port/VLAN without internet (Frigate on the server
allowed in); local DNS/ad blocking; metrics + Hermes integration.
Keep `192.168.x.0/24` per segment (the server's `LAN_SUBNETS=192.168.0.0/16` already covers them).

## History

- 2026-12-21: stock GL 4.8.4 -> OpenWrt 25.12.7 via `sysupgrade` over SSH while behind the EE hub
  (temporary LAN 192.168.10.0/24, WAN-side SSH from the server only), then cut over to the ONT. PPPoE came up
  ~1 min after the ONT cable moved.
- 2026-12-21: added isolated `work`, `iot` (reachable one-way from `lan`) and `guest` networks.
- 2026-12-21: added `Battersea-VPN` (Proton WireGuard, isolated, kill switch).
- 2026-12-22: remote logging to the server and firewall logging (see Logging); internet-facing hardening.
