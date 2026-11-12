#!/usr/bin/env bash
# Safety net before adding KDE neon. The root LV fills the whole VG, so an LVM snapshot
# isn't possible -- instead: record package state, then a one-off restic snapshot of the
# OS into the existing (unencrypted, same-pool) restic repo.
# SKIP_BACKUP=1 skips the restic part (package-state records are always written).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

# shellcheck disable=SC1091
. /etc/os-release
[[ "${VERSION_CODENAME:-}" == "noble" ]] || die "expected Ubuntu 24.04 (noble), got ${PRETTY_NAME:-unknown} -- neon's repo/pins are noble-specific"

if getent passwd "$TV_UID" >/dev/null && [[ "$(getent passwd "$TV_UID" | cut -d: -f1)" != "$TV_USER" ]]; then
  die "uid $TV_UID already taken by $(getent passwd "$TV_UID" | cut -d: -f1)"
fi
[[ "$(getent passwd "$HERMES_UID" | cut -d: -f1)" == "hermes" ]] \
  || warn "uid $HERMES_UID is not hermes -- files/nftables/tv-lockdown.nft assumes it is"

STATE_DIR="/var/backups/tv-bigscreen"
STAMP="$(date +%F_%H%M%S)"
ensure_dir "$STATE_DIR"
log "Recording package state in $STATE_DIR (for rollback, see plan.md)"
dpkg-query -W -f='${Package}\t${Version}\n' > "$STATE_DIR/dpkg-versions.$STAMP.tsv"
apt-mark showmanual > "$STATE_DIR/apt-manual.$STAMP.txt"
dpkg --get-selections > "$STATE_DIR/dpkg-selections.$STAMP.txt"

if [[ "${SKIP_BACKUP:-0}" == "1" ]]; then
  warn "SKIP_BACKUP=1 -- not taking a restic snapshot"
  exit 0
fi

REPO="/srv/storage/media/backups/server"
command_exists restic || die "restic not installed (run ../04-restic.sh) -- or re-run with SKIP_BACKUP=1"
[[ -d "$REPO" ]] || die "restic repo $REPO missing -- or re-run with SKIP_BACKUP=1"

# --one-file-system keeps it to the root LV; /boot and /boot/efi are separate partitions,
# so they're listed explicitly. /srv/excessum-server is already in the daily job.
log "restic snapshot of / (+ /boot, /boot/efi) -> $REPO, tag pre-tv-bigscreen. This can take a while."
restic -r "$REPO" --insecure-no-password backup \
  --one-file-system \
  --tag pre-tv-bigscreen \
  --exclude /var/lib/docker \
  --exclude /var/lib/containerd \
  --exclude /srv \
  --exclude /swap.img \
  --exclude /var/cache \
  --exclude /tmp \
  --exclude /var/tmp \
  / /boot /boot/efi

log "Snapshot done. Remove it later with: restic -r $REPO --insecure-no-password forget --tag pre-tv-bigscreen --prune"
