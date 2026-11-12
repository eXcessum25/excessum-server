#!/usr/bin/env bash
# Shared settings for ubuntu-bootstrap/tv/*.sh
# shellcheck source=../../lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/common.sh"

TV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="${TV_DIR}/files"
# The scripts run `sudo -u tv ...` checks; tv can't enter /srv (where this repo lives).
cd /

# Fixed ids, same reasoning as hermes (00-user.sh there): never let useradd auto-pick.
# 2001 is also hard-coded in files/nftables/tv-lockdown.nft and the slice drop-in path.
TV_USER="tv"
TV_UID=2001
TV_GID=2001
TV_HOME="/home/tv"
HERMES_UID=2000

# Where Alan sees tv's home (bindfs mirror, see 03-alan-access.sh)
ALAN_MOUNT="/home/${PRIMARY_USER}/tv-home"

# KDE neon archive signing key ("Neon CI"), checked before it's trusted.
NEON_KEY_URL="https://archive.neon.kde.org/public.key"
NEON_KEY_FPR="444DABCF3667D0283F894EDDE6D4736255751E5D"

# --no-install-recommends set, dry-run resolved against this host on 2026-11-12
# (~445 new packages). Recommends would add sssd, fprintd, gnome-keyring, all Xorg video
# drivers, systemsettings etc. -- none wanted on a locked-down TV session.
TV_PACKAGES=(
  sddm
  plasma-bigscreen
  pipewire-audio wireplumber rtkit          # HDMI audio
  xdg-desktop-portal-kde                    # Flatpak apps need a portal
  qt6-qpa-plugins libqt6sql6-sqlite         # Qt platform plugins, KActivities DB
  kscreen                                   # display/resolution handling
  plasma-keyboard qt6-virtualkeyboard-plugin  # on-screen keyboard (remote-only use)
  kdeconnect                                # phone-as-remote
  bluez                                     # Bluetooth remotes / gamepads
  flatpak
  bindfs                                    # Alan's mirror of /home/tv
  acl
)

install_file() {  # install_file <src under files/> <dest> [mode]
  local src="${FILES}/$1" dest="$2" mode="${3:-644}"
  [[ -f "$src" ]] || die "missing $src"
  if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
    log "unchanged: $dest"
    return 0
  fi
  [[ -f "$dest" ]] && backup_file "$dest"
  install -D -m "$mode" "$src" "$dest"
  log "installed: $dest"
}
