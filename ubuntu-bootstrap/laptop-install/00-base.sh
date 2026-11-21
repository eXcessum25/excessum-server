#!/usr/bin/env bash
# Base install for the TV/gaming laptop (Dell Latitude 5300, Arch). Runs ON THE LAPTOP as root, from a copy of this directory:
#   scp -r ubuntu-bootstrap/laptop-install root@192.168.1.252:/root/ && ssh root@192.168.1.252 /root/laptop-install/00-base.sh
# Idempotent. Prerequisites (done by hand/earlier, see README.md): Arch installed, networkd/NetworkManager up, sshd, multilib enabled.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
F="$HERE/files"
log() { echo "[laptop-install] $*"; }

log "Updating the system"
pacman -Syu --noconfirm

log "Plasma Bigscreen, SDDM, audio, Intel graphics"
pacman -S --noconfirm --needed \
  plasma-bigscreen sddm qt6-wayland xdg-desktop-portal-kde plasma-keyboard \
  pipewire pipewire-pulse pipewire-alsa wireplumber \
  mesa vulkan-intel intel-media-driver libva-utils \
  noto-fonts noto-fonts-emoji breeze breeze-icons \
  7zip unrar git base-devel curl

log "tv user (no password, no sudo)"
id tv >/dev/null 2>&1 || useradd -m -G video,input,audio,render tv
passwd -l tv >/dev/null

SESSION="$(basename "$(ls /usr/share/wayland-sessions/*bigscreen*.desktop | head -1)" .desktop)"
log "Autologin session: $SESSION"
install -d /etc/sddm.conf.d
sed "s/@SESSION@/${SESSION}/" "$F/sddm-autologin.conf" > /etc/sddm.conf.d/10-autologin.conf
systemctl enable sddm

log "Lid ignored; idle sleep configured via powerdevilrc"
install -D -m 644 "$F/logind-tv.conf" /etc/systemd/logind.conf.d/50-tv.conf
# Suspend stays allowed (idle sleep, wake by controller or WoL); hibernate is not wanted.
systemctl unmask sleep.target suspend.target >/dev/null 2>&1
systemctl mask hibernate.target hybrid-sleep.target suspend-then-hibernate.target >/dev/null 2>&1

log "KDE defaults (no lock screen, no blanking, on-screen keyboard)"
for f in powerdevilrc kscreenlockerrc kwinrc; do install -D -m 644 "$F/xdg/$f" "/etc/xdg/$f"; done

log "Done. Start with: systemctl start sddm   (or reboot). Check: journalctl -u sddm -b"
