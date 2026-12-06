#!/bin/sh
# Run by gluetun (VPN_PORT_FORWARDING_UP_COMMAND) every time Proton hands it a forwarded port: $1 = the port.
# Points qBittorrent at it. gluetun and qBittorrent share one network namespace, so 127.0.0.1:8085 is qBittorrent's
# WebUI, and "bypass authentication for clients on localhost" is enabled in qBittorrent, so no password is needed.
#
# gluetun starts BEFORE qBittorrent (qBittorrent waits for gluetun to be healthy), so qBittorrent is often not up yet
# when the port arrives. Retry for ~5 minutes with plain options only (gluetun's wget may be busybox, which lacks
# --retry-connrefused / --tries). A qBittorrent that starts later keeps the port once it is set (saved in its config).
PORT="$1"
[ -n "$PORT" ] || { echo "qbit-port: no port given"; exit 1; }
i=0
while [ "$i" -lt 60 ]; do
  i=$((i+1))
  if wget -q -T 5 -O /dev/null \
       --post-data "json={\"listen_port\":${PORT},\"current_network_interface\":\"\"}" \
       http://127.0.0.1:8085/api/v2/app/setPreferences; then
    echo "qbit-port: qBittorrent listen_port set to ${PORT} (attempt ${i})"
    exit 0
  fi
  sleep 5
done
echo "qbit-port: gave up after 60 attempts; qBittorrent never accepted port ${PORT}"
exit 1
