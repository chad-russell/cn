#!/usr/bin/env bash
# Build a stand-in for the ThinkPad's disk: the same partition layout and
# filesystem UUIDs as the real nvme0n1, plus a little Bluefin-shaped state
# for ../install.sh to carry over. Rehearsal only — destroys <disk>.
#
#   fake-laptop.sh <whole-disk device> <rehearsal age identity> <dir with cache/> <install.sh> <crussell password hash>
set -euo pipefail

DISK=$(readlink -f "$1")
IDENTITY=$2
OUT=$3
INSTALL_SH=$4
PASSWORD_HASH=$5

ESP_ID=6B85692E # vfat volume id == UUID 6B85-692E
BOOT_UUID=9b976162-d4be-4b8b-a71d-6c5b7a6ec943
DATA_UUID=2e7eccf3-53e5-4e10-9aae-063eece0403c

case "${DISK##*/}" in
  nvme* | mmcblk*) P="${DISK}p" ;;
  *) P="$DISK" ;;
esac

echo "fake-laptop: partitioning $DISK"
sgdisk --zap-all "$DISK" > /dev/null
sgdisk -n 1:0:+600M -t 1:EF00 -c 1:ESP "$DISK" > /dev/null
sgdisk -n 2:0:+2G -t 2:8300 -c 2:boot "$DISK" > /dev/null
sgdisk -n 3:0:0 -t 3:8300 -c 3:data "$DISK" > /dev/null
udevadm settle

echo "fake-laptop: filesystems"
mkfs.vfat -F 32 -n ESP -i "$ESP_ID" "${P}1" > /dev/null
mkfs.ext4 -F -q -L boot -U "$BOOT_UUID" "${P}2"
mkfs.btrfs -q -L data -U "$DATA_UUID" "${P}3"

T=$(mktemp -d)
trap 'umount -R "$T" 2> /dev/null || true' EXIT

# Bluefin's /boot (ext4) and its loader on the ESP. A checksum of both is
# saved so verify-target.sh can prove install.sh left them alone.
mkdir -p "$T/esp" "$T/boot"
mount "${P}1" "$T/esp"
mkdir -p "$T/esp/EFI/fedora" "$T/esp/EFI/BOOT"
echo "fedora shim stand-in" > "$T/esp/EFI/fedora/shimx64.efi"
echo "fedora grub stand-in" > "$T/esp/EFI/fedora/grubx64.efi"
echo "fedora fallback loader stand-in" > "$T/esp/EFI/BOOT/BOOTX64.EFI"
mount "${P}2" "$T/boot"
mkdir -p "$T/boot/ostree/fedora-aaaa/vmlinuz-dir" "$T/boot/loader.0/entries"
echo "7.3.4 stand-in kernel" > "$T/boot/ostree/fedora-aaaa/vmlinuz-dir/vmlinuz"
echo "title Fedora Linux 45 stand-in" > "$T/boot/loader.0/entries/ostree-2.conf"
# Kept aside until home exists; copied there at the end, where the
# installer's verify-target.sh will find it.
MANIFEST=$(mktemp)
(cd "$T" && find esp boot -type f -exec sha256sum {} + | sort) > "$MANIFEST"
umount "$T/boot" "$T/esp"

# Bluefin's btrfs: root (ostree), var, home.
mount "${P}3" "$T"
btrfs subvolume create "$T/root" "$T/var" "$T/home" > /dev/null

# Three ostree deployments, as the real disk has them. The serial only
# separates deployments that share a boot checksum, so all three are
# ".0" and the names order nothing. Whichever was booted most recently
# holds the live /etc, where an edited profile has the newest mtime. The
# live one here sorts LAST by name, on purpose: install.sh has to go by
# modification time, not by directory order.
OLDEST="$T/root/ostree/deploy/fedora/deploy/00000000aaaa.0"
MIDDLE="$T/root/ostree/deploy/fedora/deploy/11111111bbbb.0"
LIVE="$T/root/ostree/deploy/fedora/deploy/ffffffffffff.0"
for d in "$OLDEST" "$MIDDLE" "$LIVE"; do
  mkdir -p "$d/etc/NetworkManager/system-connections" "$d/etc/ssh"
  printf 'ssh-ed25519 AAAAREHEARSALHOSTKEY rehearsal stand-in\n' > "$d/etc/ssh/ssh_host_ed25519_key.pub"
  printf 'REHEARSAL-HOST-KEY-NOT-REAL\n' > "$d/etc/ssh/ssh_host_ed25519_key"
  printf '[connection]\nid=home\npsk=%s\n' "$(basename "$d" | cut -c1-12)" \
    > "$d/etc/NetworkManager/system-connections/home.nmconnection"
