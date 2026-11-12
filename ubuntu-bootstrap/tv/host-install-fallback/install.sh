#!/usr/bin/env bash
# Plasma Bigscreen TV session. Read plan.md first. Run as root.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

"${SCRIPT_DIR}/00-preflight-backup.sh"
"${SCRIPT_DIR}/01-packages.sh"
"${SCRIPT_DIR}/02-user.sh"
"${SCRIPT_DIR}/03-alan-access.sh"
"${SCRIPT_DIR}/04-lockdown.sh"
"${SCRIPT_DIR}/05-autologin.sh"
"${SCRIPT_DIR}/06-apps.sh"

echo
echo "Done. Plug in the TV and reboot, then work through the checklist in plan.md."
