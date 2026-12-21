# Router: GL.iNet Flint 2 (GL-MT6000) on vanilla OpenWrt

Replaced the EE Smart Hub on 2026-12-21. The EE hub is kept, unconfigured-for-change, as a fallback.

| | |
|---|---|
| Firmware | OpenWrt **25.12.7** (r33553), stock image from downloads.openwrt.org, `apk` package manager. 25.12 security support ends ~2027-02-28: plan the move to the next stable then. |
| WAN | Port marked WAN (2.5G, `eth1`) -> Openreach ONT. PPPoE `bthomehub@btbroadband.com` / `BT`, no VLAN, MTU 1492. Public IPv4 from EE, IPv6 /56 by DHCPv6-PD (LAN gets a /60 slice). |
| LAN | `br-lan` = lan1 (2.5G) + lan2-5 (1G). Router **192.168.1.254/24**, DHCP .64-.253, domain `lan`. |
| Radios | 2.4 GHz (auto ch, HE20) and 5 GHz (ch 36, HE80), country GB. Every SSID below is on both bands. |
| Reservations | .211 server Ethernet, .139 server Wi-Fi, .207 gaming PC `eXcessum`, .252 laptop `eXcessumTV`. DNS name `server` -> .211. |
| Watchdog | `watchcat`: reboots if 1.1.1.1 and 9.9.9.9 both unreachable for 20 min (see Known issues). |

## Networks (added 2026-12-21)

| Zone | SSID | Subnet | Security | Can reach | Reachable from |
|------|------|--------|----------|-----------|----------------|
| `lan` (trusted) | `Battersea` + all wired LAN ports | 192.168.1.0/24 | WPA2/WPA3 | everything | -- |
| `work` | `Battersea-Work` | 192.168.20.0/24 | WPA2/WPA3, client isolation | internet only | nothing |
| `iot` | `Battersea-IoT` | 192.168.30.0/24 | **WPA2 only** (old devices), client isolation | internet only | `lan` (one-way: replies allowed, IoT can't start connections) |
| `guest` | `Battersea-Guest` | 192.168.40.0/24 | WPA2/WPA3, client isolation, 2 h leases | internet only | nothing |

Each non-LAN network is a Wi-Fi-only bridge (`br-work`, `br-iot`, `br-guest`) with its own firewall zone:
input REJECT except DHCP (67/udp), DNS (53) and DHCPv6/ICMPv6 to the router; forward only to `wan`. Each gets
its own IPv6 /64 from the EE prefix. Wi-Fi passwords: router (LuCI -> Network -> Wireless) and Alan's Google
Password Manager (`wifi-<ssid>.invalid`). No mDNS/SSDP relaying between networks, so casting/discovery does not
cross from `lan` into `iot`; add avahi reflector or specific rules only when a concrete need comes up.
Home Assistant's Ring/Alexa integrations are cloud-based and need no path into `iot`.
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

## Upgrading OpenWrt

Service releases (25.12.x): `owut` is installed (`owut check`, `owut upgrade`), or manually:
download `openwrt-<ver>-mediatek-filogic-glinet_gl-mt6000-squashfs-sysupgrade.bin`, check it against the
release's `sha256sums`, copy to `/tmp`, `sysupgrade -v /tmp/<file>` (keeps config). Take a `backup.sh` run first.
Re-install `watchcat` afterwards if a plain image was used (see `config/extra-packages.txt`).
The GL web-UI firmware upgrade is gone; GL's U-Boot recovery (below) is still there.

Note for running long commands detached on the router: use `(trap "" HUP; cmd) </dev/null >log 2>&1 &`
-- there is no `nohup`.

## Safe changes

- For risky network/firewall edits, schedule an automatic undo first, then apply, then cancel it:
  `sysupgrade -b /tmp/pre.tar.gz; (sleep 300; sysupgrade -r /tmp/pre.tar.gz; reboot) &` ... test ... `kill %1`.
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

`Battersea-VPN` (Proton WireGuard + kill switch); wired CCTV VLAN without internet (Frigate on the server
allowed in); local DNS/ad blocking; metrics + Hermes integration.
Keep `192.168.x.0/24` per segment (the server's `LAN_SUBNETS=192.168.0.0/16` already covers them).

## History

- 2026-12-21: stock GL 4.8.4 -> OpenWrt 25.12.7 via `sysupgrade` over SSH while behind the EE hub
  (temporary LAN 192.168.10.0/24, WAN-side SSH from the server only), then cut over to the ONT. PPPoE came up
  ~1 min after the ONT cable moved.
- 2026-12-21: added isolated `work`, `iot` (reachable one-way from `lan`) and `guest` networks.
