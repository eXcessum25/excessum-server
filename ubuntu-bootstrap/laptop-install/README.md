# TV / gaming laptop (Dell Latitude 5300, Arch Linux)

Plasma Bigscreen runs NATIVELY here, replacing the `tv` LXD container on the server (`../tv/`).
The server goes back to Docker only, so Home Assistant and Frigate can return to it.
Everything below is what was actually done, in order. Scripts are idempotent and run ON THE LAPTOP as root.

## Hardware (surveyed 2026-11-21)
- Intel Core i7-8665U (4 cores / 8 threads), 31 GB RAM, UHD Graphics 620 (i915, `/dev/dri/renderD128`), 931 GB NVMe (btrfs).
- Wired `eno2` 192.168.1.252 (default route), Wi-Fi `wlo1` (disabled, see below). HDMI-A-1 is the TV, eDP-1 is the laptop panel.
- Bluetooth adapter exists but is NOT used: the controller uses its own USB dongle (so none of the container's Bluetooth-hotplug problems apply).

## Decisions
- User `tv`: autologin via SDDM straight into Plasma Bigscreen, no password, no sudo. Administration is by root over SSH from the server.
- No kiosk lockdown / polkit rules (the container needed those as a hard boundary; here it is Alan's own box).
- Lid closed: ignored (panel is off, TV is the screen). Idle: dim at 25 min, suspend at 30 (step 21); suspend is allowed, hibernate is masked; wake by controller, Wake-on-LAN or power button.
- Wi-Fi off (the wired link is the only one; avoids duplicate addresses).
- Bluetooth skipped.

## Steps done
| # | What | Where |
|---|---|---|
| 0 | Arch minimal install, NetworkManager, sshd, root password (by Alan) | manual |
| 1 | SSH key for Hermes: `ssh-keygen -t ed25519` on the server (`~hermes/.ssh/id_ed25519_tvbox`), public key added to `/root/.ssh/authorized_keys` (by Alan) | manual |
| 2 | Firewall: SSH (22) only from `192.168.1.0/24` and the router's IPv6 /64 + link-local; everything else open (Steam, KDE Connect, Remote Play). `files/nftables.conf` -> `/etc/nftables.conf`, `systemctl enable nftables` | done by Hermes |
| 3 | Wi-Fi off: `nmcli con modify <ssid> connection.autoconnect no; nmcli radio wifi off` | done by Hermes |
| 4 | `multilib` enabled in `/etc/pacman.conf` (needed for Steam; backup at `/etc/pacman.conf.bak-hermes`) | done by Hermes |
| 5 | `00-base.sh`: system update, Plasma Bigscreen + SDDM + PipeWire + Intel graphics, `tv` user, autologin, lid/idle, KDE defaults | script |
| 6 | `systemctl start sddm`: autologin works, `plasma-bigscreen-wayland` running as `tv` (kwin_wayland, plasmashell, plasma-bigscreen-inputhandler) | done by Hermes |

| 7 | HDMI live: laptop port is HDMI 1.4 (4K max 30 Hz), so set 1080p@60, scale 1, HDMI primary, laptop panel (eDP-1) disabled with `kscreen-doctor`; audio profile `output:hdmi-stereo` via `pactl set-card-profile alsa_card.pci-0000_00_1f.3 output:hdmi-stereo` (stored in the tv user's kscreen/WirePlumber state) | done by Hermes |
| 8 | `01-apps.sh`: Steam (+lib32), RetroArch + cores + joypad profiles, ES-DE + freeimage, Jellyfin Desktop, VacuumTube (AUR, built by a throwaway user), launcher overrides, RetroArch combos (menu L2+R2, quit L3+R3) | script |
| 9 | ROMs: `rsync -a --chown=tv:tv /srv/storage/media/roms/ root@192.168.1.252:/home/tv/ROMs/` run from the server (read-only source), 37 GB, 4717 files | done by Hermes |
| 10 | Settings carried over from the container by tar pipe: Stardew saves (`.config/StardewValley`), RetroArch saves/states, VacuumTube config, ES-DE gamelists/settings/downloaded_media | done by Hermes |
| 11 | `files/emulators/ra-playlists.py` + `esde-layout.py` run as `tv` (RetroArch playlists NES 3537 / SNES 747 / N64 301; ES-DE symlink tree under `~/ES-DE/ROMs`, SNES files linked as `.smc` because they have no extension) | done by Hermes |
| 12 | Wake-on-LAN from **suspend**: `ethtool` installed; NM profile `Wired connection 1` has `802-3-ethernet.wake-on-lan magic` (persistent). Tested: suspend, magic packet from the server to MAC 2c:ea:7f:13:2b:61, woke in ~11 s (`eno2: PHY Wakeup cause - Magic Packet`), session and gamepad intact | done, tested |
| 13 | Wake-on-LAN from **full shutdown**: needs BIOS Power Management > *Wake on LAN/WLAN* = **LAN Only** (not the PXE variant) AND Energy-Efficient Ethernet off (`files/eee-off.service` runs `ethtool --set-eee eno2 eee off` at boot; it is on Dell's WoL requirements list). Failed twice before both were set (and on battery); worked with both + charger in: cold boot ~31 s after the packet | done, tested (Alan set the BIOS) |
| 14 | Controller dongle (Xbox 360-style receiver, USB 2345:e062, kernel `xpad`, no extra driver). The controller must be in **dongle/2.4 GHz mode** (it was in its Bluetooth/other switch position at first, so the dongle kept dropping off). The dongle disappears from the USB bus while the controller is off and re-attaches when it is on. Works hot-plug with no workarounds | done, tested |
| 15 | Controller turns the TV box on from **suspend**: `files/90-usb-wake-pad.rules` -> `/etc/udev/rules.d/` enables `power/wakeup` on the root hubs of the PCH xHCI (0000:00:14.0) only. Do NOT enable it on the Thunderbolt xHCI (0000:39:00.0): suspend then aborts with -EBUSY (`failed to suspend async: error -16`) and the laptop wakes after 3 s. Tested: suspend, controller on, woke in ~22 s as the dongle re-attached (no BIOS *USB Wake Support* change needed) | done, tested |
| 16 | Lid can be closed: logind ignores the lid (battery/AC/docked), panel already disabled. Keep the charger in (it was running on battery at 74 %) and the vents clear | done |
| 17 | HDMI picture occasionally does not return after a reboot while the TV was off/on another input; `kscreen-doctor output.HDMI-A-1.mode.1280x720@60` then `.1920x1080@60` renegotiates it | workaround |
| 18 | Controller in apps: KWin script `files/kwin/tv-controller-handback` (copied from the container setup) installed to `/usr/share/kwin/scripts/` and enabled in `/etc/xdg/kwinrc [Plugins]`. Without it Bigscreen's input handler suppresses the controller whenever another process (Jellyfin, Steam) has it open and the home screen stops navigating. Loaded live with `qdbus6 org.kde.KWin /Scripting loadDeclarativeScript <main.qml> tv-controller-handback` + `start` (note: `loadScript` is for JS and fails on this QML). Log: `journalctl \| grep tv-controller-handback` | done |
| 19 | Jellyfin Desktop controller: the web UI reads the pad itself, so the web client needs `layout=tv` and `<userid>-enableGamepad=true` in localStorage (profile settings were not copied from the container). Set without the UI by `files/jf-set-gamepad.py --apply` (run as root on the laptop): restarts the app with `QTWEBENGINE_REMOTE_DEBUGGING=127.0.0.1:9222`, writes localStorage over the DevTools websocket, restarts normally. Verified persisted across a restart. Without `--apply` it only prints the current values. See `tv/bluetooth.md` | done by Hermes, controller in-app untested |
| 20 | Audio level: the HDMI sink was at 40 % (-24 dB) on top of the TV's volume, so the TV had to be at 100 %. Set to 100 % (`wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0` as `tv`, with `XDG_RUNTIME_DIR=/run/user/1000`); WirePlumber remembers it per route. Keep the sink at 100 % and use the TV's volume | done |
| 21 | Idle sleep: dim after **25 min**, suspend after **30 min** (`files/xdg/powerdevilrc` -> `/etc/xdg/powerdevilrc` (installed by `00-base.sh`), AC and battery profiles; power button = sleep). Needed `sleep.target`/`suspend.target` **unmasked** (`00-base.sh` used to mask them, so `CanSuspend` was "no" and PowerDevil silently never suspended; my earlier `rtcwake` tests bypassed systemd and hid this). Hibernate stays masked. Tested with 60 s timers: playing Jellyfin video, VacuumTube and games block idle; a paused video sleeps after the timeout; sleep entered at 15:01:53, controller woke it 35 s later. Bigscreen has no idle-sleep UI or pre-sleep warning of its own; the dim at 25 min is the heads-up. Manual sleep: Home overlay > power screen | done, tested |
| 22 | The old `tv` LXD container was stopped and deleted (2026-11-21). Host-side support (LXD snap, lxdbr0, ufw/nft rules, logind override, udev forwarder) is listed in `../tv/RETIRED.md` and removed by a root script | container done; host cleanup needs root |
| 23 | TV control groundwork (TCL 55C6K-UK, Google TV / Android 14, "Living Room TV", Wi-Fi, 192.168.1.79, MAC 14:ea:63:59:d4:5b). TV settings Alan enabled: Power & Energy > Standby Mode > **Network standby**; developer options (About > Android TV OS build x7) > **USB debugging** (+ network/wireless debugging). `android-tools` installed on the laptop; root's adb key authorised once on the TV ("Always allow"): `adb connect 192.168.1.79:5555` -> `device`. **Wake**: a Wake-on-LAN magic packet to the TV's MAC wakes it from standby over Wi-Fi (tested twice from the server, TV answered ping and ports 6466/8009 in ~1 s; ping/ports are dead while it sleeps, the Wi-Fi chip still answers ARP). A normal power press only: holding the button to shut down disables Network standby. **Input**: HDMI1=HW15, HDMI2=HW16, HDMI3=HW17, HDMI4=HW18 (`dumpsys tv_input`); `adb shell am start -a android.intent.action.VIEW -d content://android.media.tv/passthrough/com.tcl.tvinput%2F.TvPassThroughService%2FHW17` selects HDMI 3, verified with `adb shell getprop sys.tcl.inputid` (tested round trip HDMI1 <-> HDMI3). Laptop is on HDMI 3. No CEC needed (the laptop has no CEC device anyway: `/dev/cec*` absent; Pulse-Eight adapter not bought). Wake/standby hooks not built yet | groundwork done, tested |
| 24 | TV follows the laptop: `files/tv-control` (-> `/usr/local/bin/`, run as root) does `wake` (WoL packet sent the moment a route exists then every 2 s, poll ADB port, select HDMI 3, verify via `sys.tcl.inputid`), `sleep` (only if the TV is on HDMI 3: `input keyevent KEYCODE_SLEEP`, which puts it in standby and keeps Network standby so WoL still works) and `input`. Hooks: `files/tv-control-sleep-hook` (-> `/usr/lib/systemd/system-sleep/tv-control`: `pre` = sleep, `post` = wake in a transient unit) and `files/tv-wake.service` (wake at boot). Gotchas: after resume the NIC link drops and DHCP takes ~8 s, so the first packets fail with `Network is unreachable` (hence the retry loop); a TV in standby leaves a stale adb session so the adb server is killed/restarted each run; `systemd-run` rather than a background `&` so the wake survives the hook. Tested end to end: laptop suspend -> TV standby; controller on -> laptop wakes -> TV on HDMI 3. Timings: 23 s first version, TV part now ~4.4 s (+ ~8 s network recovery). Log: `journalctl -t tv-control` | done, tested |
| 25 | TV volume from the controller: `files/tv-volume` + `files/tv-volume.service` (root daemon). Volume works over adb: `input keyevent KEYCODE_VOLUME_UP/DOWN` (TV music stream moves in steps of 2, round trip verified). The D10 is a 2.4 GHz dongle pad that shows as "Generic X-Box pad" (Xbox 360 class, `xpad`); its two **back paddles (M1/M2) send the same codes as the stick clicks: left = BTN_THUMBL (code 317, js button 9), right = BTN_THUMBR (318, js button 10)**, captured with raw reads of `/dev/input/js0` and its evdev node; the paddles are indistinguishable from L3/R3. Mapping chosen by Alan: **L3 = volume down, R3 = volume up** (paddles and stick clicks alike); holding repeats (0.45 s, then every 0.22 s); L3+R3 together (RetroArch quit combo) is ignored. The daemon reads the evdev node passively (no grab), so games, Steam and Bigscreen still see every press. It finds the pad by name (survives controller off/on), skips when the TV is off, and reconnects adb under the `/run/tv-control.lock` flock shared with `tv-control`. If a game ever needs L3/R3: reprogram the paddles on the pad (hold M + M1/M2, press the target buttons, press M1/M2 again; the manual says no app is needed) or switch the daemon to a combo. Bigscreen cannot "own" these buttons the way it owns Guide/Home without a grab-and-reemit uinput filter; not done. Log: `journalctl -u tv-volume` | done, tested |
| 26 | SSH key-only: Alan's public key (`alan@excessum`, ED25519, SHA256:ibAjzlAq7cNhdZjuFxiKim/AgFHKLBKgULrwytHmXiw) added to `/root/.ssh/authorized_keys` next to Hermes's key; `files/sshd-key-only.conf` -> `/etc/ssh/sshd_config.d/10-key-only.conf` (PasswordAuthentication no, KbdInteractiveAuthentication no, PermitRootLogin prohibit-password; `10-` so it is read before `99-archlinux.conf`, since sshd keeps the first value). `sshd -t` ok, `systemctl reload sshd` (no restart), verified: a new key login works and password login is refused (`Permission denied (publickey)`). The firewall still limits port 22 to the LAN. Alan logs in as `ssh root@192.168.1.252` (or `tvbox` if his ssh config names it). To undo: delete the drop-in and reload | done, tested |

## Scripts
- `00-base.sh`: system, Plasma Bigscreen, autologin, firewall, power defaults (steps 0-7, 21).
- `01-apps.sh`: Steam, RetroArch, ES-DE, Jellyfin, VacuumTube, controller handback KWin script (steps 8-11, 18).
- `02-tv-hardware.sh`: Wake-on-LAN, EEE off, controller wake, `tv-control`, `tv-volume` (steps 12-25). Manual parts (BIOS WoL, TV settings, adb prompt) are listed at its top.
- Audio level (step 20), Jellyfin gamepad setting (step 19) and the saves/ROM copy (steps 9-10) are done by hand or by the helper scripts in `files/`.

## Findings after first start (2026-11-21)
- HDMI-A-1 reports `connected` but has NO EDID (0 bytes, no modes) and PipeWire marks every HDMI audio profile `available: no`: no live TV is on that port (TV off / wrong input / cable). KWin shows a fallback 1920x1080 output next to the laptop panel.
- The laptop panel (eDP-1) is therefore still the primary screen. Do NOT disable it until HDMI shows a real mode list, or both screens go dark.
- Only "Built-in Audio Analog Stereo" exists as a sink until HDMI is live; once it is, select profile `Digital Stereo (HDMI) Output`.

## Still open
- 4K@60 needs a USB-C (DP alt mode) to HDMI 2.0 adapter; the built-in HDMI 1.4 port stops at 4K@30.
- Jellyfin Desktop: first launch needs the server address (http://192.168.1.211:8096); the container's profile was not copied (it pointed at the `127.0.0.1` forwarder).
- Steam: sign in and install Stardew Valley (saves are already in place); check Proton/Remote Play.
- Run `/tmp/hermes/remove-tv-container.sh` as root on the server (host cleanup after the container's removal; see `../tv/RETIRED.md`), then decide whether to delete `/home/alan/tv-home`.

## Remote control summary
- Wake from suspend: magic packet to 2c:ea:7f:13:2b:61 (from the server on the LAN) or turn the controller on.
- Power on from off: magic packet (BIOS WoL + EEE off, see step 13).
- Suspend test pattern: `rtcwake -m mem -s <n>` as a safety timer; with physical access a plain `systemctl suspend` is enough.

## Re-running / recovery
- Reapply the firewall: `nft -f /etc/nftables.conf`. Revert Wi-Fi: `nmcli radio wifi on`.
- If SSH locks out: physical console as root.
