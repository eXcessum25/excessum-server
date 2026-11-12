#!/usr/bin/env bash
# SDDM as the display manager, autologin straight into Plasma Bigscreen as tv.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

[[ -f /usr/share/wayland-sessions/plasma-bigscreen-wayland.desktop ]] \
  || die "plasma-bigscreen-wayland session missing (run 01-packages.sh)"

install_file sddm/10-tv-autologin.conf /etc/sddm.conf.d/10-tv-autologin.conf

current_dm="$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)"
if [[ -n "$current_dm" && "$current_dm" != */sddm.service ]]; then
  die "another display manager is enabled ($current_dm) -- disable it first"
fi
# Debian's DM tooling reads this to know which display manager is the default.
echo /usr/bin/sddm > /etc/X11/default-display-manager
systemctl enable sddm.service
systemctl set-default graphical.target

log "SDDM enabled with autologin -> $TV_USER / plasma-bigscreen-wayland"
echo "It starts at the next boot. To start it now without rebooting: systemctl start sddm"
echo "(The logind power-key change from 04-lockdown.sh also needs a reboot.)"
