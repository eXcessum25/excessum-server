# Bedroom media box (Raspberry Pi 4)

A controller-only media/gaming box for the bedroom. Raspberry Pi 4 Model B (4 GB)
booting **Raspberry Pi OS Trixie (Debian 13, 64-bit)** off a USB stick. No keyboard,
no mouse: an Xbox Wireless Controller (Bluetooth) drives everything, with a CEC TV
remote as a fallback.

Instead of a heavyweight shell (it started on Kodi), the box runs a tiny **custom menu**
that launches each app as its own systemd service. Picking an app hands it the display;
quitting the app returns to the menu. This keeps the Pi holding *apps and config only* --
all media/data lives on the server -- so a rebuild is just re-running these scripts.

Currently being shaken down in the **living room** (strong Wi-Fi, "Beyond TV" on HDMI-A-2)
before moving to the bedroom (Samsung Q80BA 4K).

## Install / rebuild

As root on a fresh Pi OS Trixie image, after cloning this repo:

```bash
sudo ubuntu-bootstrap/bedroom-pi/install.sh
```

That runs each component in order: `common`, `menu`, `moonlight`, `vacuumtube`,
`couchfin`, `livetv`. Every installer is idempotent. Then `systemctl start menu.service`
(or reboot). A few things still need a human (below).

### Manual one-offs (cannot be scripted)
- **Controller**: pair once over Bluetooth -- `bluetoothctl` -> `scan on`, hold the pad's
  pair button, `pair <MAC>`, `trust <MAC>`, `connect <MAC>`. Input then arrives on an
  `eventN` node (read that, not `js0`).
- **Moonlight**: `moonlight-qt pair pc` as `pi`, enter the PIN shown in Sunshine on the PC.
- **Jellyfin / each app**: first-run sign-in (Jellyfin -> `http://server:8096`).

## The menu (shell)

`menu/` -- a pygame program (`menu.py`) drawing a large-text, controller-driven list
**directly on KMS/DRM** (SDL's `kmsdrm` driver, the same display path Moonlight uses --
no X11, no compositor). It runs as `menu.service` on tty1 and owns the display whenever
nothing else does.

Tiles: **Jellyfin · Gaming · YouTube · TV · Radio · Sleep**.

- Jellyfin/Gaming/YouTube/TV/Radio each run `sudo tvbox <app>`, which starts that app's
  service. Those services declare `Conflicts=menu.service`, so systemd stops the menu
  (it exits on SIGTERM, releasing DRM) and starts the app. The app's `ExecStopPost` runs
  `tvbox menu` to bring the menu back.
- **Radio** is just the TV app opened on its Radio tab (see `livetv`).
- **Sleep** -> 30/60/120 min or Cancel. Schedules `bedroom-sleep-now` via `systemd-run`,
  which stops whatever's playing, puts the TV into **standby over HDMI-CEC**, and returns
  to the menu. It deliberately does **not** power the Pi off (the box has no remote wake --
  a power-off means physically replugging it).

`tvbox` is the one privileged helper; `pi` may run only its exact verbs, whitelisted in
`/etc/sudoers.d/tvbox` (no wildcards).

Controls: D-pad / left-stick move, **A** select, **B** back. Keyboard fallback (CEC remote):
arrows, Enter, Esc/Backspace.

## Apps

### Gaming -- Moonlight (`moonlight/`)
Streams **Steam Big Picture** from the PC (`pc`, running Sunshine). `moonlight-qt` from the
official Cloudsmith apt repo. Solutions baked in from the shakedown:
- **Wake-on-LAN**: `pc-wake` sends a magic packet to the PC's MAC and waits up to 75 s for
  Sunshine before streaming, so the menu can wake a sleeping PC. `moonlight-qt quit pc` is
  wrapped in `timeout 8` because it hangs against a sleeping host.
- **Controller in-game**: see the root-cause note below -- the key is `SDL_JOYSTICK_HIDAPI=0`
  in the service. Also wants `backgroundgamepad=true` in `Moonlight.conf` and a *fresh* launch
  (RESUME does not re-register the pad). The installer sets the conf flag.