done
printf '[connection]\nid=guest\n' > "$OLDEST/etc/NetworkManager/system-connections/guest.nmconnection"
# crussell's password hash in each deployment's /etc/shadow, as Bluefin
# keeps it: the live deployment's is the newest, so that one must win.
for d in "$OLDEST" "$MIDDLE" "$LIVE"; do
  printf 'root:*:20000:0:99999:7:::\ncrussell:$6$not-the-one-to-keep:20100:0:99999:7:::\n' > "$d/etc/shadow"
  chmod 600 "$d/etc/shadow"
done
printf 'root:*:20000:0:99999:7:::\ncrussell:%s:20100:0:99999:7:::\n' "$PASSWORD_HASH" > "$LIVE/etc/shadow"
touch -d '200 days ago' "$OLDEST/etc/shadow"
touch -d '100 days ago' "$MIDDLE/etc/shadow"
chmod 600 "$OLDEST"/etc/ssh/ssh_host_ed25519_key "$MIDDLE"/etc/ssh/ssh_host_ed25519_key \
  "$LIVE"/etc/ssh/ssh_host_ed25519_key "$OLDEST"/etc/NetworkManager/system-connections/* \
  "$MIDDLE"/etc/NetworkManager/system-connections/* "$LIVE"/etc/NetworkManager/system-connections/*
# mtimes: the live deployment's copies were edited last; ostree preserves
# them when it copies /etc forward.
touch -d '200 days ago' "$OLDEST"/etc/NetworkManager/system-connections/*
touch -d '100 days ago' "$MIDDLE"/etc/NetworkManager/system-connections/*
# Nebula certs where the old rootful quadlet's podman volume kept them,
# and Bluetooth pairings.
NEB="$T/var/lib/containers/storage/volumes/nebula-config/_data"
mkdir -p "$NEB" "$T/var/lib/bluetooth/AA:BB:CC:DD:EE:FF/11_22_33_44_55_66"
printf 'rehearsal ca\n' > "$NEB/ca.crt"
printf 'rehearsal cert\n' > "$NEB/host.crt"
printf 'rehearsal key\n' > "$NEB/host.key"
printf '[Info]\nName=Rehearsal Mouse\n' > "$T/var/lib/bluetooth/AA:BB:CC:DD:EE:FF/11_22_33_44_55_66/info"
# Home as the laptop has it: a cn checkout carrying this very script (the
# thing install.sh installs from when no FLAKE is given), owned by 1000.
CN="$T/home/crussell/Code/cn"
mkdir -p "$CN/hosts/think"
cp "$INSTALL_SH" "$CN/hosts/think/install.sh"
git -c safe.directory='*' -c init.defaultBranch=main init -q "$CN"
git -c safe.directory='*' -C "$CN" add -A
git -c safe.directory='*' -C "$CN" -c user.name=rehearsal -c user.email=rehearsal@invalid \
  commit -q -m "cn stand-in"
# The staged NixOS store (a file:// binary cache), where the laptop has
# it: in home, which is why the installer needs no network.
mkdir -p "$T/home/crussell/.cache/think-switch"
cp -a "$OUT/cache" "$T/home/crussell/.cache/think-switch/cache"
install -m 644 "$MANIFEST" "$T/home/crussell/.cache/think-switch/bluefin-boot.before"
rm -f "$MANIFEST"
# agenix identity in place.
mkdir -p "$T/home/crussell/.config/age" "$T/home/crussell/Projects/demo"
install -m 600 "$IDENTITY" "$T/home/crussell/.config/age/key.txt"
echo "carried over, unchanged" > "$T/home/crussell/Projects/demo/file.txt"
chown -R 1000:1000 "$T/home/crussell"
umount "$T"
echo "fake-laptop: done"
