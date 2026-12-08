#!/usr/bin/env bash
# Host config for the encrypted "adult" USB drive: crypttab/fstab entries, mountpoint, the `adult`
# unlock helper, and the LAN-only Samba share. Run as root. Idempotent.
# Does NOT partition, encrypt or format the drive -- see README.md (destructive + interactive).
#   sudo ./install.sh <LUKS-UUID>      (UUID from: sudo cryptsetup luksDump <partition> | grep UUID)
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"
require_root

LUKS_UUID="${1:-}"
[[ "$LUKS_UUID" =~ ^[0-9a-f-]{36}$ ]] || die "usage: $0 <LUKS-UUID>"
MNT=/srv/storage/adult
LAN=192.168.1.0/24

log "crypttab / fstab (noauto: unlocked by hand with 'sudo adult unlock', never blocks boot)"
grep -q '^adult ' /etc/crypttab 2>/dev/null || echo "adult UUID=${LUKS_UUID} none luks,noauto" >> /etc/crypttab
grep -q " ${MNT} " /etc/fstab || echo "/dev/mapper/adult ${MNT} ext4 noauto,nofail,noatime 0 2" >> /etc/fstab
systemctl daemon-reload

log "Mountpoint ${MNT} (immutable while unmounted, so nothing lands on the system disk)"
if ! mountpoint -q "$MNT"; then
  install -d -m 755 "$MNT"
  chattr +i "$MNT"
fi

log "Helper: /usr/local/sbin/adult"
install -m 755 "${SCRIPT_DIR}/files/adult" /usr/local/sbin/adult

log "Samba (LAN-only share 'adult', alan only)"
command_exists smbd || DEBIAN_FRONTEND=noninteractive apt-get install -y -q samba
[[ -f /etc/samba/smb.conf.orig ]] || cp -a /etc/samba/smb.conf /etc/samba/smb.conf.orig
install -m 644 "${SCRIPT_DIR}/files/smb.conf" /etc/samba/smb.conf
testparm -s >/dev/null 2>&1 || die "smb.conf failed testparm"
systemctl disable --now nmbd 2>/dev/null || true
systemctl enable --now smbd
systemctl restart smbd
ufw allow from "$LAN" to any port 445 proto tcp comment 'samba (adult share), LAN only' >/dev/null

log "Done. Still by hand: 'sudo smbpasswd -a ${PRIMARY_USER}', then 'sudo adult unlock'."
