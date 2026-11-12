#!/usr/bin/env bash
# Alan gets full read/write on /home/tv through a bindfs mirror at ~alan/tv-home.
# Why not plain ACLs: KDE and Flatpak create plenty of 0600 files/0700 dirs, and a 0600
# create mode sets the ACL mask to ---, silently cancelling a u:alan:rwX entry. With
# --mirror-only, alan sees himself as owner of everything in the mirror, so owner bits apply.
# New files created through the mirror are owned by tv:tv, so the TV session can use them.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

command_exists bindfs || die "bindfs missing (01-packages.sh installs it)"
[[ -d "$TV_HOME" ]] || die "$TV_HOME missing (run 02-user.sh first)"

# nofail: without it, a bindfs mount failure at boot drops the server into emergency
# mode (no network, no SSH, no containers) until someone fixes it at the console.
if [[ ! -d "$ALAN_MOUNT" ]]; then
  install -d -o "$PRIMARY_USER" -g "$PRIMARY_GROUP" -m 700 "$ALAN_MOUNT"
fi

FSTAB_LINE="${TV_HOME}  ${ALAN_MOUNT}  fuse.bindfs  mirror-only=${PRIMARY_USER},create-for-user=${TV_USER},create-for-group=${TV_USER},nofail,x-gvfs-hide  0  0"
if grep -qE "^\S+\s+${ALAN_MOUNT}\s" /etc/fstab; then
  log "fstab already has an entry for $ALAN_MOUNT"
else
  backup_file /etc/fstab
  log "Adding bindfs mirror to /etc/fstab"
  printf '# Alan rw mirror of the Plasma Bigscreen tv home (ubuntu-bootstrap/tv/03-alan-access.sh)\n%s\n' "$FSTAB_LINE" >> /etc/fstab
fi

systemctl daemon-reload
mountpoint -q "$ALAN_MOUNT" || mount "$ALAN_MOUNT"

log "Checking alan can write + read back through the mirror"
probe="${ALAN_MOUNT}/.alan-access-probe"
sudo -u "$PRIMARY_USER" sh -c "echo ok > '$probe' && cat '$probe' >/dev/null" || die "alan can't write via $ALAN_MOUNT"
[[ "$(stat -c %U "${TV_HOME}/.alan-access-probe")" == "$TV_USER" ]] || die "probe file not owned by $TV_USER in the real home"
rm -f "$probe"
log "Mirror OK: $ALAN_MOUNT -> $TV_HOME"
