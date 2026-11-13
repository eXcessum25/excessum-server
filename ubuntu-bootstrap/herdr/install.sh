#!/usr/bin/env bash
# Herdr (https://herdr.dev): persistent terminals/agents, reachable over SSH from a phone
# or desktop app. See README.md for the model and what this doesn't cover (pairing a
# specific phone/desktop app, Tailscale). Run as root.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"
require_root

"${SCRIPT_DIR}/00-host.sh"
sudo -u "$PRIMARY_USER" "${SCRIPT_DIR}/01-core.sh"

echo
echo "Herdr installed and running as a systemd --user service for $PRIMARY_USER."
echo "See README.md for connecting a phone/desktop app."
