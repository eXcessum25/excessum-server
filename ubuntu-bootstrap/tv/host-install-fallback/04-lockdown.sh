#!/usr/bin/env bash
# Everything that stops the TV session from affecting the server. See plan.md "Lockdown".
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

getent passwd "$TV_USER" >/dev/null || die "run 02-user.sh first"

# ── /srv: no access at all ────────────────────────────────────────────────────
# One named-user entry on /srv itself: without x on /srv, nothing beneath it is reachable
# (repo, app configs, hermes, every storage disk), whatever the modes further down say.
log "ACL: $TV_USER gets no access to /srv"
setfacl -m "u:${TV_USER}:---" /srv

# ── polkit: default-deny for tv ───────────────────────────────────────────────
install_file polkit/50-tv-lockdown.rules /etc/polkit-1/rules.d/50-tv-lockdown.rules

# ── nftables: Docker proxy, Caddy admin, container IPs ────────────────────────
install_file nftables/tv-lockdown.nft /etc/nftables.d/tv-lockdown.nft
nft -c -f /etc/nftables.d/tv-lockdown.nft || die "nft syntax check failed"
install_file systemd/tv-lockdown-firewall.service /etc/systemd/system/tv-lockdown-firewall.service
systemctl daemon-reload
systemctl enable tv-lockdown-firewall.service
systemctl restart tv-lockdown-firewall.service

# ── keys that would power off / suspend the server ────────────────────────────
# Takes effect at next boot (restarting logind on a live box isn't worth the risk).
install_file systemd/logind-tv-keys.conf /etc/systemd/logind.conf.d/50-tv-keys.conf

# ── resource limits on tv's session ───────────────────────────────────────────
install_file systemd/tv-limits.conf "/etc/systemd/system/user-${TV_UID}.slice.d/50-tv-limits.conf"
systemctl daemon-reload

# ── KDE kiosk + no lock screen + hide "swap to desktop" ───────────────────────
install_file xdg/kdeglobals       /etc/xdg/kdeglobals
install_file xdg/kscreenlockerrc  /etc/xdg/kscreenlockerrc
install_file applications/plasma-bigscreen-swap-session.desktop \
  /usr/local/share/applications/plasma-bigscreen-swap-session.desktop

# ── verify ────────────────────────────────────────────────────────────────────
log "Verifying lockdown"
fail=0
check_denied() {  # check_denied <description> <command...>
  local what="$1"; shift
  if sudo -u "$TV_USER" "$@" >/dev/null 2>&1; then
    warn "NOT blocked: $what"; fail=1
  else
    log "blocked: $what"
  fi
}
check_denied "tv lists /srv"                 ls /srv
check_denied "tv reads /srv/storage/media"   ls /srv/storage/media
check_denied "tv reads the repo"             cat /srv/excessum-server/docker/.env
check_denied "tv uses docker socket"         test -w /run/docker.sock
check_denied "tv sudo"                       sudo -n true

# Network checks: only meaningful if root CAN reach the same thing (else "blocked" proves nothing).
check_net_denied() {  # check_net_denied <description> <url>
  if ! curl -s -o /dev/null --max-time 3 "$2"; then
    warn "inconclusive: root can't reach $2 either ($1)"; return 0
  fi
  check_denied "$1" curl -s -o /dev/null --max-time 3 "$2"
}
check_net_denied "tv -> Docker proxy :2375"  http://127.0.0.1:2375/_ping
check_net_denied "tv -> Caddy admin :2019"   http://127.0.0.1:2019/config/
immich_ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' immich-server 2>/dev/null || true)"
if [[ -n "$immich_ip" ]]; then
  check_net_denied "tv -> container IP (immich-server)" "http://${immich_ip}:2283/api/server/ping"
else
  warn "immich-server not running -- skipped the container-IP check"
fi

if sudo -u hermes curl -sf --max-time 3 http://127.0.0.1:2375/_ping >/dev/null 2>&1; then
  log "still allowed: hermes -> Docker proxy"
else
  warn "hermes can't reach the Docker proxy any more -- check files/nftables/tv-lockdown.nft"; fail=1
fi
if sudo -u "$TV_USER" curl -sf --max-time 3 http://127.0.0.1:8096/health >/dev/null 2>&1; then
  log "still allowed: tv -> Jellyfin (localhost:8096)"
else
  warn "tv can't reach Jellyfin on localhost:8096"; fail=1
fi
# Power-off/suspend via polkit can only be fully tested from inside the TV session
# (polkit treats sudo -u as an inactive session); see the checklist in plan.md.

[[ "$fail" == 0 ]] || die "lockdown verification failed (see warnings above)"
log "Lockdown verified"
