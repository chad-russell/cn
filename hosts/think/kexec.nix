# The switch installer: the RAM-only system that `kexec-boot` (from
# ./kexec-bundle.nix) reboots the laptop into, so the switch needs no USB
# stick. ../README.md, "The switch".
#
# It runs entirely from memory (the netboot module: tmpfs root, the store
# as a squashfs inside the initrd), needs no network and prompts nobody.
# Its one job: run ../install.sh against the real disk, with the NixOS
# store fetched from a cache staged on that disk beforehand, then reboot
# into NixOS. The system to install arrives on the kernel command line,
# as think-switch.system=<store path>.
#
# ../rehearse/ exercises this very system: a stand-in for the running
# Bluefin kexecs into it from the VM, with `verifyTarget` set to the
# rehearsal's checks. For the laptop `verifyTarget` is null: there,
# install.sh's own checks are the verification.
{ config, lib, pkgs, verifyTarget ? null, ... }:

let
  bash = "${pkgs.bash}/bin/bash";
  install = ./install.sh;
  # The ESP's UUID: how the disk is recognised, as in install.sh.
  esp = "6B85-692E";
  # On one line on purpose: this lands in the middle of an `if`.
  verify = lib.optionalString (verifyTarget != null) ''
    && "${bash}" "${verifyTarget}" "$disk" "$out" "${install}" > "$out/verify.log" 2>&1'';
  # The netboot module and nixos-install's (tools.nix) are imported by
  # ./kexec-bundle.nix, which builds this system: a module list may not
  # name `pkgs`, as that is only known once the modules are read.
