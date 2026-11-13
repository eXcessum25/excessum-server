#!/usr/bin/env bash
# Installs herdr-core (hc) for PRIMARY_USER and makes it run as a systemd --user service,
# so a Herdr app (phone or desktop) always has something to connect to -- including right
# after a reboot, before anyone has opened a terminal. User-level only: no root, no apt,
# nothing outside PRIMARY_USER's own home. Run as PRIMARY_USER (install.sh does this via
# `sudo -u`); run 00-host.sh as root first so lingering is already on.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

[[ "$EUID" -ne 0 ]] || die "run this as $PRIMARY_USER, not root (install.sh does this for you)"
[[ "$(whoami)" == "$PRIMARY_USER" ]] || die "expected to run as $PRIMARY_USER, got $(whoami)"

# sudo -u strips the environment, so XDG_RUNTIME_DIR/the user bus aren't inherited from a
# real login session. Point at the lingering instance directly -- it exists once 00-host.sh
# has enabled linger, with or without an active login.
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
[[ -S "${XDG_RUNTIME_DIR}/systemd/private" ]] || die "no systemd --user instance at ${XDG_RUNTIME_DIR} -- run 00-host.sh (as root) first, or log $PRIMARY_USER in once"

log "Installing/updating herdr-core (hc) into ~/.local/bin"
curl -fsSL https://releases.herdr.dev/core/install.sh | sh

HC="$HOME/.local/bin/herdr-core"
[[ -x "$HC" ]] || die "install reported success but $HC isn't there"

UNIT_DIR="$HOME/.config/systemd/user"
UNIT_FILE="${UNIT_DIR}/herdr-core.service"
ensure_dir "$UNIT_DIR"

log "Writing $UNIT_FILE"
cat > "$UNIT_FILE" <<EOF
[Unit]
Description=Herdr core (hc) - persistent terminals/agents server

[Service]
Type=simple
ExecStart=%h/.local/bin/herdr-core serve
Restart=on-failure
RestartSec=2

[Install]
WantedBy=default.target
EOF

log "Enabling herdr-core.service (survives reboot: linger starts default.target with nobody logged in)"
systemctl --user daemon-reload
systemctl --user enable --now herdr-core.service

log "Status:"
systemctl --user status herdr-core.service --no-pager || true
"$HC" server status || true

log "Done. Connect with a Herdr app (phone/desktop) over SSH as $PRIMARY_USER, or run 'hc' here directly."
