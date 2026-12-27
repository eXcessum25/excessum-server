#!/bin/bash
# Live TV + Radio for the bedroom box. Run as root; safe to re-run.
# Reuses the shared tv-channels app (mpv launcher + lua + radio.m3u) and wraps it
# in cage services that return to the menu on exit.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Install / refresh the shared tv-channels app (installs mpv script, launcher, radio.m3u).
bash "$D/../../laptop-install/files/tv-channels/install.sh"

install -m 755 "$D/files/tv-run"        /usr/local/sbin/tv-run
install -m 644 "$D/files/tv.service"    /etc/systemd/system/tv.service
install -m 644 "$D/files/radio.service" /etc/systemd/system/radio.service
systemctl daemon-reload
echo "Live TV + Radio installed (menu 'TV' and 'Radio' tiles). Channels come from Tuliprox."
