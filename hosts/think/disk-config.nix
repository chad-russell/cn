# ── think: disk layout ──────────────────────────────────────────────
#
# DESCRIBES the disk this ThinkPad T14 Gen 6 already has; it does not
# create anything (unlike the servers' disko layouts). Nothing is
# formatted, so Bluefin's own boot entry stays intact as a fallback.
#
#   nvme0n1p1  600M  vfat   ESP  → /boot/efi  (NixOS kernel + initrd land
#                                    here too: ~55M per generation against
#                                    the ~586M that was free)
#   nvme0n1p2  2G    ext4   Bluefin's /boot — not mounted by NixOS, untouched
#   nvme0n1p3  475G  btrfs
#     root         ostree deployment root   (Bluefin)
#     var          Bluefin /var
#     home      →  /home       carried over in place
#     nixos-root →  /
#     nixos-nix  →  /nix
#     nixos-var  →  /var
#
# install.sh creates the three nixos-* subvolumes beside Bluefin's and
# mounts all of this under /mnt. `home` is the existing subvolume: same
# logins, Flatpak app data and bubblebox store, no restore.

let
  btrfs = subvol: {
    device = "/dev/disk/by-uuid/2e7eccf3-53e5-4e10-9aae-063eece0403c";
    fsType = "btrfs";
    options = [ "subvol=${subvol}" "ssd" "discard=async" "space_cache=v2" ];
  };
in {
  fileSystems."/" = btrfs "nixos-root";

  # The store has to be there before stage 2 runs.
  fileSystems."/nix" = (btrfs "nixos-nix") // { neededForBoot = true; };

  fileSystems."/var" = btrfs "nixos-var";

  # The agenix identity lives under /home, so secrets cannot be
  # decrypted until it is mounted — same trap modules/base-server.nix
  # documents (bees, 2026-06-13 power outage).
  fileSystems."/home" = (btrfs "home") // { neededForBoot = true; };

  fileSystems."/boot/efi" = {
    device = "/dev/disk/by-uuid/6B85-692E";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  swapDevices = [ ];
}
