# HDMI audio in the `tv` container

Why the TV showed a red-lined "Dummy Output" with no real sink, what actually fixed it, and
how we confirmed it's a container-specific bug rather than a hardware problem. Written after
a live debugging session (2026-11-12) -- see `bluetooth.md` for the unrelated (but similarly
container-shaped) input-device issues found the same day.

## Symptom

Plasma's audio settings showed only a "Dummy Output" -- no real sink at all, not just the
wrong one selected. `wpctl status` confirmed it: zero devices under `Audio > Devices`.

## It's not the hardware, and not a permissions problem

Every layer below PipeWire was checked and works perfectly, identically on the host and
inside the container:

- `aplay -l` / `amixer -c 1 info` -- correctly list and query both cards (`card 0: HID` --
  a USB audio/HID combo dongle, `card 1: PCH` -- the Intel HDMI/DP audio, exposing the
  physically-connected HDMI port as `device 3`).
- Raw `open()` on `/dev/snd/controlC1`, `/dev/snd/pcmC1D3p` etc, as the `tv` user -- succeeds.
- `/proc/asound/cards`, `/proc/asound/card1/pcm3p/info`, `/sys/class/sound/` -- all identical
  to the host.
- `udevadm info` on every `/dev/snd/*` node -- udev tags/properties match the host exactly.

So this was never a device-passthrough or ACL problem (compare: the Bluetooth input issue in
`bluetooth.md` *was* a passthrough/ACL-shaped problem). Something specific to **PipeWire's
own ALSA card-detection code** was the blocker.

## Root cause: WirePlumber's `monitor.alsa` is broken in this container

`journalctl`-level debugging (`WIREPLUMBER_DEBUG=3 wireplumber`, run manually) showed the
exact failure immediately after the ALSA monitor activates:

```
spa.alsa alsa-udev.c:741:process_card: ALSA card 0 unavailable (No such device): it is ignored
spa.alsa alsa-udev.c:741:process_card: ALSA card 1 unavailable (No such device): it is ignored
```

Reading PipeWire's actual source for `process_card()`: this isn't a real kernel `ENODEV` --
it's a value the code returns *itself* when it scans `/dev/snd` (via `opendir`/`readdir`) and
counts zero usable PCM devices for a card. Every individual thing that scan should see
(directory listing, `/proc/asound/cardN/pcmXYz/info`, udev devlinks under `by-path`/`by-id`)
checked out fine when inspected directly -- and yet the aggregate count still came back zero
every time, on every restart, for both cards simultaneously.

**Confirmed container-specific, not a hardware or version-independent PipeWire bug**: ran the
exact same ALSA monitor code directly on the **host** (temporarily `apt install`ing
`pipewire`+`wireplumber`, started by hand, not as a service, removed again after) against the
same hardware. It activated with zero errors -- no "unavailable" message at all. (Caveat:
Ubuntu's host-side version, 1.0.5/0.4.17, is older than the container's Arch-packaged
1.6.11/0.5.19, and uses the old Lua-script config generation rather than the newer `.conf`
one -- so this isn't a perfectly clean A/B, but it's a real, meaningful data point in one
direction.)

This matches a known pattern for LXC/LXD specifically, independently documented by
[speakerphone-assist](https://github.com/RobertasTa/speakerphone-assist) (a Proxmox-LXC
project hitting the identical class of issue): *"containers have no udev, so PipeWire cannot
discover the card by itself."*

## The fix: a static node, bypassing `monitor.alsa` entirely

Define the sink manually via `context.objects` in a `pipewire.conf.d` drop-in, instead of
relying on the broken autodetection:

```
# ~tv/.config/pipewire/pipewire.conf.d/99-tv-hdmi-sink.conf
context.objects = [
    { factory = "adapter"
      args = {
          factory.name     = "api.alsa.pcm.sink"
          node.name        = "alsa_output.hdmi0"
          node.description = "HDMI 0"
          media.class      = "Audio/Sink"
          api.alsa.path    = "hw:1,3"
          audio.format     = "S16LE"
          audio.rate       = 48000
          audio.channels   = 2
          audio.position   = [ "FL", "FR" ]
          priority.session = 2000
      }
    }
]
```

**The detail that actually made it work**: `factory = "adapter"`, **not**
`factory = "spa-node-factory"`. The first attempt used `spa-node-factory` (matching some
examples found online) -- it did create a node object (visible in `wpctl status`), but with
**zero audio ports**, so nothing could ever connect to it (`pw-play`/`pw-link` both failed
with "no target node available"). Swapping to the `adapter` factory -- which wraps the same
underlying SPA node but also handles format negotiation and port creation -- fixed it
immediately; ports appeared (`alsa_output.hdmi0:monitor_FL/FR`), the sink became linkable, and
`pw-play` worked.

This is now installed by the bootstrap scripts (`01-container.sh` pushes
`files/container/pipewire/99-tv-hdmi-sink.conf`, `setup.sh` installs it into the `tv` user's
config at first boot), so a fresh container rebuild gets working audio without repeating this.

## Known gap

`hw:1,3` is hardcoded (card 1, device 3 -- the first HDMI port, physically connected to the
TV). If the card/device numbers ever change -- e.g. after adding or removing another USB
audio device -- re-check with `aplay -l` and update
`files/container/pipewire/99-tv-hdmi-sink.conf` accordingly.

## Debugging tools that were useful

- `aplay -l`, `amixer -c <N> info` -- confirm the ALSA layer itself is healthy, independent
  of PipeWire. (Needed `pacman -S alsa-utils` first -- not installed by default.)
- `WIREPLUMBER_DEBUG=3 wireplumber` run manually (stop the real service first, same command
  with `XDG_RUNTIME_DIR`/`DBUS_SESSION_BUS_ADDRESS` set to the real session's values) -- this
  is what actually surfaced the `process_card` failure; the systemd journal didn't show it at
  default verbosity.
- `wpctl status`, `pw-link -o`, `pw-cli create-node ... / pw-play --target=...` -- for
  checking whether a node exists at all vs. whether it has usable, linkable ports. A node can
  exist and still be completely unusable if it has no ports -- `wpctl status` alone won't
  tell you that; check `pw-link -o` too.
