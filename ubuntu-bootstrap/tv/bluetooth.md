# Bluetooth into the `tv` container

How to pair a new Bluetooth input device (mouse, keyboard, gamepad) for the `tv` LXD
container, what actually made the Logitech MX Master 3S mouse work, what was tried for an
EasySMX D10 gamepad, and the general gotchas discovered getting there. Written after a long
live debugging session (2026-11-12) -- treat this as the hard-won map, not a guess.

## The host side (not the container)

Bluetooth is entirely a **host** concern. The `tv` container never talks to the radio
directly; `bluez`/`bluetoothctl` run on the host (`excessum`), and the resulting input device
node gets forwarded into the container the same way a wired USB device would, via the
`unix-hotplug subsystem=input` LXD device already set up in `01-container.sh`.

- `bluez` wasn't installed by default: `sudo apt install bluez && sudo systemctl enable --now
  bluetooth`.
- The adapter is a Realtek chip (`hci0`, USB) -- works fine once bluez is actually running.

## Pairing: general tips

- **Pairing-mode windows are short** (tens of seconds for some devices). A quick one-off
  `bluetoothctl --timeout 20 scan on` easily misses it once you add in human reaction time.
  Run a long-lived scan instead and leave it running while you put the device in pairing mode:
  ```bash
  { echo "scan on"; sleep 180; } | stdbuf -oL bluetoothctl > /tmp/btscan.log 2>&1 &
  ```
  then `grep` the log for the device, or just watch it.
- **Some devices need an active pairing agent, some don't.** The Xbox-compatible EasySMX
  controller paired with a bare `bluetoothctl pair <MAC>` (no agent, "Just Works" SSP). The
  Logitech mouse (BLE, numeric-comparison SMP) failed with `org.bluez.Error.AuthenticationFailed`
  and the daemon logged `No agent available for request type 2` / `device_confirm_passkey:
  Operation not permitted` -- there was no agent registered at all. **Every standalone
  `bluetoothctl <command>` invocation registers and then tears down its own agent on exit** --
  so running `agent on` and `pair ...` as two separate shell commands doesn't work. Do it all
  inside **one** piped session instead:
  ```bash
  { echo "agent on"; echo "default-agent"; sleep 1
    echo "pair <MAC>"; sleep 3; echo "yes"; sleep 2
    echo "trust <MAC>"; sleep 1
    echo "connect <MAC>"; sleep 3
  } | stdbuf -oL bluetoothctl
  ```
- **Stale pairing state causes a loop of instant `br-connection-create-socket` failures**, even
  with the agent fix above, if an earlier pair attempt partially completed (e.g. the device's
  radio dropped mid-handshake). Fix: `bluetoothctl remove <MAC>`, then pair again fresh while
  the device is actively in pairing mode. This is what actually fixed the mouse.
- **Keyboards with passkey entry (Logitech MX Keys S, 2026-11-13)** needed three things: the
  adapter **`pairable on`** (it reverts to off; with it off the keyboard drops the link at once
  with `AuthenticationCanceled`), an agent registered **and set default before** `pair` in one
  long-lived bluetoothctl (`--agent X pair` in one shot was too late), and the keyboard
  **within ~1 m of the server** for the first pairing. At the desk it reached the dongle at
  -72 dBm and `btmon` showed the link dying ~200 ms after connect with `0x3e Connection Failed
  to be Established` while the keyboard was still advertising -- radio, not pairing. The dongle
  sits on a USB 3 port (interferes with 2.4 GHz); a short USB extension cable would help if
  range is a problem day to day. Easy-Switch keyboards: *hold* the slot key ~3 s for pairing
  mode; a short press on an empty slot does nothing. Ignore Windows' Swift Pair pop-up.
- **Devices idle-disconnect** after a bit of inactivity (observed on both the mouse and the
  controller). This is normal BT power-saving, not a bug -- `trust`ed devices should
  auto-reconnect on their own when next used, but the sections below matter every time they do.
- `/dev/input/eventN` numbers and the BLE `uhid` instance suffix are **not stable** across
  reconnects -- don't hardcode a specific event path anywhere; always re-resolve it (e.g. via
  `cat /proc/bus/input/devices`) if you need the exact node.

## The real blocker: the container's logind never sees the device

Pairing succeeding and the device node appearing in the container (confirmed via
`lxc exec tv -- cat /proc/bus/input/devices`) is **not enough** -- neither the mouse nor the
gamepad did anything on screen even once the device node was there, correctly permissioned,
and producing real events (confirmed with `cat /dev/input/eventN | xxd` while moving the
mouse: genuine `EV_REL` deltas were flowing).

Root cause, found by checking `lxc exec tv -- loginctl seat-status seat0`: logind's device
list didn't include the Bluetooth device **at all**, despite `udevadm info` showing it
correctly tagged (`TAGS=:uaccess:seat:`, `ID_FOR_SEAT=...`). Wayland compositors (KWin
included) acquire input devices through **logind's `TakeDevice` API**, not by opening
`/dev/input/eventN` directly -- so whatever logind doesn't know about, KWin can't see either,
regardless of file permissions being fine.

Why logind doesn't know: it builds its device list via a **one-time udev enumeration at its
own startup**, and then relies on **live netlink uevent broadcasts** for anything that shows
up afterward. The kernel does **not** deliver uevent netlink broadcasts into a container's
network namespace -- this is a hard kernel-level container boundary, not a bug in this setup,
and it's the same reason the container's own `systemd-udevd` is deliberately masked (see
`setup.sh`). It also explains why GPU/audio devices "just worked": they were already present
in `/dev` at the very first instant the container ever booted, so logind's one-time scan
caught them. A Bluetooth device reconnecting even a few seconds after boot loses that race
every time, including after a full container restart (BT reconnection timing isn't
synchronized with logind's startup at all).

**The fix (current, 2026-11-13): `tv-udev-forward`** -- see the next section. What follows
directly below is the *original* workaround (restart logind + KWin), kept for the record; it
was replaced because restarting KWin kills every running app on each BT (re)connect.

1. `lxc exec tv -- systemctl restart systemd-logind` -- forces a fresh enumeration, now that
   the device is actually present. Confirmed via `loginctl seat-status seat0` listing it
   afterward.
2. KWin was already running and had already done its own one-time device acquisition from
   logind *before* step 1, so it still doesn't have the device. It needs restarting too.
   `systemctl restart tv-session` does **not** actually restart the real `kwin_wayland`
   process (observed: same PID, same start time, before and after) -- some quirk of how
   `plasma-bigscreen-wayland`'s process tree and `kwin_wayland_wrapper` interact means the
   service-level restart doesn't propagate down to it. Instead, find and signal it directly:
   ```bash
   PID=$(lxc exec tv -- pgrep -f 'kwin_wayland --wayland-fd' | head -1)
   lxc exec tv -- kill "$PID"   # SIGTERM, not -9
   ```
   `kwin_wayland_wrapper` notices it exited and relaunches it fresh, which re-acquires devices
   from logind's now-correct list. **Use a plain SIGTERM, not `-9`**: a `kill -9` was observed
   to leave the display briefly black until the next full container restart, presumably from
   killing it mid-frame/mid-DRM-state rather than letting it exit cleanly.

### Current fix: `tv-udev-forward` (live hotplug, no restarts)

`files/host/tv-udev-forward` (host service `tv-udev-forward.service`, installed by
`00-host.sh`) follows `udevadm monitor --udev` on the host and, for every Bluetooth input
`add`/`remove` (`ID_BUS=bluetooth`, or a DEVPATH under `/bluetooth/` or BLE `/misc/uhid/`),
re-sends the same event **inside the container** in libudev's wire format on
`NETLINK_KOBJECT_UEVENT` group 2 (`lxc exec tv -- python3 -c ...`, as container root). The
container's logind, KWin/libinput and SDL accept it exactly like a real udevd broadcast and
pick the device up live. For `add` it first waits (up to 5 s) for LXD's `unix-hotplug` to
create the node in the container, so nothing tries to open a node that isn't there yet.

Verified 2026-11-13 with the Xbox controller (SDL path), MX Master 3S (KWin/libinput) and
MX Keys S: each worked within ~2 s of connecting, KWin kept the same PID, nothing restarted.
Proven along the way: sending from inside the container passes sd-device's credential check and
its BPF filters (subsystem hash + tag bloom), checked with filtered `udevadm monitor`s.

- Log: `journalctl -u tv-udev-forward` (one line per forwarded event).
- Devices already connected when the service/container starts aren't replayed automatically
  (a container boot enumerates them itself). Manual replay if ever needed:
  `sudo /usr/local/sbin/tv-udev-forward --replay-connected` (may duplicate a device the session
  already has).
- The old hook (`99-tv-bluetooth-input.rules` + `tv-bt-input-fixup`, which restarted logind and
  KWin) was deleted on 2026-11-13; `00-host.sh` removes any leftover copy from the host. It's in
  git history (before commit "tv: delete the old BT input hook") if ever needed.

In practice: turn a paired/trusted BT device on, it works within a couple of seconds. If it
doesn't, check the journal above first.

### Controller stops navigating while Jellyfin/Steam is open (not a hotplug bug)

`plasma-bigscreen-inputhandler` stops translating the controller into navigation **whenever any
other process has the controller open** (`AutoSuppressInput`, default on, source
`inputhandler/sdlcontroller.cpp`: `m_autoSuppressInput && hasOtherProcesses()`) -- regardless of
which window has focus. "Home" only hides the app, which keeps the device open (Steam always does
while running), so navigation stays dead on the home screen; the Home button itself still works.
**Fix: KWin script `tv-controller-handback`** (`files/container/kwin/`, pushed by `01-container.sh`
to `/usr/share/kwin/scripts/`, enabled in `/etc/xdg/kwinrc [Plugins]`). It drives the input
handler's own D-Bus switch `begin/endIgnoreSuppression` (the one the Home overlay uses while open)
from the active window: home screen / Bigscreen shell active -> ignore suppression (controller
navigates Bigscreen, re-asserted every 1.5 s because the overlay clears the single flag when it
closes); any app window active -> release (the app owns the controller again). So you can leave
a game, use the home screen, and switch back via Home > Tasks. Log lines:
`lxc exec tv -- journalctl | grep tv-controller-handback`.

Without it: **quit** the app (Steam: Power > Exit Steam; or Home > Tasks > hold A ~1 s on the app).
Turning `AutoSuppressInput` off (`~/.config/plasma-bigscreen-inputhandlerrc`, `[General]`) would
double every press inside Steam/games, so it stays on.

### Jellyfin (jellyfin-desktop 2.0) with the controller

Working setup (2026-11-13): Jellyfin's **web UI** drives the controller itself (browser Gamepad API,
its `gamepadtokey.js`), with **Settings > Display > Layout = TV** and **Settings > Controls > Enable
gamepad** on. Gotchas found on the way:
- The app's native controller path is useless here: its JS bridge (`window.NativeShell`) never
  reaches the page (log: `ApiClient appName: Jellyfin Web`, `Web Client has not connected, handling
  input in host instead`), so native actions are dropped. Likely the Qt mismatch on Arch
  (qt6-base 6.12 vs qt6-webengine 6.11) or the newer server web client. `sdlEnabled` was set to
  `false` in the profile's `jellyfin-desktop.conf` (backup `.bak-sdl`); it made no difference.
  The "No match for: ..." debug lines are logged on every lookup, even successful ones.
- **Restart Jellyfin after switching to TV layout.** jellyfin-web only attaches its
  scroll-on-focus handler at page load when TV layout is already active (`scrollManager.js`), so
  switching live leaves rows that don't scroll. The TV layout's header bar looks broken (legacy
  layout); cosmetic.

Memory: Steam (~2.7 GB) + a game + the YouTube app OOM-killed Steam at the old 4 GiB container
limit (2026-11-13); now 6 GiB (`CT_MEMORY` in `lib.sh`).

## The gamepad's extra layer: `uinput`

The EasySMX D10 needed everything above the mouse did, **plus** one more thing, because a
gamepad's raw buttons don't drive Plasma Bigscreen's QML navigation on their own -- a
separate daemon (`plasma-bigscreen-inputhandler`, SDL-based, already present and
autostarting as a per-session systemd unit) is responsible for translating controller
buttons into arrow-key-style navigation.

Detection and translation are genuinely separate layers, and it's worth checking both when a
gamepad "does nothing":

- **Detection**: confirmed working independently of everything else in this doc -- the
  journal (`journalctl` in the container, grep for `inputhandler`) showed live
  `Button event: N pressed: true/false` lines exactly matching real button presses, logged by
  the systemd user unit `app-org.kde.plasma.bigscreen.inputhandler@*.service`. This part uses
  SDL reading the evdev node directly and was unaffected by whether logind knew about the
  device.
- **Injection**: `/dev/uinput` -- the device a process uses to *create* a new virtual input
  device (distinct from the `unix-hotplug input` device, which only exposes *existing*
  hardware) -- **did not exist in the container at all**. Without it, the input handler can
  detect button presses but has no way to actually inject the resulting key events into the
  session. Fixed by adding it as an LXD device (now in `01-container.sh`):
  ```bash
  add_dev uinput unix-char source=/dev/uinput path=/dev/uinput gid="$GID_INPUT" mode=0660
  ```
  (Host's own `/dev/uinput` is `root:root 0600` -- LXD sets its own gid/mode on the
  container-side node independently of that, same as the GPU/audio/input devices.)

Running `plasma-bigscreen-inputhandler` manually to debug it needs
`PLASMA_PLATFORM=mediacenter` in its environment (it exits immediately with `Not running in
Plasma Bigscreen, exiting` otherwise) -- the real session sets this via
`plasma-bigscreen-common-env`, sourced by `/usr/bin/plasma-bigscreen-wayland` before it execs
`startplasma-wayland`.

**Status (2026-11-13)**: on-screen navigation with the Xbox controller confirmed end-to-end,
hotplugged live via `tv-udev-forward`.

## Debugging tools that were useful

- `cat /proc/bus/input/devices` (host and `lxc exec tv -- cat ...`) -- is the device node
  there at all, host side and container side.
- `cat /dev/input/eventN | xxd` (as root, briefly, with a `timeout`) -- is the raw hardware
  link actually delivering events, independent of anything compositor-side.
- `lxc exec tv -- loginctl seat-status seat0` -- does logind actually know about the device.
  This was the single most useful command in the whole investigation.
- `lxc exec tv -- ls -la /proc/<kwin_pid>/fd/ | grep event` -- does KWin actually have the
  device file descriptor open. More reliable than hunting for log lines, since KWin's
  `QT_LOGGING_RULES` env var set via the systemd unit's `Environment=` did **not** propagate
  down to the actual `kwin_wayland` process in testing (checked via
  `/proc/<pid>/environ`) -- worth knowing if you go looking for verbose KWin logs again.
- `busctl --user introspect/call org.kde.kdeconnect ...` -- for KDE Connect specifically,
  `kdeconnect-cli` doesn't expose everything; the D-Bus device object
  (`/modules/kdeconnect/devices/<id>`) has `isPairRequestedByPeer`/`acceptPairing` etc. Useful
  for accepting a phone pairing request without needing a working input device on the TV
  itself yet (a chicken-and-egg problem the first time through this).
