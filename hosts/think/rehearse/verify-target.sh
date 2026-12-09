#!/usr/bin/env bash
# Assert what ../install.sh was supposed to produce on the fake disk.
# Rehearsal only.   verify-target.sh <whole-disk device> <manifest dir>
set -euo pipefail

DISK=$(readlink -f "$1")
OUT=$2
case "${DISK##*/}" in
  nvme* | mmcblk*) P="${DISK}p" ;;
  *) P="$DISK" ;;
esac

ok() { echo "  ok    $*"; }
fail() { echo "  FAIL  $*" >&2; exit 1; }

T=$(mktemp -d)
MOUNTED=()
mnt() { # mnt <mountpoint> <mount args…>
  local mp=$1
  shift
  mount "$@" "$mp"
  MOUNTED+=("$mp")
}
unmount_all() {
  local i
  for ((i = ${#MOUNTED[@]} - 1; i >= 0; i--)); do umount "${MOUNTED[$i]}" || true; done
  MOUNTED=()
}
trap unmount_all EXIT

# ── the installed system, as NixOS will see it ──
mnt "$T" -o subvol=nixos-root "${P}3"
mnt "$T/nix" -o subvol=nixos-nix "${P}3"
mnt "$T/var" -o subvol=nixos-var "${P}3"
mnt "$T/boot/efi" /dev/disk/by-uuid/6B85-692E

[ -f "$T/etc/NIXOS" ] && ok "/etc/NIXOS" || fail "/etc/NIXOS missing"
if [ -f "$OUT/interrupted.log" ] && grep -q "THINK_ABORT_AFTER" "$OUT/interrupted.log"; then
  ok "an interrupted install was recovered from by simply running it again"
else
  fail "the interrupted first run did not happen — the re-run path was not exercised"
fi
[ -e "$T/nix/var/nix/profiles/system" ] && ok "system profile registered" || fail "no system profile"

# ── carried-over state ──
nm="$T/etc/NetworkManager/system-connections"
want=$(printf '[connection]\nid=home\npsk=ffffffffffff')
[ "$(cat "$nm/home.nmconnection" 2> /dev/null)" = "$want" ] \
  && ok "Wi-Fi profile: the copy with the newest mtime won (its deployment sorts last by name)" \
  || fail "home.nmconnection has the wrong content: $(head -c 80 "$nm/home.nmconnection" 2> /dev/null)"
[ -e "$nm/guest.nmconnection" ] && ok "profile that only exists in an older deployment was merged in" || fail "guest.nmconnection not carried"
[ "$(stat -c %a "$nm/home.nmconnection")" = 600 ] && ok "Wi-Fi profile still 0600" || fail "Wi-Fi profile mode changed"
ssh="$T/etc/ssh"
grep -q REHEARSALHOSTKEY "$ssh/ssh_host_ed25519_key.pub" 2> /dev/null && ok "SSH host key carried over" || fail "ssh host key not carried"
[ "$(stat -c %a "$ssh/ssh_host_ed25519_key")" = 600 ] && ok "SSH private host key still 0600" || fail "ssh host key mode wrong"
for f in ca.crt host.crt host.key; do
  [ "$(stat -c %a "$T/etc/nebula/$f")" = 440 ] && [ "$(stat -c %U "$T/etc/nebula/$f")" = root ] || fail "nebula $f missing or wrong mode"
done
ok "Nebula certs in /etc/nebula (0440, root)"
[ -f "$T/var/lib/bluetooth/AA:BB:CC:DD:EE:FF/11_22_33_44_55_66/info" ] && ok "Bluetooth pairing carried over" || fail "bluetooth state not carried"

# ── boot chain: NixOS beside Fedora's loader ──
esp="$T/boot/efi"
[ -f "$esp/EFI/systemd/systemd-bootx64.efi" ] && ok "systemd-boot on the ESP" || fail "systemd-boot missing"
# A boot entry is a Boot Loader Specification file plus its kernel and
# initrd under EFI/nixos (this nixpkgs; EFI/Linux/*.efi is the other
# layout sd-boot accepts).
n=$(find "$esp/loader/entries" -maxdepth 1 -name 'nixos-*.conf' 2> /dev/null | wc -l)
[ "$n" -ge 1 ] && ok "$n boot entry(ies) in loader/entries" || fail "no nixos-*.conf in $esp/loader/entries"
k=$(find "$esp/EFI/nixos" -maxdepth 1 -name '*.efi' 2> /dev/null | wc -l)
[ "$k" -ge 2 ] && ok "$k kernel/initrd file(s) under EFI/nixos" || fail "kernel or initrd missing under $esp/EFI/nixos"
echo "  info  the ESP has $(df -BM --output=avail "$esp" | tail -1 | tr -dc 0-9)M free with one generation"
# bootctl install always also replaces the fallback loader. That path is
# only used when no firmware entry matches; Fedora's own loader is what
# matters, and it is checked below.
cmp -s "$esp/EFI/BOOT/BOOTX64.EFI" "$esp/EFI/systemd/systemd-bootx64.efi" \
  && ok "EFI/BOOT/BOOTX64.EFI (the fallback path) now holds systemd-boot — bootctl always does that" \
  && echo "  info  Fedora's loader at that fallback path is gone; its real one, EFI/fedora, is not"

# ── Bluefin's files: untouched ──
unmount_all
mkdir -p "$T/esp" "$T/boot"
mnt "$T/esp" "${P}1"
mnt "$T/boot" "${P}2"
(cd "$T" && find esp boot -type f -exec sha256sum {} + | sort) > "$OUT/bluefin-boot.after"
diff <(grep ' boot/' "$OUT/bluefin-boot.before") <(grep ' boot/' "$OUT/bluefin-boot.after") > /dev/null \
  && ok "Bluefin's /boot byte-identical" || fail "Bluefin's /boot was modified"
while read -r line; do
  grep -Fxq "$line" "$OUT/bluefin-boot.after" || fail "a file of Fedora's loader changed or disappeared: $line"
done < <(grep ' esp/EFI/fedora/' "$OUT/bluefin-boot.before")
ok "Fedora's loader (EFI/fedora) byte-identical"

# ── home: carried in place, plus the snapshot ──
unmount_all
mkdir -p "$T/home" "$T/snap"
mnt "$T/home" -o subvol=home "${P}3"
mnt "$T/snap" -o subvol=home-pre-nixos "${P}3"
[ "$(cat "$T/home/crussell/Projects/demo/file.txt")" = "carried over, unchanged" ] && ok "home content intact" || fail "home content changed"
[ "$(stat -c %u:%g "$T/home/crussell")" = 1000:1000 ] && ok "home still owned by 1000:1000" || fail "home ownership changed"
[ -s "$T/home/crussell/.config/age/key.txt" ] && ok "agenix identity still in home" || fail "age identity gone"
[ "$(cat "$T/snap/crussell/Projects/demo/file.txt")" = "carried over, unchanged" ] && ok "home-pre-nixos snapshot exists with the same content" || fail "snapshot missing or wrong"