- **Audio**: routed to the TV's HDMI via `~pi/.asoundrc` (`hw:vc4hdmi1,0`); by default it
  went to the headphone jack.
- Moonlight has its own quit combo (Start + View + LB + RB), so it needs no exit watcher.

#### Controller dead in Moonlight -- root cause + fix (2026-12-27)

The Xbox pad worked everywhere (menu, Jellyfin, YouTube) **except** inside Moonlight. The
cause is our own hidraw rule fighting SDL's HIDAPI backend:

- `udev/70-xpadneo-disable-hidraw.rules` sets the pad's **hidraw** node to `MODE="0000"` to
  force xpadneo's evdev path (correct for xpadneo).
- But SDL's **HIDAPI** backend *prefers* hidraw for Xbox VID/PID controllers. It claims the
  device, fails to open the disabled hidraw node, and then does **not** fall back to the
  evdev joystick node -- so SDL ends up seeing no gamepad at all. (Proof: the client holds
  the keyboard/mouse `eventN` nodes but never `event5`, the js/gamepad, even though `pi` can
  read it and `ID_INPUT_JOYSTICK=1` is set.) This hit *both* SDL3 (moonlight-qt) and SDL2
  (a from-source moonlight-embedded, and the old pygame menu) -- it is not SDL-version-specific.

**Fix: `SDL_JOYSTICK_HIDAPI=0`** (plus `SDL_JOYSTICK_DISABLE_UDEV=1`), set in
`moonlight.service`. With HIDAPI off, SDL uses its evdev joystick backend, opens `event5`,
and the pad works -- **with moonlight-qt 6.2.0's hardware decode intact**. Confirmed working
2026-12-27. Ruled out as *not* the cause: seatd, the menu/python, permissions/ACLs, udev
joystick tags. Raw-evdev clients (the menu's `PadReader`, cage/Jellyfin) were always immune --
they never touch SDL.

*Dead ends explored, for the record:* moonlight-qt **6.1.0** (SDL2) -- its drm_prime/v4l2m2m
hwaccel fails on Trixie (black screen). **moonlight-embedded 2.7.1** built from source -- on
Pi 4 64-bit only its `sdl` platform builds (no MMAL), which is **software decode only**
(watchable but ~2.4 cores at 1080p60); the controller works there too with `HIDAPI=0`, but
moonlight-qt's hardware decode makes it unnecessary. Neither is installed.

### YouTube -- VacuumTube (`vacuumtube/`)
YouTube Leanback (Electron) from `shy1132/VacuumTube`, run under **cage** (Wayland kiosk).
Solutions baked in:
- **seatd**: cage can't lease the GPU via logind on a bare console (no active seat); `seatd`
  (enabled in `common`) fixes "Could not take device card1".
- **DRM release race**: `After=menu.service` + a 2 s `ExecStartPre` sleep let the menu fully
  release DRM before cage grabs it (otherwise black screen).
- **4K@24 black screen**: the TV defaults to 4K@24, which the Pi's V3D can't drive. Electron
  must *start* at 1080p (switching after it has a surface stays black), so `vacuumtube-run`
  pins and confirms `1920x1080@60` via `wlr-randr` **before** launching.
- **Exit**: `cage-exit-watch` (shared, in `common`) watches the pad for the Moonlight-style
  combo and kills cage -> back to the menu.

### TV + Radio -- mpv / tv-channels (`livetv/`)
Reuses the shared **`tv-channels`** app from `../laptop-install/files/tv-channels/` (an mpv
Lua script: a controller-driven, tabbed channel list from the Tuliprox M3U). Run under cage
with the same 1080p pin and exit watcher as VacuumTube.
- **TV** tile -> `tv.service` (normal channel list).
- **Radio** tile -> `radio.service` = the same app opened on the **Radio** tab. Radio is a
  small local `radio.m3u` (Heart, Smooth, Classic FM -- Global/musicradio streams) merged in
  via the `extra_playlist` option, so it shows as its own tab. This is now default for the
  laptop too (next reinstall).

### Jellyfin = Couchfin (`couchfin/`)
The **Jellyfin** tile launches **Couchfin** (`chengkangzai/couchfin`, arm64 `.deb`): a
lightweight native Jellyfin TV client (Rust/Slint UI + external `mpv` over IPC). It runs
under **sway**, not cage. We tried Jellyfin Media Player (JMP) first -- its QtWebEngine web
UI was too laggy on the Pi 4, and upstream dropped the arm64 port -- so it was abandoned.
Verified on this Pi: snappy UI, **hardware decode** (`hwdec: v4l2m2m` for H.264, `drm` for
HEVC), audio, controller, and persistent login.
- **sway, not cage**: Couchfin's fast video output (`--vo=dmabuf-wayland`) needs the sway
  compositor. `couchfin-run` sets the Pi renderer env (`WLR_RENDERER=gles2`,
  `WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128`) and launches `sway -c couchfin-sway.conf`,
  which pins 1080p, runs `couchfin --fullscreen`, and leaves sway when it quits.
- **Controller**: Couchfin has **no gamepad support** -- it's remote/keyboard driven. So
  `couchfin-pad` (python3-evdev) bridges the Xbox pad to a uinput **keyboard**: d-pad/stick
  -> arrows, A=Enter(OK), B=Esc(Back), Y=Menu, Start=Home; quit combo LB+RB+View+Menu ->
  `swaymsg exit` (back to the menu). Needs `/dev/uinput` (udev rule gives group `input`).
- **Audio gotcha**: Couchfin's UI sound engine opens the HDMI card and, on bare ALSA (no
  mixer), holds it exclusively -- so mpv's audio fails with EBUSY and the video plays
  **silent**. Fix: `"sounds": false` in `~pi/.config/couchfin/config.json` (its sound mode
  was `"off"` anyway), freeing the card for mpv (`--audio-device=alsa/plughw:CARD=vc4hdmi1`).
