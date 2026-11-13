#!/usr/bin/env bash
# Retro emulators in the `tv` container: RetroArch (+ cores) with ES-DE as the TV frontend.
# Run as alan (group lxd) or root, after 01-container.sh. Idempotent. NOT re-run end-to-end by Hermes; built up step by step on 2026-11-13.
#
# ROMs: host /srv/storage/media/roms is mounted READ-ONLY at /home/tv/ROMs (device `roms`), so nothing here writes there:
#  - RetroArch saves/states live in ~tv/.config/retroarch/{saves,states}
#  - SNES ROMs have no file extension, so we generate RetroArch playlists and ES-DE symlinks (~tv/ES-DE/ROMs/snes/*.smc)
# PlayStation is NOT set up yet: the games are 7z/rar/zip and need a writable folder to unpack to (see tv-container notes).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
command_exists lxc || die "lxc missing"
lxc info "$CT" >/dev/null 2>&1 || die "container $CT missing (run 01-container.sh first)"

log "RetroArch + cores (SNES, NES, N64, PS1), archive tools"
ct pacman -S --noconfirm --needed retroarch retroarch-assets-ozone libretro-core-info \
  libretro-snes9x libretro-nestopia libretro-mupen64plus-next libretro-beetle-psx-hw 7zip unrar mame-tools

# Joypad profiles: Arch doesn't package them, and without them RetroArch ignores the pad ("not configured").
ct su tv -s /bin/bash -c 'cd /tmp && curl -sfL -o autoconfig.zip https://buildbot.libretro.com/assets/frontend/autoconfig.zip && mkdir -p ~/.config/retroarch/autoconfig && 7z x -y -bso0 -o$HOME/.config/retroarch/autoconfig autoconfig.zip'

# Playlists + base config (only writes retroarch.cfg if it doesn't exist)
lxc file push --quiet --mode 644 "${FILES}/container/emulators/ra-playlists.py" "${CT}/tmp/ra-playlists.py"
ct su tv -s /bin/bash -c 'python3 /tmp/ra-playlists.py'
# Bigscreen takes the Start button (and the Guide button), so use combos without Start. RetroArch must be closed (it rewrites the file on exit).
ct su tv -s /bin/bash -c '
C=~/.config/retroarch/retroarch.cfg
set_cfg() { if grep -q "^$1 = " "$C"; then sed -i "s/^$1 = .*/$1 = \"$2\"/" "$C"; else echo "$1 = \"$2\"" >> "$C"; fi; }
set_cfg input_menu_toggle_gamepad_combo 10   # L2+R2: open the menu in a game
set_cfg input_quit_gamepad_combo 2           # L3+R3: quit RetroArch'

# ES-DE needs freeimage (AUR) and is itself AUR. Both built by a throwaway user.
ct pacman -S --noconfirm --needed base-devel git cmake make pkgconf bluez-libs curl ffmpeg freetype2 gettext harfbuzz icu \
  libgit2 poppler pugixml sdl2 glu libjpeg-turbo openexr openjpeg2 libwebp libraw libtiff jxrlib
ct id builder >/dev/null 2>&1 || ct useradd -m builder
for pkg in freeimage emulationstation-de; do
  if ct pacman -Q "$pkg" >/dev/null 2>&1; then log "$pkg already installed"; continue; fi
  log "Building $pkg from the AUR (ES-DE takes ~10 min on the N150)"
  ct su builder -c "cd ~ && rm -rf aur-$pkg && mkdir aur-$pkg && cd aur-$pkg && curl -sfL https://aur.archlinux.org/cgit/aur.git/snapshot/$pkg.tar.gz | tar xz && cd $pkg && MAKEFLAGS=-j3 makepkg --noconfirm -f"
  ct bash -c "pacman -U --noconfirm /home/builder/aur-$pkg/$pkg/$pkg-[0-9]*.pkg.tar.zst"
done
ct userdel -r builder 2>/dev/null || true

lxc file push --quiet --mode 644 "${FILES}/container/emulators/esde-layout.py" "${CT}/tmp/esde-layout.py"
ct su tv -s /bin/bash -c 'python3 /tmp/esde-layout.py'
log "Done. ES-DE and RetroArch appear on the Bigscreen home screen. Menu in game: L2+R2. Quit: L3+R3."
