#!/usr/bin/env bash
# Optional TV apps from the AUR, built inside the `tv` container. Run as alan (group lxd) or root, after 01-container.sh.
# Idempotent: skips packages already installed. Uses a throwaway `builder` user (makepkg refuses root; the
# container has no sudo) and removes it afterwards.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command_exists lxc || die "lxc missing"
lxc info "$CT" >/dev/null 2>&1 || die "container $CT missing (run 01-container.sh first)"

aur_install() {  # aur_install <aur-package> <pacman deps...>
  local pkg="$1"; shift
  if ct pacman -Q "$pkg" >/dev/null 2>&1; then log "$pkg already installed"; return 0; fi
  log "Building $pkg from the AUR"
  ct pacman -S --noconfirm --needed base-devel git "$@"
  ct id builder >/dev/null 2>&1 || ct useradd -m builder
  ct su builder -c "cd ~ && rm -rf aur && mkdir aur && cd aur && curl -sfL https://aur.archlinux.org/cgit/aur.git/snapshot/${pkg}.tar.gz | tar xz && cd ${pkg} && makepkg --noconfirm -f"
  ct bash -c "pacman -U --noconfirm /home/builder/aur/${pkg}/${pkg}-[0-9]*.pkg.tar.zst"
}

# Jellyfin Desktop (Qt + mpv). Web UI; poor remote navigation on Bigscreen, kept as a fallback.
aur_install jellyfin-desktop cmake ninja python mpv mpvqt libcec sdl2 p8-platform protobuf qt6-declarative qt6-webengine
# VacuumTube: YouTube's TV interface in Electron. Works very well with a remote/controller.
aur_install vacuumtube-bin gtk3 nss alsa-lib libnotify libxss libxtst xdg-utils at-spi2-core util-linux-libs libsecret

# Launcher overrides (in /usr/local/share so package updates don't clobber them):
#  - Jellyfin Desktop: start in TV mode, fullscreen.
#  - VacuumTube: Electron falls back to X11 and exits unless Wayland is forced.
ct install -d /usr/local/share/applications
ct_push container/applications/org.jellyfin.JellyfinDesktop.desktop /usr/local/share/applications/org.jellyfin.JellyfinDesktop.desktop
ct_push container/applications/rocks.shy.VacuumTube.desktop        /usr/local/share/applications/rocks.shy.VacuumTube.desktop

ct userdel -r builder 2>/dev/null || true
log "Done. Apps appear on the Bigscreen home screen after the next session start."
