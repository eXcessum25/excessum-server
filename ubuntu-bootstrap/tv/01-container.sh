#!/usr/bin/env bash
# Creates and configures the `tv` container. Run as alan (group lxd) or root.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

command_exists lxc || die "lxc missing (run 00-host.sh as root first)"
lxc info >/dev/null 2>&1 || die "can't talk to LXD (in group lxd? log out/in after 00-host.sh)"

# ── create ────────────────────────────────────────────────────────────────────
if lxc info "$CT" >/dev/null 2>&1; then
  log "container $CT exists"
  lxc start "$CT" 2>/dev/null || true
else
  log "Launching $CT from $CT_IMAGE"
  lxc launch "$CT_IMAGE" "$CT"
fi
for _ in $(seq 30); do ct curl -sfI -m 3 https://archlinux.org >/dev/null 2>&1 && break; sleep 2; done
ct curl -sfI -m 5 https://archlinux.org >/dev/null || die "$CT has no internet (check ufw rules from 00-host.sh)"

# ── files, then the in-container setup ────────────────────────────────────────
ct_push container/systemd/tv-session.service       /etc/systemd/system/tv-session.service
ct_push container/systemd/tv-hotplug-watch.service /etc/systemd/system/tv-hotplug-watch.service
ct_push container/systemd/run-udev.mount           /etc/systemd/system/run-udev.mount
# localhost:80 -> Jellyfin on the host, so typing the server address needs no ':' (KDE Connect's keyboard drops Shift).
ct_push container/systemd/jf-proxy.socket          /etc/systemd/system/jf-proxy.socket
ct_push container/systemd/jf-proxy.service         /etc/systemd/system/jf-proxy.service
ct_push container/bin/tv-hotplug-watch             /usr/local/bin/tv-hotplug-watch 755
ct_push container/logind/50-tv-keys.conf           /etc/systemd/logind.conf.d/50-tv-keys.conf
ct_push container/logind/60-kill-user-processes.conf /etc/systemd/logind.conf.d/60-kill-user-processes.conf
ct_push container/polkit/50-tv-lockdown.rules      /etc/polkit-1/rules.d/50-tv-lockdown.rules
for f in kdeglobals kscreenlockerrc powerdevilrc kwinrc; do
  ct_push "container/xdg/$f" "/etc/xdg/$f"
done
# Input handler must not start before the xdg portal answers, or the controller does nothing.
ct_push container/systemd-user/inputhandler-wait-portal.conf \
  "/etc/systemd/user/app-org.kde.plasma.bigscreen.inputhandler@.service.d/10-wait-portal.conf"
# KWin script: controller navigates the home screen while Steam/Jellyfin hold it in the background
# (enabled in /etc/xdg/kwinrc [Plugins]). See bluetooth.md.
ct_push container/kwin/tv-controller-handback/metadata.json \
  /usr/share/kwin/scripts/tv-controller-handback/metadata.json
ct_push container/kwin/tv-controller-handback/contents/ui/main.qml \
  /usr/share/kwin/scripts/tv-controller-handback/contents/ui/main.qml
ct_push container/pipewire/99-tv-hdmi-sink.conf /root/99-tv-hdmi-sink.conf
ct_push container/setup.sh /root/tv-setup.sh 755
log "Running setup inside $CT (pacman -Syu + packages, ~4 GB the first time)"
ct env CT_USER="$CT_USER" CT_UID="$CT_UID" CT_PACKAGES="${CT_PACKAGES[*]}" /root/tv-setup.sh

# ── devices ───────────────────────────────────────────────────────────────────
# Group ids are whatever Arch assigned inside the container.
gid() { ct getent group "$1" | cut -d: -f3; }
GID_VIDEO="$(gid video)"; GID_INPUT="$(gid input)"; GID_AUDIO="$(gid audio)"
[[ -n "$GID_VIDEO" && -n "$GID_INPUT" && -n "$GID_AUDIO" ]] || die "couldn't read video/input/audio gids in $CT"

