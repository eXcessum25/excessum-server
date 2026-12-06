#!/bin/sh
# Run by gluetun (VPN_PORT_FORWARDING_UP_COMMAND) every time Proton hands it a forwarded port: $1 = the port.
# Points qBittorrent at it. gluetun and qBittorrent share one network namespace, so 127.0.0.1:8085 is qBittorrent's
# WebUI, and "bypass authentication for clients on localhost" is enabled in qBittorrent, so no password is needed.
PORT="$1"
[ -n "$PORT" ] || { echo "qbit-port: no port given"; exit 1; }
echo "qbit-port: setting qBittorrent listen_port to $PORT"
wget -q -O- --retry-connrefused --tries=10 --waitretry=5 \
  --post-data "json={\"listen_port\":${PORT},\"current_network_interface\":\"\"}" \
  http://127.0.0.1:8085/api/v2/app/setPreferences && echo "qbit-port: done"
