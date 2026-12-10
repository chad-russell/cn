# The rehearsal's stand-in for the running Bluefin: the "live" system
# that hands the laptop over to the switch installer.
#
# Deliberately NOT the think config. A plain NixOS VM with the tools to
# build the fake ThinkPad disk, that disk attached, and the rehearsal's
# files on a 9p share. Its oneshot unit builds the fake disk (the staged
# store cache in home included), interrupts one install on purpose — what
# a power cut during the switch leaves behind — and then runs the
# bundle's kexec-boot, the same script the laptop runs. From there the
# switch installer takes over in RAM: it recovers from the interrupted
# run, installs from the staged cache, verifies, and powers the VM off.
# The runner (./runner.nix) then boots the disk.
{ config, lib, pkgs, rehearsal, ... }:

let bash = "${pkgs.bash}/bin/bash";
in {
  networking.hostName = "rehearsal";
  system.stateVersion = lib.mkForce "26.05";

  environment.systemPackages = with pkgs; [
    btrfs-progs
    dosfstools
    e2fsprogs
    gptfdisk
    git
  ];

  virtualisation = {
    memorySize = 6144;
    cores = 6;
    diskSize = 4096;
    graphics = false;
    # EFI variables: the installer writes its boot entry into the same
    # store the runner boots from afterwards.
    useEFIBoot = true;
    qemu = {
      consoles = [ "ttyS0" ];
      drives = [{
        name = "laptop";
        file = ''"$REHEARSAL_DIR"/laptop.img'';
        driveExtraOpts = {
          format = "raw";
          cache = "unsafe";
        };
        deviceExtraOpts.serial = "think-rehearsal-disk";
      }];
    };
    sharedDirectories.rehearsal = {
      source = ''"$REHEARSAL_DIR"'';
      target = "/rehearsal";
      securityModel = "none";
    };
  };

  systemd.services.rehearsal = {
    description = "think switch rehearsal: stand-in for Bluefin";
    wantedBy = [ "multi-user.target" ];
    after = [ "rehearsal.mount" "local-fs.target" ];
    # Everything the scripts call by name.
    path = with pkgs; [
      coreutils
      findutils
      gnugrep
      diffutils
      gawk
      gnused
      util-linux
      btrfs-progs
      dosfstools
      e2fsprogs
      gptfdisk
      git
      "/run/current-system/sw/bin"
    ];
    serviceConfig = {
      Type = "oneshot";
      # Also to the serial console, so the runner's log shows the hand-over.
      StandardOutput = "journal+console";
      StandardError = "journal+console";
      TimeoutStartSec = "45min";
    };
    script = ''
      udevadm settle
      disk=/dev/disk/by-id/virtio-think-rehearsal-disk
      fail() { # fail <reason>: record it and stop the VM
        echo FAIL > /rehearsal/result
        echo "REHEARSAL FAILED: $*"
        systemctl poweroff
        exit 1
      }
      if [ ! -e "$disk" ]; then
        fail "fake disk not found at $disk"
      fi

      # Bluefin-shaped contents, the staged store cache in home included.
      "${bash}" "${
        ./fake-laptop.sh
      }" "$disk" "${rehearsal.identity}" /rehearsal \
        "${../install.sh}" "$(cat ${rehearsal.passwordHashFile})" \
        || fail "could not build the fake disk"

      # A first run that does not finish: what a power cut during the
      # switch leaves behind. It has to stop; the installer then recovers
      # from it. The same settings the installer uses.
      if DISK="$disk" THINK_SYSTEM=none \
        THINK_SUBSTITUTER=file:///mnt/home/crussell/.cache/think-switch/cache \
        THINK_ABORT_AFTER=subvolumes "${bash}" "${
          ../install.sh
        }" > /rehearsal/interrupted.log 2>&1; then
        fail "the deliberately interrupted install did not stop"
      fi
      grep -q THINK_ABORT_AFTER /rehearsal/interrupted.log \
        || fail "the interrupted install stopped for another reason"
      m=$(mktemp -d)
      mount -o subvol=home "''${disk}-part3" "$m"
      cp /rehearsal/interrupted.log "$m/crussell/.cache/think-switch/interrupted.log"
      umount "$m"

      # The hand-over, exactly as on the laptop.
      echo "REHEARSAL: kexec into the switch installer"
      /rehearsal/bundle/kexec-boot || fail "kexec-boot failed"
      # kexec-boot either hands over or ends the VM. Still here after ten
      # minutes means it did not.
      sleep 600
      fail "kexec did not happen"
    '';
  };
}
