# Plasma Bigscreen TV session: plan and decisions

Goal: the server boots straight into **KDE Plasma Bigscreen** on the TV, as a dedicated, locked-down
`tv` user. Alan has full read/write access to that user's home. Nothing the TV session does can
disturb the media server.

Agreed 2026-11-12. Run as root: `sudo ./install.sh` (or the numbered scripts in order).
Every script is idempotent and safe to re-run.

## Decisions

| Topic | Decision | Why |
|---|---|---|
| Package source | KDE neon `user` repo (noble), pinned | Ubuntu 24.04's own `plasma-bigscreen` is the abandoned 5.27 version. Bigscreen was relaunched in Plasma 6.7, and neon builds the current version (6.8.2) for this exact Ubuntu base. |
| Recommends | `--no-install-recommends` plus a hand-picked list | Recommends would pull in sssd, fprintd, gnome-keyring, every Xorg video driver and systemsettings |
| Display manager | SDDM, autologin `tv` into `plasma-bigscreen-wayland`, `Relogin=true` | KDE's own display manager. Relogin means a logout or crash returns straight to the TV UI. |
| User | `tv`, uid/gid **2001** (fixed), `/home/tv` (700), password locked, no supplementary groups | Same fixed-uid reasoning as hermes (2000). Screen, input and audio access come from logind while the session is active. |
| Alan's access | bindfs mirror at `/home/alan/tv-home` (`mirror-only=alan`, `create-for-user=tv`) | Plain ACLs are cancelled by 0600 file modes, which KDE and Flatpak create a lot of. The mirror makes Alan the apparent owner of everything, and new files stay owned by `tv`. |
| `/srv` | `tv` has **no access at all** (ACL `u:tv:---` on `/srv`) | Covers this repo, app configs, hermes and all storage disks. Media is watched through Jellyfin over HTTP. |
| Power | `tv` can't shut down, reboot or suspend. Sleep targets and `ctrl-alt-del.target` are masked. logind ignores power/sleep keys. | The box is the media server, and remotes often have a power key. A long press on the server's own power button still shuts it down. |
| CEC | **Skipped for now** | The NucBox G2 Plus has no CEC hardware. A Pulse-Eight USB-CEC adapter could be added later; `libcec6` is already pulled in. |
| Remote | Air-mouse remote, gamepad or KDE Connect phone app | Bigscreen supports all three. The on-screen keyboard is installed for text entry. |
| Apps | Jellyfin Desktop (Flatpak, installed system-wide) | `tv` can use it but not change it. Server address: `http://localhost:8096`. |
| Safety net | dpkg state record + one-off restic snapshot of `/` (tag `pre-tv-bigscreen`) | The root LV fills the whole VG, so an LVM snapshot isn't possible |

## Scripts

