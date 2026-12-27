#!/bin/bash
# Installs the Live TV (mpv + tv-channels.lua) launcher on the laptop. Run as root; safe to re-run.
set -euo pipefail
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
install -d /usr/local/share/tv-channels
install -m 644 "$D/tv-channels.lua" /usr/local/share/tv-channels/tv-channels.lua
install -m 644 "$D/radio.m3u" /usr/local/share/tv-channels/radio.m3u
install -m 755 "$D/tv-channels" /usr/local/bin/tv-channels
install -Dm 644 "$D/../applications/tv-channels.desktop" /usr/local/share/applications/tv-channels.desktop
update-desktop-database /usr/local/share/applications 2>/dev/null || true
echo "Live TV installed: /usr/local/bin/tv-channels (tile 'Live TV' on the home screen)"
