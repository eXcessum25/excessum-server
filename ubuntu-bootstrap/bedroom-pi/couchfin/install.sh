#!/bin/bash
# Couchfin -- lightweight native Jellyfin client for the TV (Rust/Slint UI + mpv),
# the "Jellyfin" tile of the bedroom menu. Replaces Jellyfin Media Player, whose
# QtWebEngine web UI was too slow on the Pi 4. Run as root; re-runnable.
#
# Why this shape (learned the hard way, see README):
#  - sway (not cage): Couchfin's fast video path (--vo=dmabuf-wayland) needs sway.
#  - couchfin-pad: Couchfin has NO gamepad support, so an Xbox-pad->keyboard bridge.
#  - UI sounds OFF: Couchfin's sound engine holds the HDMI card open on bare ALSA,
#    which blocks mpv's audio (EBUSY -> video plays silent). Disabling it frees
#    the card for mpv. (sound mode was "off" anyway.)
#  - hardware decode is automatic (v4l2m2m for H.264, drm for HEVC); verified.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CF_VER="v0.8.0"
CF_DEB="couchfin_0.8.0-1_arm64.deb"
CF_URL="https://github.com/chengkangzai/couchfin/releases/download/${CF_VER}/${CF_DEB}"

# --- Couchfin .deb (pulls in mpv; also installs couchfin-remote.service) --------
if ! dpkg -s couchfin >/dev/null 2>&1; then
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/$CF_DEB"        "$CF_URL"
  curl -fsSL -o "$tmp/$CF_DEB.sha256" "$CF_URL.sha256"
  ( cd "$tmp" && sha256sum -c "$CF_DEB.sha256" )
  apt-get install -y "$tmp/$CF_DEB"
  rm -rf "$tmp"
fi

# --- compositor + fonts + the bridge's Python evdev lib -------------------------
apt-get install -y sway fonts-noto-cjk python3-evdev v4l-utils

# pi needs these groups for seatd DRM/input and /dev/uinput (video+render already
# added by common/install.sh; input is needed for the pad + uinput).
usermod -aG input,video,render pi || true

# /dev/uinput for the pad bridge (root-only by default); group input + load at boot.
install -m 644 /dev/stdin /etc/udev/rules.d/99-uinput.rules <<'RULE'
KERNEL=="uinput", GROUP="input", MODE="0660", OPTIONS+="static_node=uinput"
RULE
echo uinput > /etc/modules-load.d/uinput.conf
udevadm control --reload-rules 2>/dev/null || true
modprobe uinput 2>/dev/null || true
udevadm trigger /dev/uinput 2>/dev/null || true

# --- our files ------------------------------------------------------------------
install -m 755 "$D/files/couchfin-run"  /usr/local/sbin/couchfin-run
install -m 755 "$D/files/couchfin-pad"  /usr/local/sbin/couchfin-pad
install -d -o pi -g pi /usr/local/share/bedroom-menu
install -m 644 "$D/files/couchfin-sway.conf" /usr/local/share/bedroom-menu/couchfin-sway.conf
install -m 644 "$D/files/couchfin.service"   /etc/systemd/system/couchfin.service

# --- seed config: server + UI sounds off (login is added on first Quick Connect) -
CFG=/home/pi/.config/couchfin/config.json
install -d -o pi -g pi /home/pi/.config/couchfin
if [ ! -f "$CFG" ]; then
  install -o pi -g pi -m 644 /dev/stdin "$CFG" <<'JSON'
{
  "server": "http://server:8096",
  "sounds": false
}
JSON
else
  # keep existing login; just ensure UI sounds stay off
  python3 - "$CFG" <<'PY'
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d["sounds"]=False
json.dump(d,open(p,"w"),indent=2)
PY
  chown pi:pi "$CFG"
fi

systemctl daemon-reload
# Couchfin's own remote helper service is for CEC/IR remotes; the pad bridge
# (launched by sway) is what we use, so the helper can stay as installed.

cat <<'DONE'
Couchfin installed. The menu "Jellyfin" tile launches couchfin.service (sway kiosk).
First run: a Quick Connect code shows on the TV -> approve it from the Jellyfin app
or web (user menu -> Quick Connect). Login persists in ~pi/.config/couchfin/config.json.
Navigate with the Xbox pad (bridged to keyboard): d-pad/stick move, A=OK, B=Back,
Y=Menu, Start=Home; quit combo LB+RB+View+Menu returns to the menu.
DONE
