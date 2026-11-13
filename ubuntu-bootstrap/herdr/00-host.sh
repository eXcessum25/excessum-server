#!/usr/bin/env bash
# Root-level prerequisite for herdr: enable login lingering for PRIMARY_USER, so their
# systemd --user instance (and herdr-core with it, via 01-core.sh) starts at boot and
# stays up with nobody logged in -- not just "survives an existing session logging out".
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

require_root

if [[ "$(loginctl show-user "$PRIMARY_USER" -p Linger --value 2>/dev/null)" == "yes" ]]; then
  log "Linger already enabled for $PRIMARY_USER"
else
  log "Enabling linger for $PRIMARY_USER (starts their systemd --user instance at boot, no login needed)"
  loginctl enable-linger "$PRIMARY_USER"
fi
