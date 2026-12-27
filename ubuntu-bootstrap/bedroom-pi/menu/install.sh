#!/bin/bash
# Installs the bedroom media-box menu (the launcher "shell"). Run as root; safe to re-run.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# pygame drives the display directly on KMS/DRM (SDL2 kmsdrm).
apt-get install -y python3-pygame fonts-dejavu-core

install -d /usr/local/share/bedroom-menu
install -m 644 "$D/files/menu.py"            /usr/local/share/bedroom-menu/menu.py
install -m 755 "$D/files/tvbox"              /usr/local/sbin/tvbox
install -m 755 "$D/files/bedroom-sleep-now"  /usr/local/sbin/bedroom-sleep-now

install -m 440 "$D/files/sudoers-tvbox"      /etc/sudoers.d/tvbox
visudo -cf /etc/sudoers.d/tvbox

install -m 644 "$D/files/menu.service"       /etc/systemd/system/menu.service
systemctl daemon-reload

# Become the shell on tty1 instead of Kodi (Kodi may not be installed -- ignore).
systemctl disable --now kodi.service 2>/dev/null || true
systemctl enable menu.service

echo "Menu installed. Start it with:  systemctl start menu.service   (takes over tty1)"
