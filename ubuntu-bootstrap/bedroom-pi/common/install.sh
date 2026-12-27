#!/bin/bash
# Shared base for the bedroom media box. Run as root; safe to re-run.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# cage = a Wayland kiosk compositor (hosts VacuumTube/Jellyfin/TV); seatd lets it
# lease the GPU on a bare console; wlr-randr pins the output mode; v4l-utils gives
# cec-ctl (TV standby); mpv plays TV + radio.
apt-get install -y seatd cage wlr-randr v4l-utils mpv python3 bluez

# seatd must be up for cage to take the DRM device without an X/logind seat.
systemctl enable --now seatd
for grp in video render input; do usermod -aG "$grp" pi || true; done

install -m 755 "$D/files/cage-exit-watch" /usr/local/sbin/cage-exit-watch

# Default ALSA output -> the TV over HDMI (vc4hdmi1 = HDMI-A-2).
# NOTE: port-specific. On a different HDMI socket this becomes vc4hdmi0 / card index 0 --
# check `aplay -l` and `/proc/asound/card*/eld*` and edit files/asoundrc to match.
install -m 644 -o pi -g pi "$D/files/asoundrc" /home/pi/.asoundrc

echo "Common base installed (seatd, cage, mpv, v4l-utils, HDMI audio, cage-exit-watch)."
echo "Controller: pair the Xbox pad over Bluetooth once (bluetoothctl) -- see README."
