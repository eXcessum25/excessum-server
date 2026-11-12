#!/usr/bin/env bash
# The `tv` user: fixed uid, locked password, no supplementary groups, no SSH, no cron.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_root

if getent passwd "$TV_USER" >/dev/null; then
  [[ "$(id -u "$TV_USER")" == "$TV_UID" ]] || die "user $TV_USER exists with uid $(id -u "$TV_USER"), expected $TV_UID -- resolve manually"
  log "$TV_USER already exists (uid $TV_UID)"
else
  getent group "$TV_GID" >/dev/null && die "gid $TV_GID already in use by $(getent group "$TV_GID" | cut -d: -f1)"
  log "Creating group $TV_USER ($TV_GID) and user $TV_USER ($TV_UID), home $TV_HOME"
  groupadd -g "$TV_GID" "$TV_USER"
  # A real shell is required: SDDM launches the session through the user's login shell.
  # Interactive login is still impossible (locked password, SSH denied, no terminal app).
  useradd -u "$TV_UID" -g "$TV_GID" -d "$TV_HOME" -m -s /bin/bash -c "Plasma Bigscreen TV session" "$TV_USER"
fi

log "Locking password (autologin doesn't need one)"
passwd -l "$TV_USER" >/dev/null

# No sudo/docker/adm/etc. Device access (GPU, input, audio) comes from logind's seat ACLs
# while the session is active, so no video/render/input/audio groups either.
log "Clearing supplementary groups"
usermod -G "" "$TV_USER"

chmod 700 "$TV_HOME"

log "Denying cron/at"
for f in /etc/cron.deny /etc/at.deny; do
  touch "$f"
  grep -qx "$TV_USER" "$f" || echo "$TV_USER" >> "$f"
done

log "Denying SSH"
install_file ssh/10-deny-tv.conf /etc/ssh/sshd_config.d/10-deny-tv.conf
sshd -t || die "sshd config test failed -- NOT reloading; fix /etc/ssh/sshd_config.d/10-deny-tv.conf"
# 24.04 runs sshd via ssh.socket; reload only if the daemon is up, else it reads the
# config on its next start anyway.
systemctl try-reload-or-restart ssh.service

log "$(id "$TV_USER")"