add_dev() {  # add_dev <name> <type> key=value...
  local name="$1"; shift
  if lxc config device get "$CT" "$name" type >/dev/null 2>&1; then
    log "device $name exists"
  else
    lxc config device add "$CT" "$name" "$@"
  fi
}
add_dev gpu gpu gid="$GID_VIDEO" mode=0660
add_dev input unix-hotplug subsystem=input gid="$GID_INPUT" mode=0660
# Bluetooth/gamepad navigation (plasma-bigscreen-inputhandler) needs this to INJECT synthetic
# key events, separate from "input" above which only exposes EXISTING hardware. See
# bluetooth.md for how this was found missing.
add_dev uinput unix-char source=/dev/uinput path=/dev/uinput gid="$GID_INPUT" mode=0660
for n in /dev/snd/*; do
  [[ -c "$n" ]] && add_dev "snd-$(basename "$n")" unix-char source="$n" path="$n" gid="$GID_AUDIO" mode=0660
done
# Host udev DB: logind needs it to put card0/inputs on seat0. Bind to /run/udev by run-udev.mount.
add_dev host-udev disk source=/run/udev path=/mnt/host-udev readonly=true

# ── alan's read/write access: tv's home lives on the host ─────────────────────
if [[ ! -d "$CT_HOME_HOST" ]]; then
  install -d -m 700 "$CT_HOME_HOST"
  [[ $EUID -eq 0 ]] && chown "$PRIMARY_USER:$PRIMARY_GROUP" "$CT_HOME_HOST"
fi
[[ "$(stat -c %u "$CT_HOME_HOST")" == "$CT_UID" ]] || die "$CT_HOME_HOST must be owned by uid $CT_UID"
add_dev home disk source="$CT_HOME_HOST" path="/home/${CT_USER}" shift=true

# ── ROMs: the one exception to "no /srv access", read-only (Alan's call, 2026-11-13) ──
# No shift=true: idmapped mounts don't work on the mergerfs (FUSE) pool, and read-only access
# doesn't need it -- files show as nobody:nobody in the container but are world-readable.
# Create it as root if missing: mergerfs creates on the emptiest disk (das2, whose root is root-owned):
#   sudo install -d -m 755 -o alan -g alan /srv/storage/media/roms
[[ -d "$CT_ROMS_HOST" ]] || die "$CT_ROMS_HOST missing; create it first (see comment above)"
add_dev roms disk source="$CT_ROMS_HOST" path="/home/${CT_USER}/ROMs" readonly=true

# ── limits + autostart ────────────────────────────────────────────────────────
lxc config set "$CT" limits.memory="$CT_MEMORY" limits.cpu.priority="$CT_CPU_PRIORITY" \
  limits.processes="$CT_PROCESSES" boot.autostart=true boot.autostart.delay=10

log "Restarting $CT"
lxc restart "$CT"
sleep 25

# ── verify ────────────────────────────────────────────────────────────────────
fail=0
check() {  # check <description> <command...>
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then log "ok: $what"; else warn "FAILED: $what"; fail=1; fi
}
check "tv-session running"         ct systemctl is-active --quiet tv-session
check "hotplug watcher running"    ct systemctl is-active --quiet tv-hotplug-watch
check "host udev DB mounted"       ct mountpoint -q /run/udev
check "KWin holds /dev/dri/card0"  ct sh -c 'ls -l /proc/$(pgrep -x kwin_wayland)/fd | grep -q /dev/dri/card0'
check "plasmashell running"        ct pgrep -x plasmashell
check "Jellyfin reachable"         ct curl -sf -m 3 http://10.88.0.1:8096/health
check "home writable as $CT_USER"  ct runuser -u "$CT_USER" -- sh -c 'touch ~/.probe && rm ~/.probe'
not() { ! "$@"; }
check "no sudo in container"       not ct sh -c 'command -v sudo'
check "host SSH blocked"           not ct timeout 3 bash -c '</dev/tcp/10.88.0.1/22'
LAN_IP="$(ip -4 -o addr show enp3s0 | awk '{split($4,a,"/"); print a[1]}')"
check "Docker ports blocked (Immich :2283)" not ct curl -s -m 3 -o /dev/null "http://${LAN_IP}:2283/"

[[ "$fail" == 0 ]] || die "verification failed (see warnings above)"
log "Done. Plug in the TV, then work through the checklist in plan.md."
