#!/bin/sh
# Runs INSIDE the tv container as root (pushed + called by 01-container.sh). Idempotent.
# Expects CT_USER, CT_UID, CT_PACKAGES in the environment.
set -eu

pacman-key --init >/dev/null 2>&1
pacman-key --populate archlinux >/dev/null 2>&1
pacman -Syu --noconfirm
# shellcheck disable=SC2086
pacman -S --noconfirm --needed $CT_PACKAGES

# No way to become root: no sudo, root + tv passwords locked. (Root is only `lxc exec` from the host.)
pacman -Q sudo >/dev/null 2>&1 && pacman -Rns --noconfirm sudo
id "$CT_USER" >/dev/null 2>&1 || useradd -m -u "$CT_UID" -G video,input,audio "$CT_USER"
usermod -aG video,input,audio "$CT_USER"
passwd -l "$CT_USER" >/dev/null
passwd -l root >/dev/null

# Works around WirePlumber's own ALSA card-autodetection being broken in this container --
# see the comments in the file itself (and bluetooth.md/audio.md) for why.
install -d -o "$CT_USER" -g "$CT_USER" \
  "/home/$CT_USER/.config" "/home/$CT_USER/.config/pipewire" "/home/$CT_USER/.config/pipewire/pipewire.conf.d"
install -o "$CT_USER" -g "$CT_USER" -m 0644 \
  /root/99-tv-hdmi-sink.conf "/home/$CT_USER/.config/pipewire/pipewire.conf.d/99-tv-hdmi-sink.conf"

# The container's own udevd gets no kernel events here; it would only shadow the host's DB.
systemctl mask systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket \
  systemd-udevd-varlink.socket systemd-udev-trigger.service systemd-udev-settle.service
# Never sleep; no Ctrl+Alt+Del reboot (Arch ships ctrl-alt-del.target as a symlink, so replace it).
rm -f /etc/systemd/system/ctrl-alt-del.target
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target \
  suspend-then-hibernate.target ctrl-alt-del.target

systemctl daemon-reload
systemctl enable run-udev.mount tv-session.service tv-hotplug-watch.service jf-proxy.socket
echo "setup.sh done"
