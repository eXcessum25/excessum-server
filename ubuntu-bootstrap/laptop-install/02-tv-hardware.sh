#!/usr/bin/env bash
# Wake-on-LAN, controller wake, and TV control (wake/sleep/input/volume) for the TV/gaming laptop.
# Runs ON THE LAPTOP as root, after 00-base.sh and 01-apps.sh. Idempotent. See README steps 12-32.
#
# Manual parts this script cannot do:
#   * BIOS (F2): Power Management > Wake on LAN/WLAN = "LAN Only" (not the PXE variant).
#   * TV: Power & Energy > Standby Mode > Network standby ON; developer options + USB debugging ON;
#         accept the "Allow USB debugging?" prompt once (Always allow) after the first `adb connect`.
#   * Edit TV_* values at the top of files/tv-control and files/tv-volume if the TV's IP/MAC change.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
F="$HERE/files"
log() { echo "[laptop-install] $*"; }

log "Packages: ethtool (WoL/EEE), android-tools (adb)"
pacman -S --noconfirm --needed ethtool android-tools >/dev/null

log "Wake-on-LAN (magic packet) on the wired connection, EEE off at boot"
CON="$(nmcli -t -f NAME,TYPE con show --active | awk -F: '$2=="802-3-ethernet"{print $1; exit}')"
[[ -n "$CON" ]] && nmcli con modify "$CON" 802-3-ethernet.wake-on-lan magic
install -m 644 "$F/eee-off.service" /etc/systemd/system/eee-off.service

log "Controller dongle may wake the laptop from suspend (PCH xHCI only, NOT the Thunderbolt one)"
install -m 644 "$F/90-usb-wake-pad.rules" /etc/udev/rules.d/90-usb-wake-pad.rules
udevadm control --reload; udevadm trigger --subsystem-match=usb --action=add

log "TV control: wake/sleep with the laptop, volume from L3/R3"
install -m 755 "$F/tv-control" /usr/local/bin/tv-control
install -D -m 755 "$F/tv-control-sleep-hook" /usr/lib/systemd/system-sleep/tv-control
install -m 644 "$F/tv-wake.service" /etc/systemd/system/tv-wake.service
install -m 755 "$F/50-tv-static-arp" /etc/NetworkManager/dispatcher.d/50-tv-static-arp
install -m 755 "$F/tv-volume" /usr/local/bin/tv-volume
install -m 644 "$F/tv-volume.service" /etc/systemd/system/tv-volume.service
systemctl daemon-reload
systemctl enable --now eee-off.service tv-wake.service tv-volume.service >/dev/null 2>&1 || true

log "TV keep-alive: key press every 5 min while the laptop is awake (TV powers off every ~4 h otherwise)"
install -m 755 "$F/tv-keepalive" /usr/local/bin/tv-keepalive
install -m 644 "$F/tv-keepalive.service" /etc/systemd/system/tv-keepalive.service
systemctl daemon-reload
systemctl enable --now tv-keepalive.service >/dev/null 2>&1 || true

log "Idle sleep: Bigscreen's blanket inhibition off, games (Steam/RetroArch) block sleep via tv-game-inhibit"
install -D -m 644 "$F/xdg/plasmabigscreenrc" /etc/xdg/plasmabigscreenrc
install -D -o tv -g tv -m 644 "$F/xdg/plasmabigscreenrc" /home/tv/.config/plasmabigscreenrc
install -m 755 "$F/tv-game-inhibit" /usr/local/bin/tv-game-inhibit
install -m 644 "$F/tv-game-inhibit.service" /etc/systemd/system/tv-game-inhibit.service
systemctl daemon-reload
systemctl enable --now tv-game-inhibit.service >/dev/null 2>&1 || true

log "Steam must stay in Big Picture: steam-bigpicture-guard restores it if the desktop client appears"
install -m 755 "$F/steam-bpm-guard" /usr/local/bin/steam-bpm-guard
install -m 644 "$F/steam-bigpicture-guard.service" /etc/systemd/system/steam-bigpicture-guard.service
systemctl daemon-reload
systemctl enable --now steam-bigpicture-guard.service >/dev/null 2>&1 || true

log "Hide junk apps from the Bigscreen home screen"
python3 "$F/hide-junk-apps.py"

log "Mute KDE device added/removed sounds (controller connect/disconnect noise; user config for tv)"
install -D -o tv -g tv -m 644 "$F/xdg/plasma_workspace.notifyrc" /home/tv/.config/plasma_workspace.notifyrc

log "VacuumTube: L3 must not mute the player (L3/R3 are the TV volume buttons)"
install -D -m 644 "$F/vacuumtube-no-l3-mute.py" /usr/local/share/vacuumtube-no-l3-mute.py
install -D -m 644 "$F/vacuumtube-no-l3.hook" /etc/pacman.d/hooks/vacuumtube-no-l3.hook
python3 /usr/local/share/vacuumtube-no-l3-mute.py || log "  VacuumTube not installed yet or changed; re-run after 01-apps.sh"

log "SSH key-only (only if root already has an authorized key, so a fresh box is never locked out)"
if [[ -s /root/.ssh/authorized_keys ]]; then
  install -m 644 "$F/sshd-key-only.conf" /etc/ssh/sshd_config.d/10-key-only.conf
  sshd -t && systemctl reload sshd
else
  log "  skipped: no /root/.ssh/authorized_keys yet; add your public key, then re-run this script"
fi

log "Done. Check: ethtool eno2 | grep Wake-on ; ethtool --show-eee eno2 | head -2 ; tv-control input ; journalctl -t tv-control -u tv-volume"
