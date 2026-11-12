#!/usr/bin/env bash
# Apps for the TV, installed system-wide so tv can use but not change them.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

log "Adding Flathub (system-wide)"
flatpak remote-add --system --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

# Jellyfin Desktop (successor to Jellyfin Media Player). First launch asks for the
# server: http://localhost:8096
log "Installing Jellyfin Desktop"
flatpak install --system -y --noninteractive flathub org.jellyfin.JellyfinDesktop

log "Apps installed. Update later with: flatpak update --system -y"
