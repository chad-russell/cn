#!/usr/bin/env bash
# Install NixOS on the ThinkPad BESIDE Bluefin.
#
# Run as root, from a NixOS live USB or from the switch installer that
# kexec.nix boots into (../README.md, "The switch").
# Formats nothing: the disk keeps its three partitions, three btrfs
# subvolumes are added next to Bluefin's, and the existing `home` becomes
# /home exactly as it is — nothing is restored. Bluefin's own boot files
# are not touched, so it stays bootable until its subvolumes are deleted
# by hand.
#
#   hosts/think/install.sh
#
# The cn repo is already on the disk being installed (~/Code/cn in home),
# so nothing needs cloning: unless FLAKE is set, the script installs from
# that checkout, after checking that it carries this very script.
#
# Environment:
#   FLAKE=<path or URL>   the cn repo to install from (default: the one in home)
#   DISK=/dev/nvme0n1     whole-disk device; MUST carry the expected UUIDs
#   THINK_SYSTEM=<path>   install a prebuilt system closure instead of
#                         evaluating the flake (nixos-install --system)
#   THINK_SUBSTITUTER=<url>
#                         with THINK_SYSTEM: fetch that closure from this
#                         Nix store URL instead of the internet. The kexec
#                         installer points it at a cache staged on the disk.
#   THINK_NO_PASSWORD=1   non-interactive: no password prompts
#
# hosts/think/rehearse/ runs this script against a disk image with the
# same partition layout and UUIDs, so a change here is rehearsed before
# it reaches the laptop.
set -euo pipefail

DISK="${DISK:-/dev/nvme0n1}"
# Accept any spelling of the device (/dev/disk/by-id/…, by-path/…):
# partition names are derived from the real one.
DISK=$(readlink -f "$DISK")
MNT=/mnt
ESP_UUID="6B85-692E"
DATA_UUID="2e7eccf3-53e5-4e10-9aae-063eece0403c"

die() { echo "install.sh: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

# The repo is on the disk being installed. Its checkout is usable as the
# flake only if it carries this very script: that is the one thing that
# proves it is at least as new as the instructions being run. Anything
# else (a URL, another path) has to be given as FLAKE.
find_checkout() { # find_checkout <candidate dir>; prints the path
  local cand=$1
  if [ -f "$cand/hosts/think/install.sh" ] \
    && cmp -s "$cand/hosts/think/install.sh" "$0" \
    && git -c safe.directory="$cand" -C "$cand" rev-parse HEAD > /dev/null 2>&1; then
    echo "  installing from the checkout already in home: $cand" >&2
    echo "  at $(git -c safe.directory="$cand" -C "$cand" log -1 --format='%h %s' | cut -c1-72)" >&2
    printf '%s\n' "$cand"
  else
    die "no usable cn checkout in home — set FLAKE=<path or URL to the cn repo>"
  fi
}

# Self-test entry point for the rehearsal: run only the checkout check.
if [ "${1:-}" = "--find-checkout" ]; then
  find_checkout "$2"
  exit
fi

# ── Preflight ──────────────────────────────────────────────────────
[ "$(id -u)" -eq 0 ] || die "run as root"

# nvme/mmcblk disks name partitions <disk>pN, everything else <disk>N.
part() {
  case "${DISK##*/}" in
    nvme* | mmcblk*) echo "${DISK}p$1" ;;
    *) echo "${DISK}$1" ;;
  esac
}
P1=$(part 1)
P3=$(part 3)
for p in "$P1" "$(part 2)" "$P3"; do
  [ -b "$p" ] || die "$p does not exist — is DISK=$DISK the right whole-disk device?"
done
# The real disk, and nothing else: the script never formats, but it does
# add subvolumes and mount things, so it insists on recognising the disk.
uuid() { blkid -s UUID -o value "$1"; }
[ "$(uuid "$P1")" = "$ESP_UUID" ] || die "$P1 is not the expected ESP (UUID $ESP_UUID) — refusing to touch $DISK"
[ "$(uuid "$P3")" = "$DATA_UUID" ] || die "$P3 does not have UUID $DATA_UUID — refusing to touch $DISK"
[ "$(findmnt -n -o UUID /)" != "$DATA_UUID" ] || die "this system is running from $DISK — boot the live USB first"

