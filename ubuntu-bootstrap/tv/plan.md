# Plasma Bigscreen TV session: plan and decisions

> **Retired 2026-11-21.** The TV is now driven by a separate box (a laptop). The container and all host-side
> pieces (LXD, ufw/nftables rules, `tv-udev-forward`, logind drop-in, `/home/alan/tv-home`) were removed.
> Kept for reference; the scripts would rebuild it from scratch.

The server's HDMI output runs **KDE Plasma Bigscreen**, logged in automatically as a locked-down user `tv`.
Everything KDE-related lives in an **unprivileged LXD system container running Arch Linux**, so Ubuntu
gets no Plasma, Qt or mesa packages and no extra repo.

Prototype built and tested on 2026-11-12. The session works up to the screen: KWin drives the iGPU and
input devices, and Plasma runs. A picture and sound over HDMI are still untested, because no TV was
connected (see the checklist).

The earlier plan, which installed Plasma on the host from the KDE neon repo, is in
`host-install-fallback/`. It was never run.

## Decisions

| Topic | Decision |
|---|---|
| Isolation | LXD container `tv` (Arch, unprivileged). Root inside maps to uid 1000000+ on the host. |
| Why Arch | Bigscreen 6.8 is in Arch's official repos with a current mesa. Alan's preference over Fedora. |
| Session | `tv-session.service` in the container: PAM `login` on seat0 → `plasma-bigscreen-wayland`. Restarts on exit. No display manager. |
| Display/input | LXD `gpu` + `unix-hotplug` (input) + `unix-char` (each `/dev/snd/*`). KWin gets them through the container's logind. |
| Alan's access | Host dir `/home/alan/tv-home` mounted as the container's `/home/tv` with `shift=true` (idmapped). Host uid 1000 (alan) = container uid 1000 (tv), so it's plain read/write both ways. |
| No `/srv` (one exception) | The container sees no host filesystem except `tv-home`, the read-only udev database and, since 2026-11-13, `/srv/storage/media/roms` **read-only** at `/home/tv/ROMs` (emulator ROMs; Alan's call). |
| Network | NAT on `lxdbr0` (10.88.0.0/24). From the host, only DNS/DHCP and Jellyfin :8096 are reachable. No route to Docker-published ports. Internet + LAN allowed. |
| Limits | 3 GiB RAM, CPU priority 5/10, 2000 processes. Autostarts 10 s after LXD. |
| CEC | Skipped for now (see Future). |

## Scripts

Run in order:

| Script | Runs as | What |
|---|---|---|
| `00-host.sh` | root | Installs the LXD snap (5.21) with the preseed in `files/host/lxd-preseed.yaml`, and adds alan to group `lxd`. Adds the ufw rules for `lxdbr0`. Sets up the nftables table `inet tv_container` (via `tv-container-firewall.service`). Installs the host logind power-key drop-in. |
| `01-container.sh` | alan (or root) | Creates the container and pushes `files/container/*`. Runs `files/container/setup.sh` inside it (packages, user, masks, units). Adds the devices, home mount, limits and autostart. Restarts the container and verifies. Idempotent. |

`install.sh` runs both, but `00-host.sh` needs root while `01-container.sh` is meant for alan.

**Re-running `ubuntu-bootstrap/01-ufw.sh`** (it does `ufw --force reset`) drops the `lxdbr0` rules, and the
container loses DNS/DHCP. Re-run `00-host.sh` afterwards.

## How it works (the non-obvious parts)

- **seat0 inside a container.** KWin 6 only takes devices through logind (seatd/libseat isn't used).
  The container's logind assigns card0 and the input devices to seat0 from the udev database. The
  container has no working udevd (kernel uevents don't reach its network namespace), so the host's
  `/run/udev` is passed in read-only at `/mnt/host-udev`. `run-udev.mount` then bind-mounts it over
  `/run/udev` early in boot. An LXD mount straight onto `/run/udev` gets hidden by the container's own
  `/run` tmpfs. The container's udevd units are masked.
- **HDMI hotplug.** For the same reason KWin never hears "monitor connected". `tv-hotplug-watch` polls
  `/sys/class/drm/*/status` every 3 s. When the number of connected outputs goes up, it restarts
  `tv-session`. This covers the "TV was off when the server booted" case, and the TV being switched
  off and on again. Stopping `tv-session` also stops `user@1000.service` (`ExecStopPost`). Without
  that, KWin (a user service) outlives the restart but loses DRM master with the old logind session,
  logs `Atomic commit failed: EACCESS` and leaves the screen black (seen 2026-11-14 and 11-15).
- **Bluetooth input hotplug.** Same root cause: LXD creates the node, but nothing in the container
  hears about it. `tv-udev-forward` (host service) re-sends the host's udev event for each BT input
  add/remove inside the container, and logind/KWin/SDL take it live. Details in `bluetooth.md`.
- **Power keys.** The container shares the host's input devices, so the host's logind sees a remote's
  power key too. Both logind instances ignore it (`files/host/logind-tv-keys.conf`,
  `files/container/logind/50-tv-keys.conf`). PowerDevil is also set to do nothing, and polkit inside the
  container denies power-off, reboot and suspend to `tv`.

## Lockdown layers

1. **Container boundary.** Unprivileged: no host filesystem apart from `tv-home`, the udev DB and the
   read-only ROMs folder (`/srv/storage/media/roms`, nothing else under `/srv`). Not
   in the host's docker, sudo or render groups. Can't see host processes.
2. **Network.**
   - ufw on `lxdbr0` allows only 53, 67/udp and 8096/tcp to the host. Host SSH, the Hermes Docker
     proxy, the Caddy admin API and everything else are blocked.
   - `inet tv_container` drops forwarded traffic from `lxdbr0` to 172.16.0.0/12, which covers Immich,
     the *arr apps, qBittorrent, Filebrowser and any container IP.
3. **Inside the container.**
   - No sudo, and the root and tv passwords are locked.
   - polkit denies everything to `tv` except idle inhibit.
   - KDE kiosk: no shell or run-command, no lock screen, no user switching.
   - Sleep targets and Ctrl+Alt+Del are masked.

## Accepted gaps

- **Physical access:** Alt+SysRq+B on a keyboard can still reboot the host. Someone can also pull the
  plug. Host text consoles still need Alan's password.
- **LAN and internet:** the container can reach other LAN devices (router, printers) and the internet,
  like any device on the network. An LXD network ACL could narrow that later.
- **Files tv writes appear as alan's** in `/home/alan/tv-home`. That includes setuid bits. This is only
  a risk if another host user could reach and run them, and `/home/alan` is 0750 with no other members
  in group `alan`.
- **Arch is rolling.** Nothing updates automatically. Update with
  `lxc exec tv -- pacman -Syu --noconfirm && lxc restart tv`, now and then. If an update breaks the
  session, roll back with an LXD snapshot (see Maintenance).
- **Sound devices** are added per node when `01-container.sh` runs. A USB audio device plugged in later
  needs a re-run.
- **The Docker proxy on 127.0.0.1:2375** is still open to every local host user. The neon plan's
  nftables rule fixed that as a side effect. It isn't TV-related any more, so it belongs in
  `ubuntu-bootstrap/hermes/`.

## After install: checklist (needs the TV)

- [ ] TV on, then reboot the server: Bigscreen appears without touching anything.
- [ ] TV off at boot, turned on later: the picture appears within ~10 s (hotplug watcher).
- [ ] Resolution and refresh are right (4K/60 if the TV supports it). Overscan is off.
- [ ] HDMI audio plays (`lxc exec tv -- runuser -u tv -- env XDG_RUNTIME_DIR=/run/user/1000 wpctl status`).
- [ ] Remote/air-mouse works. Its power key does **not** power off the server (reboot first, so the host
      logind drop-in is active).
- [ ] Jellyfin plays a film. Check CPU on the host and that a transcode on another client still works.
- [ ] `lxc exec tv -- journalctl -u polkit | grep tv-lockdown`: anything legitimate refused?
- [x] Bluetooth controller, mouse and keyboard work within ~2 s of (re)connecting, no session restart
      (`tv-udev-forward`, 2026-11-13).
- [x] Controller navigates the home screen while Steam/Jellyfin run in the background, and the app gets
      it back when reselected via Home > Tasks (`tv-controller-handback`, 2026-11-13).
- [x] Jellyfin navigable with the controller (TV layout + Enable gamepad; see `bluetooth.md`).
- [ ] A game end to end at 6 GiB: launch from Steam, Home, use the home screen, back via Tasks, no OOM.

## Maintenance

```bash
lxc snapshot tv pre-update                                # dir pool: a full copy, ~4 GB
lxc exec tv -- pacman -Syu --noconfirm && lxc restart tv
lxc restore tv pre-update                                 # if it broke
lxc exec tv -- journalctl -b -u tv-session                # session log (user log: journalctl _UID=1000)
lxc exec tv -- systemctl restart tv-session               # restart the TV UI
```

## Rollback

```bash
lxc delete --force tv                                     # tv-home on the host is kept
sudo systemctl disable --now tv-container-firewall.service
sudo rm /etc/systemd/system/tv-container-firewall.service /etc/nftables.d/tv-container.nft
sudo rm /etc/systemd/logind.conf.d/50-tv-keys.conf
sudo ufw status numbered                                  # delete the 'tv container:' rules
sudo snap remove --purge lxd
```

## Future

- **Jellyfin client.** Jellyfin Desktop isn't in Arch's repos. The options are Flatpak (needs
  `security.nesting=true` on the container), the AUR, or `delfin` (in `extra`). The Jellyfin web UI in
  a browser also works.
- **CEC.** Buy a Pulse-Eight USB-CEC adapter, then pass its `/dev/ttyACM*` in as a `unix-char` (or
  `usb`) device. Bigscreen's input handler uses libcec.
