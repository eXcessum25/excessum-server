#!/bin/bash
# VacuumTube (YouTube Leanback for TV), run under cage. Run as root; safe to re-run.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="shy1132/VacuumTube"
ASSET="VacuumTube-arm64.deb"

if ! command -v vacuumtube >/dev/null 2>&1; then
  TMP="$(mktemp -d)"
  URL="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
        | grep -oE "https://[^\"]*/$ASSET" | head -1)"
  [ -n "$URL" ] || { echo "Could not find $ASSET in latest $REPO release" >&2; exit 1; }
  curl -fsSL -o "$TMP/$ASSET" "$URL"
  apt-get install -y "$TMP/$ASSET"
  rm -rf "$TMP"
fi

install -m 755 "$D/files/vacuumtube-run"      /usr/local/sbin/vacuumtube-run
install -m 644 "$D/files/vacuumtube.service"  /etc/systemd/system/vacuumtube.service
systemctl daemon-reload
echo "VacuumTube installed. Menu 'YouTube' tile launches it under cage at 1080p."
