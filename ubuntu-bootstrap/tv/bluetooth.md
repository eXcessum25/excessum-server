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

**The fix** (confirmed working for the mouse, should generalize to any BT input device):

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

This two-step dance is now **automated** -- see below.

### Automated: `tv-bt-input-fixup`

`files/host/99-tv-bluetooth-input.rules` (installed as
`/etc/udev/rules.d/99-tv-bluetooth-input.rules` by `00-host.sh`) fires on every
`ACTION=="add"` Bluetooth input event *on the host* (the host, unlike the container, gets
these events fine) and schedules `files/host/tv-bt-input-fixup` via
`systemd-run --on-active=2s` -- the 2s delay both debounces (one physical BT connect can emit
more than one `ADD`; a second trigger within the window just hits "unit already exists" and
is ignored) and gives BLE GATT service discovery a moment to settle. The script does exactly
the two steps above. Its log is `/var/log/tv-bt-input-fixup.log` on the host.

In practice: turn a paired/trusted BT device on, wait ~2-3 seconds, it should just work. If it
doesn't, check that log first.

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

**Status as of writing**: detection confirmed working, `uinput` gap fixed and persisted into
`01-container.sh`, and the logind/kwin fixup above (which the gamepad needs just as much as
the mouse) is now automatic via `tv-bt-input-fixup`. Re-verify actual on-screen navigation
with the controller works end-to-end next time it's reconnected -- the mouse was the one
explicitly confirmed working after all pieces were in place; the controller's final
confirmation got lost in the back-and-forth of fixing several things at once.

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
