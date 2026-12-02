#!/usr/bin/env bash
# Apps for the TV/gaming laptop: Steam, RetroArch (+cores), ES-DE, VacuumTube, Jellyfin Desktop. Runs ON THE LAPTOP as root, after 00-base.sh.
# Idempotent. Mirrors ../tv/02-apps.sh and ../tv/03-emulators.sh (the container versions) minus container-only workarounds.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
F="$HERE/files"
log() { echo "[laptop-install] $*"; }

log "Steam (needs multilib), RetroArch + cores, archive tools"
pacman -S --noconfirm --needed steam lib32-mesa lib32-vulkan-intel lib32-pipewire lib32-libpulse ttf-liberation \
  retroarch retroarch-assets-ozone libretro-core-info libretro-snes9x libretro-nestopia libretro-mupen64plus-next libretro-beetle-psx-hw \
  7zip unrar mame-tools rsync

log "RetroArch joypad profiles (Arch does not package them; without them a pad is 'not configured')"
su tv -s /bin/bash -c 'cd /tmp && curl -sfL -o autoconfig.zip https://buildbot.libretro.com/assets/frontend/autoconfig.zip && mkdir -p ~/.config/retroarch/autoconfig && 7z x -y -bso0 -o$HOME/.config/retroarch/autoconfig autoconfig.zip'

log "Build dependencies for the AUR apps"
pacman -S --noconfirm --needed base-devel git cmake ninja make pkgconf python \
  mpv mpvqt libcec sdl2 p8-platform protobuf qt6-declarative qt6-webengine \
  gtk3 nss alsa-lib libnotify libxss libxtst xdg-utils at-spi2-core util-linux-libs libsecret \
  bluez-libs curl ffmpeg freetype2 gettext harfbuzz icu libgit2 poppler pugixml glu \
  libjpeg-turbo openexr openjpeg2 libwebp libraw libtiff jxrlib

id builder >/dev/null 2>&1 || useradd -m builder
for pkg in freeimage emulationstation-de jellyfin-desktop vacuumtube-bin; do
  if pacman -Q "$pkg" >/dev/null 2>&1; then log "$pkg already installed"; continue; fi
  log "Building $pkg from the AUR"
  su builder -c "cd ~ && rm -rf aur-$pkg && mkdir aur-$pkg && cd aur-$pkg && curl -sfL https://aur.archlinux.org/cgit/aur.git/snapshot/$pkg.tar.gz | tar xz && cd $pkg && MAKEFLAGS=-j6 makepkg --noconfirm -f"
  pacman -U --noconfirm /home/builder/aur-$pkg/$pkg/$pkg-[0-9]*.pkg.tar.zst
done
userdel -r builder 2>/dev/null || true

log "Launcher overrides (in /usr/local/share so package updates don't clobber them)"
install -d /usr/local/share/applications
install -m 644 "$F/applications/org.jellyfin.JellyfinDesktop.desktop" /usr/local/share/applications/
install -m 644 "$F/applications/rocks.shy.VacuumTube.desktop" /usr/local/share/applications/
bash "$F/tv-channels/install.sh"   # Live TV (mpv + channel menu for Tuliprox)
sed 's#^Exec=/usr/bin/steam %U#Exec=/usr/bin/steam -gamepadui %U#' /usr/share/applications/steam.desktop > /usr/local/share/applications/steam.desktop

log "RetroArch config for the tv user: combos without Start (Bigscreen owns Start/Guide): menu L2+R2, quit L3+R3"
su tv -s /bin/bash -c '
mkdir -p ~/.config/retroarch/{saves,states,system,playlists}
C=~/.config/retroarch/retroarch.cfg; touch $C
set_cfg() { if grep -q "^$1 = " "$C"; then sed -i "s/^$1 = .*/$1 = \"$2\"/" "$C"; else echo "$1 = \"$2\"" >> "$C"; fi; }
set_cfg video_fullscreen true
set_cfg menu_driver ozone
set_cfg input_menu_toggle_gamepad_combo 10
set_cfg input_quit_gamepad_combo 2'
log "KWin script tv-controller-handback: hands the controller back to Bigscreen's input handler (see tv/bluetooth.md, AutoSuppressInput)"
install -d /usr/share/kwin/scripts/tv-controller-handback/contents/ui
install -m 644 "$F/kwin/tv-controller-handback/metadata.json" /usr/share/kwin/scripts/tv-controller-handback/
install -m 644 "$F/kwin/tv-controller-handback/contents/ui/main.qml" /usr/share/kwin/scripts/tv-controller-handback/contents/ui/
kwriteconfig6 --file /etc/xdg/kwinrc --group Plugins --key tv-controller-handbackEnabled true
log "Done."