| Script | Does |
|---|---|
| `00-preflight-backup.sh` | Checks noble and that the uids are free. Records package versions in `/var/backups/tv-bigscreen/`. Takes a restic snapshot of `/`, `/boot` and `/boot/efi` (excluding Docker and `/srv`). `SKIP_BACKUP=1` skips the snapshot. |
| `01-packages.sh` | Masks NetworkManager first (see below) plus the sleep and Ctrl+Alt+Del targets. Fetches the neon key and checks its fingerprint. Installs the repo and pins, then the packages. Removes `apport-core-dump-handler`, which conflicts with KDE's crash handler (systemd-coredump). |
| `02-user.sh` | Creates `tv`, locks its password, clears its groups. Adds it to cron/at deny. Adds an sshd `DenyUsers tv` drop-in. |
| `03-alan-access.sh` | Adds the bindfs mirror to fstab with `nofail`, so a failed mount can never block boot. Mounts it, and checks write access through it with a probe file |
| `04-lockdown.sh` | `/srv` ACL, polkit rule, nftables unit, logind keys, resource limits, KDE kiosk files. **Ends with a check pass** (as `tv`: can't read `/srv` or reach the Docker proxy, Caddy admin or container IPs; can reach Jellyfin; hermes still reaches the proxy). |
| `05-autologin.sh` | SDDM autologin config. Enables `sddm` and sets the `graphical.target` default. |
| `06-apps.sh` | Adds Flathub system-wide and installs `org.jellyfin.JellyfinDesktop` |

All config files live in `files/`, so they're versioned in git and reviewable. `install_file`
backs up anything it overwrites (`*.bak.<timestamp>`).

## Packages and pins

- Repo: `https://archive.neon.kde.org/user noble main`, key `/etc/apt/keyrings/kde-neon.asc`
  (fingerprint `444D ABCF 3667 D028 3F89 4EDD E6D4 7362 5575 1E5D`, checked by the script).
- A dry run against this host on 2026-11-12 resolved to about 443 new packages. It also upgrades
  17 installed libraries, all mesa, libwayland, libvulkan, lcms2, appstream and apport. None of
  them is loaded by systemd, sshd, Docker or Tailscale.
  - Jellyfin's VAAPI transcoding is unaffected because it runs in its container with its own drivers.
  - `libpcre2-8-0` is **pinned to Ubuntu**. systemd and sshd load it, and neon only offered it as an
    optional upgrade, so there's no reason to take the risk.
- `NEEDRESTART_MODE=l` on the install: needrestart only lists affected services and never restarts
  them. Docker is excluded from needrestart anyway, and `dockerd` doesn't link the upgraded libraries.
- neon also carries its own builds of some **core Ubuntu packages**. `files/apt/kde-neon.pref` pins
  these to never come from neon:
  - `base-files` (would rebrand the box as "KDE neon")
  - `ubuntu-pro-client` (neon has a dummy)
  - release upgrader, `fwupd`, Python setuptools/packaging
  - `libpcre2-8-0` (see above)
- **NetworkManager:** `plasma-nm` hard-depends on it. This host uses netplan with systemd-networkd for
  **both wired and Wi-Fi** (`wlp2s0` is up). NM is masked *before* install so its postinst can't start
  it and grab the Wi-Fi.
- Not installed: the full Plasma desktop shell, Konsole, Dolphin, Discover, systemsettings,
  powerdevil and a polkit auth agent.
  - Without the desktop shell, Bigscreen's "swap to desktop" has nothing to swap to. It's hidden anyway.
  - Without powerdevil there's no idle suspend.

## Lockdown layers

The hard boundaries are the uid, file permissions, polkit and nftables. KDE kiosk settings are a
soft convenience layer on top.

1. **Identity:**
   - No sudo, docker, adm or lxd groups (the docker group is root-equivalent).
   - Password locked, so no console or SSH login with a password.
   - `DenyUsers tv` in sshd. No cron or at.
2. **Files:**
   - `/srv` is unreachable (named-user ACL with no permissions, so nothing below it can be traversed).
   - `/home/alan` is already 750.
   - `.env.secrets` and the Docker socket are not readable or writable.
3. **polkit** (`files/polkit/50-tv-lockdown.rules`): **default-deny** for `tv`, with a 4-entry allowlist
   (rtkit for PipeWire audio, logind idle inhibitors for video).
   - Blocks: power-off, reboot, suspend, mounting disks, network changes, package installs, Flatpak
     system installs, unit control, time/locale.
   - Denials are logged: `journalctl -u polkit | grep tv-lockdown`.
4. **Network** (`files/nftables/tv-lockdown.nft`, own `inet tv_lockdown` table, loaded by
   `tv-lockdown-firewall.service`):
   - Hermes Docker proxy `127.0.0.1:2375` is now **root + hermes only**. It was open to every local
     user, and it can start, stop and restart containers.
   - `tv` → Caddy admin API `127.0.0.1:2019`: rejected.
   - `tv` → Docker bridge IPs `172.16.0.0/12`: rejected. Examples: Immich's valkey (no auth), Gluetun's
     control server.
   - Deliberately **not** `nftables.service`: its `/etc/nftables.conf` starts with `flush ruleset`,
     which would wipe the ufw and Docker rules.
5. **Keys:** logind ignores the power, reboot, suspend and hibernate keys (`50-tv-keys.conf`). This
   takes effect at the next boot.
6. **Resources:** `user-2001.slice`:
   - Memory: `MemoryHigh=2.5G` and `MemoryMax=3G`.
   - Scheduling: `CPUWeight=50` and `IOWeight=50`, so Docker services win under contention.
7. **KDE kiosk:**
   - No shell access or run-command box.
   - No lock screen. `tv` has no password, so a locked screen could never be unlocked.
   - No user switching.
   - The swap-to-desktop launcher is hidden.

## Accepted gaps

- **Physical access:**
  - Alt+SysRq+B can still reboot (`kernel.sysrq=176`).
  - Ctrl+Alt+F2 reaches a text login, which still needs Alan's password.
  - Someone can pull the plug.
- **LAN and internet:** `tv` can reach the LAN and the internet like any other device on the network,
  including service web UIs on the host IP. Those have their own logins.
- **Console tty1:** SDDM conflicts with `getty@tty1`, so the tty1 console login is gone. tty2 onwards
  still work.
- **neon is unsupported on plain Ubuntu, and it's a rolling repo.**
  - Every `apt upgrade` brings new Plasma/Qt releases. unattended-upgrades only does Ubuntu security
    updates, so neon packages only move when someone runs `apt upgrade`.
  - When neon moves to a 26.04 base it will stop updating noble builds, and the stack freezes as is.
    The path then is an Ubuntu release that ships Bigscreen itself.
- **The polkit allowlist is tight.** Something legitimate may get refused (e.g. Bluetooth pairing,
  if it ever goes through polkit). Check the journal and extend the allowlist.
- **The restic snapshot is on the media pool**, the same disks as the media. It isn't offsite.
- **Untested until hardware is connected:**
  - Behaviour when the TV is off at boot (KWin should pick the screen up when it's turned on).
  - Sharing the iGPU with Jellyfin transcodes.

## After install: checklist

1. TV connected, reboot: Bigscreen appears without any login prompt.
2. Sound plays over HDMI. If not, pick the HDMI output in Bigscreen settings → Audio.
3. Jellyfin Desktop connects to `http://localhost:8096` and plays. Play something while a Jellyfin
   transcode is running elsewhere, and check `intel_gpu_top`.
4. Shutdown or Restart from the Bigscreen menu is refused, and `journalctl -u polkit | grep tv-lockdown`
   shows the denial.
5. The power key on the remote or keyboard does nothing.
6. Log out: it comes straight back.
7. Boot with the TV off, then turn it on: the picture appears.
8. As alan, `ls -la ~/tv-home` shows the tv home and writes work.
9. `systemctl status user-2001.slice` shows the memory limits. Hermes' 07:30 health check is clean
   the next morning.

## Maintenance

- **Updates:** `apt upgrade` now includes neon. Afterwards, check that the pins held:
  `dpkg-query -W base-files ubuntu-pro-client fwupd` should show no `neon`/`release+build` versions.
- **Apps:** `flatpak update --system -y`.
- **Re-running:** all scripts are idempotent. Re-run `04-lockdown.sh` after changing anything in `files/`.

## Rollback

```bash
# session + user
systemctl disable --now sddm
rm /etc/sddm.conf.d/10-tv-autologin.conf
umount /home/alan/tv-home
sed -i '\|/home/alan/tv-home|d; \|tv home (ubuntu-bootstrap/tv|d' /etc/fstab
loginctl terminate-user tv
userdel -r tv
setfacl -x u:tv /srv

# lockdown bits
systemctl disable --now tv-lockdown-firewall
rm /etc/systemd/system/tv-lockdown-firewall.service /etc/nftables.d/tv-lockdown.nft \
   /etc/polkit-1/rules.d/50-tv-lockdown.rules /etc/systemd/logind.conf.d/50-tv-keys.conf \
   /etc/ssh/sshd_config.d/10-deny-tv.conf /etc/xdg/kdeglobals /etc/xdg/kscreenlockerrc \
   /usr/local/share/applications/plasma-bigscreen-swap-session.desktop
rm -r /etc/systemd/system/user-2001.slice.d
systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target \
  suspend-then-hibernate.target ctrl-alt-del.target

# packages
apt purge sddm plasma-bigscreen network-manager && apt autoremove --purge
rm /etc/apt/sources.list.d/kde-neon.sources /etc/apt/preferences.d/kde-neon.pref /etc/apt/keyrings/kde-neon.asc
apt update
dpkg-query -W -f='${Package} ${Version}\n' | grep -E 'zneon|\+24\.04\+noble\+release'   # still-neon pkgs
#   -> for each: apt install <pkg>=<version from /var/backups/tv-bigscreen/dpkg-versions.*.tsv>
apt install apport-core-dump-handler
systemctl unmask NetworkManager.service NetworkManager-wait-online.service NetworkManager-dispatcher.service
```
Last resort: restore the `pre-tv-bigscreen` restic snapshot.

## Future: CEC

1. Buy a Pulse-Eight USB-CEC adapter. It sits in the HDMI cable between the server and the TV.
2. Plug it in, then check `cec-client -l` (from `cec-utils`).
3. Bigscreen's input handler uses `libcec6`, which is already installed. `tv` may need access to the
   adapter's serial device (`/dev/ttyACM*`), via a udev rule `TAG+="uaccess"`, rather than the
   `dialout` group.
