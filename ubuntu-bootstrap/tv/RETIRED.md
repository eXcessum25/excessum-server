# RETIRED (2026-11-21): the `tv` LXD container

The TV/gaming box is now a separate laptop running Plasma Bigscreen natively:
see `../laptop-install/README.md`. The container was stopped and deleted on 2026-11-21 (`lxc delete tv`).
The scripts and notes in this folder are kept for history only. Do not run them.

## What the container needed on the HOST (all removed by `/tmp/hermes/remove-tv-container.sh`, run as root)
- LXD snap (5.21), bridge `lxdbr0` 10.88.0.1/24 and a `default` dir storage pool (`files/host/lxd-preseed.yaml`)
- ufw rules commented `tv container: ...` (DHCP 67/udp, DNS 53, Jellyfin 8096 on lxdbr0; forward rules to the LAN interfaces; KDE Connect 1716 tcp/udp)
- nftables table `inet tv_container` (`tv-container-firewall.service`, `/etc/nftables.d/tv-container.nft`)
- `/etc/systemd/logind.conf.d/50-tv-keys.conf` (host ignored power/sleep keys from the remote)
- `tv-udev-forward.service` + `/usr/local/sbin/tv-udev-forward` (Bluetooth hotplug replay into the container)
- Membership of the `lxd` group for alan and hermes
- `/home/alan/tv-home` (11 GB, the container's /home/tv incl. Steam)

## Not removed
- `/home/alan/tv-home` (11 GB: the container home) is deleted by the same script (Alan confirmed). Everything worth keeping was copied to the laptop.
- `/srv/storage/media/roms` (still the ROM source of truth; copied to the laptop at `/home/tv/ROMs`).

## Why it was replaced
Bluetooth controller connect events never reach a container (uevents go to the host only), so every connect
needed host-side workarounds; HDMI hotplug also failed. Native on the laptop both just work.
See `bluetooth.md` for the research.