MOUNTED=()
mnt() { # mnt <mountpoint> mount-args…
  local mp=$1
  shift
  mount "$@" "$mp"
  MOUNTED+=("$mp")
}
umnt() { # udev briefly holds freshly mounted filesystems; give it a moment
  umount "$1" 2> /dev/null || {
    sleep 2
    umount "$1"
  }
}
cleanup() {
  local i
  # Last mounted, first unmounted: children before their parents.
  for ((i = ${#MOUNTED[@]} - 1; i >= 0; i--)); do umnt "${MOUNTED[$i]}" || true; done
}
trap cleanup EXIT

# ── 1. Look at the data partition ──────────────────────────────────
step "Checking the data partition ($P3)"
TOP=$(mktemp -d)
mnt "$TOP" -o subvol=/ "$P3"

avail=$(df -BG --output=avail "$TOP" | tail -1 | tr -dc 0-9)
[ "$avail" -ge 30 ] || die "only ${avail}G free on $P3; the first boot needs ~11G of store — make room first"
[ -d "$TOP/home" ] || die "no \`home\` subvolume at the top of $P3 — not the layout ../disk-config.nix describes"
# A run that did not finish leaves the nixos-* subvolumes behind. They are
# this script's alone, so remove them and start over — unless NixOS was
# actually installed, which is not something to undo by accident.
PARTIAL=0
for s in nixos-root nixos-nix nixos-var; do
  [ -e "$TOP/$s" ] && PARTIAL=1
done
if [ "$PARTIAL" = 1 ]; then
  if [ -d "$TOP/nixos-root" ]; then
    PROBE=$(mktemp -d)
    mount -o subvol=nixos-root,ro "$P3" "$PROBE"
    INSTALLED=0
    [ -f "$PROBE/etc/NIXOS" ] && INSTALLED=1
    umnt "$PROBE"
    [ "$INSTALLED" = 0 ] || die "NixOS is already installed on this disk — to redo it, remove the nixos-* subvolumes by hand"
  fi
  step "Removing what an interrupted earlier run left behind"
  for s in nixos-var nixos-nix nixos-root; do
    [ -e "$TOP/$s" ] && btrfs subvolume delete "$TOP/$s"
  done
fi

# ── 2. Snapshot home ───────────────────────────────────────────────
# Copy-on-write, so instant and free. It is not mounted by NixOS and
# the restic job (--one-file-system) never crosses into it; delete it
# once the new system is trusted:
#   btrfs subvolume delete /path/to/data-top/home-pre-nixos
step "Snapshotting home -> home-pre-nixos (copy-on-write, instant)"
if [ -d "$TOP/home-pre-nixos" ]; then
  echo "  the snapshot from the earlier run is still there; keeping it"
else
  btrfs subvolume snapshot "$TOP/home" "$TOP/home-pre-nixos"
fi

# ── 3. Create the NixOS subvolumes ─────────────────────────────────
step "Creating subvolumes nixos-root, nixos-nix, nixos-var"
for s in nixos-root nixos-nix nixos-var; do
  btrfs subvolume create "$TOP/$s"
done
# Rehearsal hook only (hosts/think/rehearse): stop here so a second run
# has to prove that an interrupted install can simply be run again.
if [ "${THINK_ABORT_AFTER:-}" = subvolumes ]; then
  die "aborting as asked (THINK_ABORT_AFTER=subvolumes)"
fi
umnt "$TOP"
MOUNTED=()

# ── 4. Mount the target: exactly what disk-config.nix declares ─────
step "Mounting the target under $MNT"
mkdir -p "$MNT"
mnt "$MNT" -o subvol=nixos-root "$P3"
mkdir -p "$MNT/nix" "$MNT/var" "$MNT/home" "$MNT/boot/efi"
mnt "$MNT/nix" -o subvol=nixos-nix "$P3"
mnt "$MNT/var" -o subvol=nixos-var "$P3"
mnt "$MNT/home" -o subvol=home "$P3"
mnt "$MNT/boot/efi" "$P1"

# ── 5. Carry over state that does not live in /home ────────────────
# Bluefin keeps a few machine-local things in /etc and /var, outside both
# /home and the restic backup. They are still on disk in Bluefin's own
# subvolumes, so copy them across instead of re-entering anything.
step "Carrying over system state from Bluefin (Wi-Fi profiles, SSH host keys, …)"
OLD=$(mktemp -d)
mnt "$OLD" -o subvol=root,ro "$P3"
OLDVAR=$(mktemp -d)
mnt "$OLDVAR" -o subvol=var,ro "$P3"

# Bluefin keeps several ostree deployments, each with its own /etc, and
# their names do not order them: on the real disk three share the serial
# ".0" (the serial only separates deployments with the same boot
# checksum). The deployment booted most recently holds the live /etc,
# and a profile edited later carries a newer mtime there. ostree copies
# /etc with mtimes preserved, so: take every file from every deployment
# and let the newest modification time win per file.
mapfile -t DEPLOYMENTS < <(
  find "$OLD/ostree/deploy/fedora/deploy" -maxdepth 1 -mindepth 1 -type d -name '*.[0-9]*' 2> /dev/null | sort
)
[ "${#DEPLOYMENTS[@]}" -gt 0 ] || die "no ostree deployments under $OLD — not the expected disk"

carried=0
# crussell's password hash from Bluefin's /etc/shadow (never printed):
# with it the same password keeps working, and it is what unlocks the
# carried-over GNOME keyring. It also makes an unattended install
# possible. Newest shadow wins, like the files.
SHADOW_MTIME=0
CRUSSELL_HASH=
carry() { # carry <file> <destination dir> — newest modification time wins
  local dest
  dest=$2/$(basename "$1")
  if [ -e "$dest" ]; then
    [ "$(stat -c %Y "$1")" -gt "$(stat -c %Y "$dest")" ] || return 0
    rm -f "$dest"
  fi
  cp -a "$1" "$dest" # -a keeps the mtime, so later comparisons stay honest
  carried=$((carried + 1))
}
for d in "${DEPLOYMENTS[@]}"; do
  [ -d "$d/etc" ] || continue
  echo "  from $(basename "$d")"
  # Wi-Fi and wired profiles, secrets included: these live in /etc, so
  # they are in neither /home nor the backup.
  mkdir -p "$MNT/etc/NetworkManager/system-connections"
  for f in "$d"/etc/NetworkManager/system-connections/*; do
    [ -e "$f" ] && carry "$f" "$MNT/etc/NetworkManager/system-connections"
  done
  # SSH host keys: reused, so nothing that knows this host (bee, bees)
  # ever sees a changed key. NixOS only generates the ones that are missing.
  mkdir -p "$MNT/etc/ssh"
  for f in "$d"/etc/ssh/ssh_host_*; do
    [ -e "$f" ] && carry "$f" "$MNT/etc/ssh"
  done
  if [ -f "$d/etc/shadow" ]; then
    h=$(awk -F: '$1 == "crussell" && $2 !~ /^[!*]/ { print $2; exit }' "$d/etc/shadow")
    m=$(stat -c %Y "$d/etc/shadow")
    if [ -n "$h" ] && [ "$m" -gt "$SHADOW_MTIME" ]; then
      CRUSSELL_HASH=$h
      SHADOW_MTIME=$m
    fi
  fi
done
if [ -n "$CRUSSELL_HASH" ]; then
  # Three characters: the scheme ($6$ or $y$), nothing secret.
  echo "  will keep crussell's password (hash scheme $(printf '%.3s' "$CRUSSELL_HASH"))"
fi
# Bluetooth pairings, if any.
if [ -d "$OLDVAR/lib/bluetooth" ]; then
  mkdir -p "$MNT/var/lib/bluetooth"
  cp -a -n "$OLDVAR/lib/bluetooth/." "$MNT/var/lib/bluetooth/"
fi
echo "  carried $carried file(s)"

# Nebula certs: the old rootful quadlet kept them in a podman volume,
# seeded from nebula/pki by `cjust nebula`.
NEB="$OLDVAR/lib/containers/storage/volumes/nebula-config/_data"
if [ ! -f "$NEB/ca.crt" ]; then
  # Not where a default rootful podman keeps named volumes. Look anywhere
  # on the old /var before refusing.
  NEB=$(find "$OLDVAR" -type f -name host.key -path "*/nebula-config/_data" -printf "%h\n" 2> /dev/null | head -n1)
fi
mkdir -p "$MNT/etc/nebula"
for f in ca.crt host.crt host.key; do
  [ -f "$NEB/$f" ] || die "Nebula cert $NEB/$f not found — on Bluefin run \`cjust nebula\` to re-seed the volume, then retry"
  install -m 0440 "$NEB/$f" "$MNT/etc/nebula/$f"
done
umnt "$OLDVAR"
umnt "$OLD"
# What is still mounted, in mount order (cleanup unmounts in reverse).
MOUNTED=("$MNT" "$MNT/nix" "$MNT/var" "$MNT/home" "$MNT/boot/efi")

# The agenix identity is in /home. Without it the restic secrets fail to
# decrypt during activation, which would stop the first boot in the
# emergency shell — so refuse now rather than there.
AGE_ID="$MNT/home/crussell/.config/age/key.txt"
[ -s "$AGE_ID" ] || die "$AGE_ID is missing: agenix cannot decrypt secrets without it (copy it from bees — see AGENTS.md, Secrets)"

# ── 6. Install ─────────────────────────────────────────────────────
# Downloads ~11G of store and runs the activation (users, units, agenix,
# and systemd-boot onto the ESP next to Fedora's loader).
step "Installing (downloads the store, then activates — a few minutes)"
args=()
[ -n "${THINK_NO_PASSWORD:-}" ] && args+=(--no-root-passwd)
if [ -n "${THINK_SYSTEM:-}" ] && [ -n "${THINK_SUBSTITUTER:-}" ]; then
  # Unattended (the kexec installer): the store is already on this disk.
  nixos-install --root "$MNT" --system "$THINK_SYSTEM" "${args[@]}" \
    --substituters "$THINK_SUBSTITUTER" --option require-sigs false
elif [ -n "${THINK_SYSTEM:-}" ]; then
  nixos-install --root "$MNT" --system "$THINK_SYSTEM" "${args[@]}"
else
  if [ -z "${FLAKE:-}" ]; then
    FLAKE=$(find_checkout "$MNT/home/crussell/Code/cn")
  fi
  nixos-install --root "$MNT" --flake "$FLAKE#think" "${args[@]}"
fi

# ── 7. Password ────────────────────────────────────────────────────
if [ -n "$CRUSSELL_HASH" ]; then
  step "Keeping crussell's password from Bluefin"
  chpasswd_bin=$(ls "$MNT"/nix/store/*-shadow-*/bin/chpasswd | head -n1)
  printf 'crussell:%s\n' "$CRUSSELL_HASH" | chroot "$MNT" "${chpasswd_bin#"$MNT"}" -e
elif [ -z "${THINK_NO_PASSWORD:-}" ]; then
  step "Password for crussell"
  echo "No Bluefin password hash was found, so set one here."
  echo "Use the SAME password as on Fedora: the carried-over GNOME keyring"
  echo "(saved browser and app secrets) unlocks with it at login."
  passwd_bin=$(ls "$MNT"/nix/store/*-shadow-*/bin/passwd | head -n1)
  chroot "$MNT" "${passwd_bin#"$MNT"}" crussell
fi

# ── 8. Check ───────────────────────────────────────────────────────
step "Checking the result"
[ -f "$MNT/etc/NIXOS" ] || die "$MNT/etc/NIXOS is missing — nixos-install did not complete"
ESP="$MNT/boot/efi"
[ -e "$ESP/EFI/systemd/systemd-bootx64.efi" ] || die "systemd-boot was not installed on the ESP"
# A boot entry: a Boot Loader Specification file, with its kernel + initrd
# under EFI/nixos (older nixpkgs: a combined EFI/Linux/*.efi).
if ! ls "$ESP"/loader/entries/nixos-*.conf > /dev/null 2>&1 \
  && ! ls "$ESP"/EFI/nixos/*.efi > /dev/null 2>&1 \
  && ! ls "$ESP"/EFI/Linux/*.efi > /dev/null 2>&1; then
  die "systemd-boot is on the ESP but there is no boot entry — do not reboot, investigate"
fi
echo "The ESP now has $(df -BM --output=avail "$ESP" | tail -1 | tr -dc 0-9)M free (each generation is ~57M)."
echo "ESP now contains:"
ls "$ESP/EFI" | sed 's/^/  /'
if [ -d "$ESP/EFI/fedora" ]; then
  echo "Fedora's loader (EFI/fedora) is untouched. Note EFI/BOOT/BOOTX64.EFI — the"
  echo "path firmware uses only when no entry matches — now holds systemd-boot."
fi

echo
echo "Done. Reboot and take the NixOS entry (it is now first in the firmware"
echo "boot order); Fedora's loader is still in the firmware boot menu."
echo "Next: the cutover checklist in hosts/think/README.md."