in {
  networking.hostName = "think-switch";
  system.stateVersion = lib.mkForce "26.05";

  systemd.services.think-switch = {
    description = "Install NixOS beside Bluefin, then reboot into it";
    wantedBy = [ "multi-user.target" ];
    after = [ "nix-daemon.service" "register-nix-paths.service" ];
    wants = [ "nix-daemon.service" ];
    path = with pkgs; [
      coreutils
      findutils
      gnugrep
      diffutils
      gawk
      gnused
      util-linux
      btrfs-progs
      git
      config.nix.package
      config.system.build.nixos-install
      "/run/current-system/sw/bin"
    ];
    serviceConfig = {
      Type = "oneshot";
      # To the screen too: this is all the human sees of the switch.
      StandardOutput = "journal+console";
      StandardError = "journal+console";
      TimeoutStartSec = "90min";
    };
    script = ''
      out=/var/lib/think-switch
      mkdir -p "$out"
      # The rehearsal ends with power-off, so QEMU exits; the laptop reboots.
      poweroff_after=no
      if grep -qw think-switch.poweroff /proc/cmdline; then poweroff_after=yes; fi

      # The disk, recognised the way install.sh insists on it: by the ESP.
      udevadm settle
      for _ in $(seq 1 30); do
        [ -e /dev/disk/by-uuid/${esp} ] && break
        sleep 1
      done
      espdev=$(readlink -f /dev/disk/by-uuid/${esp} || true)
      if [ -z "$espdev" ]; then
        echo "think-switch: FAIL"
        echo "No disk with the expected ESP was found. Nothing was changed."
        echo "Hold the power button to get back to Bluefin."
        if [ "$poweroff_after" = yes ]; then systemctl poweroff; fi
        exit 1
      fi
      # Partition 3 of that disk: nvme0n1p1 -> nvme0n1p3, vda1 -> vda3.
      data="''${espdev%1}3"
      disk=/dev/$(basename "$(readlink -f "/sys/class/block/$(basename "$espdev")/..")")
      echo "think-switch: installing onto $disk from memory. Several minutes; the screen may stay dark."
      export DISK="$disk" THINK_NO_PASSWORD=1
      # The system to install is named on the kernel command line
      # (kexec-bundle.nix): it is not part of this installer's own store.
      THINK_SYSTEM=$(tr ' ' '\n' < /proc/cmdline | sed -n 's/^think-switch\.system=//p')
      if [ -z "$THINK_SYSTEM" ]; then
        echo "think-switch: FAIL"
        echo "No system to install was given on the kernel command line. Nothing was changed."
        if [ "$poweroff_after" = yes ]; then systemctl poweroff; fi
        exit 1
      fi
      export THINK_SYSTEM
      export THINK_SUBSTITUTER="file:///mnt/home/crussell/.cache/think-switch/cache"

      if "${bash}" "${install}" > "$out/install.log" 2>&1 ${verify}; then
        result=PASS
      else
        result=FAIL
      fi

      # Did the firmware take the new loader as its first choice? bootctl
      # puts its "Linux Boot Manager" entry in front of the boot order. After
      # a kexec a few machines refuse EFI variable writes: NixOS would be
      # installed, but the firmware would keep booting Bluefin. This goes by
      # the order rather than by such an entry existing: this ThinkPad has
      # had systemd-boot before, and still carries old entries by that name.
      fw_entry=unknown
      efi=/sys/firmware/efi/efivars
      if [ -d "$efi" ]; then
        fw_entry=missing
        # 4 attribute bytes, then the order as little-endian 16-bit numbers.
        first=$(tail -c +5 "$efi/BootOrder-8be4df61-93ca-11d2-aa0d-00e098032b8c" 2> /dev/null \
          | od -An -v -tu2 | awk 'NR == 1 { print $1; exit }')
        if [ -n "$first" ]; then
          for f in "$efi/Boot$(printf '%04X' "$first")"-*; do
            [ -e "$f" ] || continue
            # A boot entry is attributes(4) + device path length(2), then
            # the description as UTF-16 — behind the 4 attribute bytes every
            # efivar carries. Without its NUL bytes, text. (Anchored, so a
            # mere mention does not count: this decides whether the laptop's
            # owner has anything left to do.)
            if tail -c +11 "$f" | tr -d '\000' | grep -a -q -e '^Linux Boot Manager' -e '^NixOS'; then
              fw_entry=present
            fi
          done
        fi
      fi

      # Keep the logs on the disk, in home, where they can be read from
      # Bluefin afterwards. The staged store is single-use: drop it.
      m=$(mktemp -d)
      if mount -o subvol=home "$data" "$m"; then
        keep="$m/crussell/.cache/think-switch"
        mkdir -p "$keep"
        cp "$out"/* "$keep"/
        if [ "$result" = PASS ]; then
          rm -rf "$keep/cache"
        fi
        chown -R 1000:1000 "$keep"
        umount "$m"
      fi
      rmdir "$m"

      echo
      echo "======================================================================"
      if [ -e "$out/verify.log" ]; then
        echo "think-switch: verify-begin"
        cat "$out/verify.log"
        echo "think-switch: verify-end"
      fi
      echo "think-switch: $result"
      echo "think-switch: firmware entry $fw_entry"
      if [ "$result" != PASS ]; then
        echo "NixOS was NOT installed, or not verified. Last output:"
        # The rehearsal's serial log gets it all: it is where a failure is
        # read afterwards. The laptop's screen gets the end of it.
        if [ "$poweroff_after" = yes ]; then
          cat "$out/install.log" || true
        else
          tail -n 25 "$out/install.log" || true
        fi
        cat "$out/verify.log" 2> /dev/null || true
        echo
        echo "Bluefin is untouched: hold the power button to get back to it."
        echo "The log is in ~/.cache/think-switch/install.log there."
        if [ "$poweroff_after" = yes ]; then systemctl poweroff; fi
        exit 1
      fi
      echo "NixOS is installed beside Bluefin."
      if [ "$fw_entry" = present ]; then
        echo "Rebooting into NixOS. Bluefin stays in the firmware boot menu (F12)."
      else
        echo "The firmware does not try the NixOS loader first, so the laptop will"
        echo "come back up in Bluefin. That is fixed from there: hosts/think/README.md,"
        echo "under 'If the laptop comes back up in Bluefin'."
      fi
      sync
      if [ "$poweroff_after" = yes ]; then systemctl poweroff; else systemctl reboot; fi
    '';
  };
}
