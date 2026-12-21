#!/usr/bin/env bash
# Pull a configuration backup from the OpenWrt router (GL.iNet Flint 2).
# Run daily as alan from /etc/cron.d/router-backup. Uses the `flint` host alias in ~alan/.ssh/config.
# Backups contain secrets (Wi-Fi keys, PPPoE login, SSH host keys): they live on the backup disk, never in git.
set -euo pipefail

HOST="${ROUTER_HOST:-flint}"
DEST="/srv/storage/media/backups/router/config"
KEEP_DAYS=90
STAMP="$(date +%Y-%m-%d_%H%M)"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') [router-backup] $*"; }

umask 077
mkdir -p "$DEST"
tmp="$(mktemp "$DEST/.partial.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

# -k adds /etc/backup/installed_packages.txt so a rebuild knows which packages to reinstall.
ssh -o BatchMode=yes "$HOST" 'sysupgrade -k -b -' > "$tmp"
tar -tzf "$tmp" >/dev/null   # refuse to keep a truncated/corrupt archive

ver="$(ssh -o BatchMode=yes "$HOST" '. /etc/openwrt_release; echo "$DISTRIB_RELEASE"')"
out="$DEST/flint-${STAMP}-openwrt-${ver}.tar.gz"
mv "$tmp" "$out"
trap - EXIT
log "saved $out ($(stat -c %s "$out") bytes)"

find "$DEST" -maxdepth 1 -name 'flint-*.tar.gz' -mtime +"$KEEP_DAYS" -print -delete | sed 's/^/pruned /'
