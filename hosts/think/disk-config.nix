# ── think: disk layout ──────────────────────────────────────────────
#
# DESCRIBES the disk this ThinkPad T14 Gen 6 has; it does not create
# anything (unlike the servers' disko layouts). The subvolumes were made
# by hand, and a reinstall has to make them again (README.md,
# "Reinstall").
#
#   nvme0n1p1  600M  vfat   ESP  → /boot/efi  (systemd-boot; NixOS
#                                    kernel + initrd land here too: ~55M
#                                    per generation)
#   nvme0n1p2  2G    ext4   unused: Bluefin's /boot until 2026-12-10
#   nvme0n1p3  475G  btrfs
#     home      →  /home       carried over in place from Bluefin
#     nixos-root →  /
#     nixos-nix  →  /nix
#     nixos-var  →  /var
#
# `home` is the subvolume Bluefin already had: same logins, Flatpak app
# data and bubblebox store, nothing restored.

let
  btrfs = subvol: {
    device = "/dev/disk/by-uuid/2e7eccf3-53e5-4e10-9aae-063eece0403c";
    fsType = "btrfs";
    options = [
      "subvol=${subvol}"
      "ssd"
      "discard=async"
      "space_cache=v2"
    ];
  };
in
{
  fileSystems."/" = btrfs "nixos-root";

  # The store has to be there before stage 2 runs.
  fileSystems."/nix" = (btrfs "nixos-nix") // {
    neededForBoot = true;
  };

  fileSystems."/var" = btrfs "nixos-var";

  # The agenix identity lives under /home, so secrets cannot be
  # decrypted until it is mounted — same trap modules/base-server.nix
  # documents (bees, 2026-06-13 power outage).
  fileSystems."/home" = (btrfs "home") // {
    neededForBoot = true;
  };

  fileSystems."/boot/efi" = {
    device = "/dev/disk/by-uuid/6B85-692E";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  swapDevices = [ ];
}
