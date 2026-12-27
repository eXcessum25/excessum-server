#!/bin/bash
# Bedroom media box -- full setup. Run as root on Raspberry Pi OS (Trixie, 64-bit).
# Each component installer is idempotent, so this is safe to re-run.
set -euo pipefail
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

for c in common menu moonlight vacuumtube couchfin livetv; do
  echo "============================== $c =============================="
  bash "$D/$c/install.sh"
done

cat <<'DONE'

All components installed.
Start now with:  systemctl start menu.service   (or just reboot)

Manual one-offs that cannot be scripted (see README.md):
  - pair the Xbox controller over Bluetooth (bluetoothctl)
  - pair Moonlight with the PC (moonlight-qt pair pc + PIN in Sunshine)
  - sign in to Couchfin (Jellyfin) via Quick Connect, and first-run of each app
DONE
