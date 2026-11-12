#!/usr/bin/env bash
# Plasma Bigscreen TV container. Read plan.md first. Run as root.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib.sh"
require_root

"${SCRIPT_DIR}/00-host.sh"
# As alan, so the tv-home dir is created with alan's ownership (it must be uid 1000).
sudo -u "$PRIMARY_USER" sg lxd -c "${SCRIPT_DIR}/01-container.sh"
