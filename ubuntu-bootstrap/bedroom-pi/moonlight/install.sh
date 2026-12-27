#!/bin/bash
# Moonlight game streaming from the gaming PC (Sunshine). Run as root; safe to re-run.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# moonlight-qt from the official Moonlight apt repo (Cloudsmith).
if ! command -v moonlight-qt >/dev/null 2>&1; then
  curl -1sLf 'https://dl.cloudsmith.io/public/moonlight-game-streaming/moonlight-qt/setup.deb.sh' | bash
  apt-get install -y moonlight-qt
fi

install -m 755 "$D/files/pc-wake"            /usr/local/sbin/pc-wake
install -m 644 "$D/files/moonlight.service"  /etc/systemd/system/moonlight.service
systemctl daemon-reload

# Keep the controller live while Moonlight has no desktop focus on the console.
CONF="/home/pi/.config/Moonlight Game Streaming Project/Moonlight.conf"
if [ -f "$CONF" ]; then
  if grep -q '^backgroundgamepad=' "$CONF"; then
    sudo -u pi sed -i 's/^backgroundgamepad=.*/backgroundgamepad=true/' "$CONF"
  else
    sudo -u pi sed -i '/^\[General\]/a backgroundgamepad=true' "$CONF"
  fi
fi

cat <<'NOTE'
Moonlight installed. Two MANUAL steps (cannot be scripted):
  1. Pair: run `moonlight-qt pair pc` as pi, then enter the PIN in Sunshine on the PC.
  2. pc-wake holds the gaming PC's Wake-on-LAN MAC -- edit it if the PC changes.
The menu's "Gaming" tile launches Steam Big Picture via moonlight.service.
NOTE
