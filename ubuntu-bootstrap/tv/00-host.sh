#!/usr/bin/env bash
# Host side, as root: LXD, firewall, logind power keys. Nothing KDE-related touches the host.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

# ── LXD ───────────────────────────────────────────────────────────────────────
if ! snap list lxd >/dev/null 2>&1; then
  log "Installing LXD (snap)"
  snap install lxd --channel=5.21/stable
fi
usermod -aG lxd "$PRIMARY_USER"
if lxc network show "$LXD_BRIDGE" >/dev/null 2>&1; then
  log "LXD already initialised ($LXD_BRIDGE exists)"
else
  log "lxd init --preseed"
  lxd init --preseed < "${FILES}/host/lxd-preseed.yaml"
fi

# ── ufw: what the container may reach on the host ─────────────────────────────
# NB: ubuntu-bootstrap/01-ufw.sh does `ufw --force reset` -- re-run this script after it.
log "ufw rules for $LXD_BRIDGE"
ufw allow in on "$LXD_BRIDGE" to any port 67 proto udp comment 'tv container: DHCP'
ufw allow in on "$LXD_BRIDGE" to any port 53 comment 'tv container: DNS'
ufw allow in on "$LXD_BRIDGE" to any port 8096 proto tcp comment 'tv container: Jellyfin'
for ifc in enp3s0 wlp2s0; do
  ufw route allow in on "$LXD_BRIDGE" out on "$ifc" comment 'tv container: internet'
  # Reverse direction: lets a phone on the LAN reach KDE Connect (remote keyboard/trackpad for
  # the tv session). The actual address rewrite (LAN device -> this host's own IP -> the
  # container) is a DNAT rule in tv-container-firewall.nft; this just permits the forward.
  ufw route allow in on "$ifc" out on "$LXD_BRIDGE" to any port 1716 proto tcp comment 'tv container: KDE Connect from LAN'
  ufw route allow in on "$ifc" out on "$LXD_BRIDGE" to any port 1716 proto udp comment 'tv container: KDE Connect from LAN'
done

# ── nftables: no route to Docker-published ports ──────────────────────────────
install_file host/tv-container-firewall.nft /etc/nftables.d/tv-container.nft
nft -c -f /etc/nftables.d/tv-container.nft || die "nft syntax check failed"
install_file host/tv-container-firewall.service /etc/systemd/system/tv-container-firewall.service
systemctl daemon-reload
systemctl enable tv-container-firewall.service
systemctl restart tv-container-firewall.service

# ── power keys on the remote must not power off the server ────────────────────
# Takes effect at the next reboot (restarting logind on a live box isn't worth the risk).
install_file host/logind-tv-keys.conf /etc/systemd/logind.conf.d/50-tv-keys.conf

# ── auto-fixup when a Bluetooth input device (re)connects to the tv container ──
# See tv-bt-input-fixup for the why. This is what makes BT mouse/controller reconnects work
# without a manual logind-restart + kwin-respawn dance every single time.
install_file host/tv-bt-input-fixup /usr/local/sbin/tv-bt-input-fixup 755
install_file host/99-tv-bluetooth-input.rules /etc/udev/rules.d/99-tv-bluetooth-input.rules
udevadm control --reload-rules

log "Host side done. Next, as ${PRIMARY_USER} (log out/in first if just added to group lxd): ./01-container.sh"
