#!/usr/bin/env bash
# Shared settings for ubuntu-bootstrap/tv/*.sh (Plasma Bigscreen in an Arch LXD container).
# shellcheck source=../lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

TV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="${TV_DIR}/files"

CT="tv"                                  # LXD container name
CT_IMAGE="images:archlinux"
LXD_BRIDGE="lxdbr0"                      # subnet in files/host/lxd-preseed.yaml
CT_USER="tv"                             # user inside the container
CT_UID=1000                              # == alan's host uid: the home mount is idmapped (shift=true),
                                         # so host 1000 <-> container 1000, no extra idmap config
CT_HOME_HOST="/home/${PRIMARY_USER}/tv-home"   # host dir mounted as /home/tv in the container
CT_ROMS_HOST="/srv/storage/media/roms"   # emulator ROMs (mergerfs pool), READ-ONLY at /home/tv/ROMs
CT_MEMORY="6GiB"                         # 4GiB OOM-killed Steam + a game + YouTube app (2026-11-13)
CT_CPU_PRIORITY=5                        # 0-10, default 10: the server's own work wins under load
CT_PROCESSES=2000

# Arch packages. Checked 2026-11-12: plasma-bigscreen 6.8.2, kwin 6.8.2, mesa 26.2.6. ~4 GB.
CT_PACKAGES=(
  plasma-bigscreen
  pipewire pipewire-pulse wireplumber     # HDMI audio
  mesa vulkan-intel intel-media-driver    # Alder Lake-N GL/Vulkan/VA-API
  qt6-wayland xdg-desktop-portal-kde
  plasma-keyboard                          # on-screen keyboard (Bigscreen ships none)
  noto-fonts noto-fonts-emoji breeze breeze-icons
)

ct() { lxc exec "$CT" -- "$@"; }

ct_push() {  # ct_push <src under files/> <dest in container> [mode]
  local src="${FILES}/$1" dest="$2" mode="${3:-644}"
  [[ -f "$src" ]] || die "missing $src"
  ct install -d "$(dirname "$dest")"
  lxc file push --quiet --mode "$mode" "$src" "${CT}${dest}"
  log "pushed: $dest"
}

install_file() {  # install_file <src under files/> <dest on host> [mode]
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