- **Login**: first run shows a **Quick Connect** code on the TV; approve it from the Jellyfin
  app/web. Token persists in `config.json` (no keyboard needed on the Pi).
- **Service note**: unlike the cage apps, `couchfin.service` (and the other app services)
  deliberately have **no `PAMName=login`** -- the seat comes from `seatd`
  (`LIBSEAT_BACKEND=seatd`) and `pi` has linger enabled so `/run/user/1000` exists headless.
  (PAM login specifically broke the old JMP flatpak's dbus proxy.)

## Common base (`common/`)
`seatd`, `cage`, `wlr-randr`, `v4l-utils` (CEC), `mpv`; enables `seatd`; adds `pi` to
`video`/`render`/`input`; installs the shared `cage-exit-watch` and `~pi/.asoundrc`.

## Display / audio notes (environment-specific)
- Living-room TV is on **HDMI-A-2** = ALSA card `vc4hdmi1`. The `wlr-randr` output name
  (`HDMI-A-2`) and the `.asoundrc` card are hard-coded to that port. On a different HDMI
  socket (or the bedroom TV) these may become `HDMI-A-1` / `vc4hdmi0` / card 0 -- check
  `aplay -l`, `wlr-randr`, and `/proc/asound/card*/eld*`, and edit `common/files/asoundrc`
  plus the `*-run` wrappers.
- Button evdev codes: LB 310, RB 311, View/Back 314, Menu/Start 315, Guide 316.

## Still to do
- Deploy the menu and switch the Pi off Kodi (the menu replacing Kodi as the shell is not
  yet live; Couchfin has been run/tested as a standalone service alongside Kodi).
- Tune the `couchfin-pad` button map if any assignments feel wrong in use.
- Confirm CEC standby works on the actual TV (the Sleep timer).
- Retire Kodi on the Pi (disabled by `menu/install.sh`; not purged -- removable once happy).
- Bedroom Samsung Q80BA 4K HDMI/audio test.
