#!/usr/bin/env bash
# Assert what ../install.sh was supposed to produce on the fake disk.
# Rehearsal only.   verify-target.sh <whole-disk device> <output dir> <install.sh>
#
# Runs inside the switch installer, right after the install. It needs
# what fake-laptop.sh staged in home: Bluefin's own file manifest, and
# the log of the interrupted first run. Results go to <output dir>.
set -euo pipefail

DISK=$(readlink -f "$1")
OUT=$2
INSTALL_SH=$3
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
# The profile is a chain of symlinks into /nix/store — absolute, so
# dangling from this installer, whose own store does not hold the system.
# Resolve it by hand, and compare with the system this installer was told
# to install (kexec-bundle.nix puts it on the kernel command line).
want_sys=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^think-switch\.system=//p')
got_sys=
if [ -L "$T/nix/var/nix/profiles/system" ]; then
  link=$(readlink "$T/nix/var/nix/profiles/system")
  case "$link" in /*) ;; *) link="$T/nix/var/nix/profiles/$link" ;; esac
  [ -L "$link" ] && got_sys=$(readlink "$link")
fi
if [ -n "$want_sys" ] && [ "$got_sys" = "$want_sys" ] && [ -e "$T/nix/store/${got_sys#/nix/store/}" ]; then
  ok "the system profile points at the system this installer was told to install, and it is in the installed store"
else
  fail "the system profile does not point at the system to install ('$got_sys', wanted '$want_sys')"
fi
new_hash=$(awk -F: '$1 == "crussell" { print $2 }' "$T/etc/shadow" 2> /dev/null || true)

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

# ── the firmware: the new loader is its first choice ──
# bootctl puts its entry in front of the boot order, from an installer that
# got here by kexec. By the order, not by such an entry existing: the real
# ThinkPad still carries old ones by that name. If this did not work, the
# laptop would come back up in Bluefin for good.
fw=unknown
efi=/sys/firmware/efi/efivars
if [ -d "$efi" ]; then
  fw=missing
  # 4 attribute bytes, then the order as little-endian 16-bit numbers.
  first=$(tail -c +5 "$efi/BootOrder-8be4df61-93ca-11d2-aa0d-00e098032b8c" 2> /dev/null \
    | od -An -v -tu2 | awk 'NR == 1 { print $1; exit }')
  if [ -n "$first" ]; then
    for f in "$efi/Boot$(printf '%04X' "$first")"-*; do
      [ -e "$f" ] || continue
      # A boot entry is attributes(4) + device path length(2), then the
      # description as UTF-16 — behind the 4 attribute bytes every efivar
      # carries. Without its NUL bytes, text. (Anchored, so a mere mention
      # elsewhere in the entry does not count.)
      if tail -c +11 "$f" | tr -d '\000' | grep -a -q '^Linux Boot Manager'; then fw=present; fi
    done
  fi
fi
[ "$fw" = present ] \
  && ok "the firmware's first choice is systemd-boot (EFI variables could be written after a kexec)" \
  || fail "systemd-boot is not the firmware's first choice ($fw): the laptop would keep booting Bluefin"

# ── home, the snapshot, Bluefin's own files, and crussell's password ──
unmount_all
mkdir -p "$T/bluefin" "$T/home" "$T/snap" "$T/esp" "$T/boot"
mnt "$T/bluefin" -o subvol=root,ro "${P}3"
mnt "$T/home" -o subvol=home "${P}3"
mnt "$T/snap" -o subvol=home-pre-nixos "${P}3"
mnt "$T/esp" "${P}1"
mnt "$T/boot" "${P}2"

[ "$(cat "$T/home/crussell/Projects/demo/file.txt")" = "carried over, unchanged" ] && ok "home content intact" || fail "home content changed"
[ "$(stat -c %u:%g "$T/home/crussell")" = 1000:1000 ] && ok "home still owned by 1000:1000" || fail "home ownership changed"
[ -s "$T/home/crussell/.config/age/key.txt" ] && ok "agenix identity still in home" || fail "age identity gone"
[ "$(cat "$T/snap/crussell/Projects/demo/file.txt")" = "carried over, unchanged" ] && ok "home-pre-nixos snapshot exists with the same content" || fail "snapshot missing or wrong"
SW="$T/home/crussell/.cache/think-switch"

# The password: expected is the hash in the newest /etc/shadow among
# Bluefin's deployments. Compared, never printed.
old_hash=
old_mtime=0
for d in $(find "$T/bluefin/ostree/deploy/fedora/deploy" -maxdepth 1 -mindepth 1 -type d -name '*.[0-9]*' | sort); do
  [ -f "$d/etc/shadow" ] || continue
  h=$(awk -F: '$1 == "crussell" && $2 !~ /^[!*]/ { print $2; exit }' "$d/etc/shadow")
  [ -n "$h" ] || continue
  m=$(stat -c %Y "$d/etc/shadow")
  if [ "$m" -gt "$old_mtime" ]; then
    old_hash=$h
    old_mtime=$m
  fi
done
[ -n "$new_hash" ] && [ "$new_hash" = "$old_hash" ] \
  && ok "crussell's password hash was carried over from Bluefin (the newest deployment's)" \
  || fail "crussell's password hash in the new system differs from Bluefin's"
[ "$(printf '%.3s' "$new_hash")" = '$y$' ] \
  && ok "and it is a yescrypt hash, Fedora's scheme — carried as is, not re-hashed" \
  || fail "the carried password hash is not the yescrypt one the rehearsal staged"

(cd "$T" && find esp boot -type f -exec sha256sum {} + | sort) > "$OUT/bluefin-boot.after"
diff <(grep ' boot/' "$SW/bluefin-boot.before") <(grep ' boot/' "$OUT/bluefin-boot.after") > /dev/null \
  && ok "Bluefin's /boot byte-identical" || fail "Bluefin's /boot was modified"
while read -r line; do
  grep -Fxq "$line" "$OUT/bluefin-boot.after" || fail "a file of Fedora's loader changed or disappeared: $line"
done < <(grep ' esp/EFI/fedora/' "$SW/bluefin-boot.before")
ok "Fedora's loader (EFI/fedora) byte-identical"

# ── the re-run ──
# The stand-in interrupted one run on purpose before handing over; this
# install recovered from what it left.
if [ -f "$SW/interrupted.log" ] && grep -q "THINK_ABORT_AFTER" "$SW/interrupted.log"; then
  ok "an interrupted install was recovered from by simply running it again"
else
  fail "the interrupted first run did not happen — the re-run path was not exercised"
fi

# ── the default flake: the cn checkout already in home ──
# With no FLAKE given, install.sh (run from a live USB) installs from
# ~/Code/cn on the disk — provided that checkout carries this very script.
CN="$T/home/crussell/Code/cn"
got=$("$BASH" "$INSTALL_SH" --find-checkout "$CN" 2>/dev/null || true)
[ "$got" = "$CN" ] && ok "a checkout carrying this very script is accepted as the flake" || fail "the on-disk checkout was not accepted: '$got'"
BAD=$(mktemp -d)
cp -a "$CN/." "$BAD/"
echo "# not the same script any more" >> "$BAD/hosts/think/install.sh"
if "$BASH" "$INSTALL_SH" --find-checkout "$BAD" > /dev/null 2>&1; then
  fail "a checkout whose install.sh differs was accepted"
fi
ok "a checkout whose install.sh differs is refused"
rm -rf "$BAD"
