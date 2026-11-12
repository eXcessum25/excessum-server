#!/usr/bin/env bash
# KDE neon repo (pinned) + Plasma Bigscreen + SDDM. See plan.md "Packages".
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

# ── 1. Mask NetworkManager BEFORE it gets installed ───────────────────────────
# plasma-nm hard-depends on network-manager, and its postinst would start it. This host's
# networking (wired + wifi) is netplan -> systemd-networkd; NM must never touch it.
# Masking a not-yet-installed unit is fine and survives the package install.
log "Masking NetworkManager (host networking is systemd-networkd)"
systemctl mask NetworkManager.service NetworkManager-wait-online.service NetworkManager-dispatcher.service

# Server must never sleep. Also Ctrl+Alt+Del on a text VT would reboot the box.
log "Masking sleep/suspend/hibernate targets and ctrl-alt-del.target"
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target ctrl-alt-del.target

# ── 2. KDE neon signing key, verified ─────────────────────────────────────────
KEYRING="/etc/apt/keyrings/kde-neon.asc"
tmpkey="$(mktemp)"
trap 'rm -f "$tmpkey"' EXIT
log "Fetching KDE neon archive key"
curl -fsSL "$NEON_KEY_URL" -o "$tmpkey"
got_fpr="$(gpg --show-keys --with-colons "$tmpkey" 2>/dev/null | awk -F: '/^fpr:/{print $10; exit}')"
[[ "$got_fpr" == "$NEON_KEY_FPR" ]] || die "neon key fingerprint mismatch: got '$got_fpr', expected $NEON_KEY_FPR"
install -D -m 644 "$tmpkey" "$KEYRING"
log "neon key OK ($NEON_KEY_FPR)"

# ── 3. Repo + pins (pins first, so the very first resolve already respects them) ──
install_file apt/kde-neon.pref    /etc/apt/preferences.d/kde-neon.pref
install_file apt/kde-neon.sources /etc/apt/sources.list.d/kde-neon.sources

log "apt-get update"
apt-get update

# ── 4. Install ────────────────────────────────────────────────────────────────
# apport-core-dump-handler conflicts with systemd-coredump, which neon's drkonqi (KDE crash
# handler) pulls in -- the trailing '-' removes it in the same transaction.
log "Installing Plasma Bigscreen stack (--no-install-recommends)"
# NEEDRESTART_MODE=l: list services using upgraded libs instead of auto-restarting them.
NEEDRESTART_MODE=l DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  "${TV_PACKAGES[@]}" apport-core-dump-handler-

# Belt and braces: make sure nothing from the blocked list came from neon.
for p in base-files ubuntu-pro-client fwupd libpcre2-8-0; do
  if dpkg-query -W -f='${Version}' "$p" 2>/dev/null | grep -q 'neon\|+24.04+noble+release\|vrelease'; then
    die "$p is a neon build -- the pin in /etc/apt/preferences.d/kde-neon.pref didn't hold"
  fi
done

systemctl is-active --quiet NetworkManager && die "NetworkManager is running -- it should be masked"

log "Packages done: plasma-bigscreen $(dpkg-query -W -f='${Version}' plasma-bigscreen)"
