# Encrypted "adult" drive

A 5 TB USB drive (WD Elements, model WD50NDZM, serial `WD-WX42D56A450E`), LUKS2-encrypted, ext4 labelled
`adult`, mounted at **`/srv/storage/adult`**. It is **not** part of the mergerfs media pool, **not** in any
backup, and readable only by `alan` (mode 0700; Hermes is deliberately kept out). Set up 2026-12-08.

**Passphrase:** in Alan's Google Password Manager under **`server-adult.invalid`**. There is no other copy and
no recovery key: without it the data is gone.

## Daily use

The drive is **not** unlocked at boot (`noauto` in crypttab/fstab). After every reboot:

```bash
sudo adult unlock     # asks for the passphrase, mounts at /srv/storage/adult
adult status          # locked / unlocked
sudo adult lock       # unmount + lock
```

While locked, `/srv/storage/adult` is an empty, immutable (`chattr +i`) directory, so nothing can be written
onto the system disk by mistake and the Samba share just shows up empty and read-only.

**From the Mac:** Finder → Go → Connect to Server (⌘K) → `smb://192.168.1.211/adult` (or
`smb://excessum.local/adult`), user `alan`, the Samba password (set with `sudo smbpasswd -a alan`; separate
from the Linux login and from the drive passphrase).

## How it fits together

| Piece | Where | Notes |
|---|---|---|
| LUKS container | partition 1 of the drive | LUKS2, aes-xts-plain64, 512-bit key, label `adult-crypt` |
| crypttab | `adult UUID=<luks-uuid> none luks,noauto` | by UUID, so `sde`/`sdf` renaming doesn't matter |
| fstab | `/dev/mapper/adult /srv/storage/adult ext4 noauto,nofail,noatime 0 2` | `nofail`: a locked/unplugged drive never blocks boot |
| Helper | `/usr/local/sbin/adult` (`files/adult`) | wraps `cryptdisks_start/stop` + `mount/umount` |
| Samba | `/etc/samba/smb.conf` (`files/smb.conf`) | one share, `valid users = alan`, SMB3 only, macOS `fruit` settings, nmbd off |
| Firewall | ufw: 445/tcp from 192.168.1.0/24 only | Samba itself also binds only `lo`, `enp3s0`, `wlp2s0` and has `hosts allow` for the LAN |

Samba binds interfaces **by name**: with `interfaces = 192.168.1.0/24` it only listened on one of the two
LAN addresses (wired .211 and Wi-Fi .139 share the subnet).

## Rebuilding from scratch (new server or new drive)

Destructive steps are by hand on purpose. **Pick the drive by serial**, never by `sdX`:

```bash
D=/dev/disk/by-id/ata-WDC_WD50NDZM-11BCXS1_WD-WX42D56A450E      # check: lsblk -o NAME,SIZE,MODEL,SERIAL
sudo wipefs -a ${D}-part1; sudo wipefs -a $D                     # ERASES the drive
printf 'label: gpt\n,,L\n' | sudo sfdisk $D
sudo cryptsetup luksFormat --type luks2 --label adult-crypt ${D}-part1   # type YES, then the passphrase
sudo cryptsetup open ${D}-part1 adult
sudo mkfs.ext4 -L adult -m 0 /dev/mapper/adult
sudo ./install.sh "$(sudo cryptsetup luksUUID ${D}-part1)"       # crypttab, fstab, helper, Samba, ufw
sudo mount /srv/storage/adult && sudo chown alan:alan /srv/storage/adult && sudo chmod 700 /srv/storage/adult
sudo smbpasswd -a alan
```

To move the drive to another Linux machine: `sudo cryptsetup open /dev/sdX1 adult && sudo mount /dev/mapper/adult /mnt`.

## Notes

- **Re-running `ubuntu-bootstrap/01-ufw.sh`** (`ufw --force reset`) drops the Samba rule; re-run `install.sh`.
- `-m 0`: no root-reserved blocks (data-only disk), which frees ~230 GB.
- To change the passphrase: `sudo cryptsetup luksChangeKey <partition>`, then update the password manager entry.
