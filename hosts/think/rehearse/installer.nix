# Installer VM for the think rehearsal: the "live USB" stand-in.
#
# Deliberately NOT built from the think config. This is a plain NixOS
# with the installer tools, the host's /nix/store over 9p (so the system
# closure that is already built is simply there — nothing is downloaded),
# EFI variables shared with the second boot, and the fake-laptop disk
# attached. One oneshot unit builds the fake disk, runs ../install.sh
# against it exactly as the laptop will, verifies the result and powers
# off.
#
# Driven by `nix run .#think-rehearsal` (./default.nix).
{ config, lib, pkgs, installed, rehearsal, lint, ... }:

let
  bash = "${pkgs.bash}/bin/bash";
  fakeLaptop = "${./fake-laptop.sh}";
  install = "${../install.sh}";
  verifyTarget = "${./verify-target.sh}";
in {
  networking.hostName = "rehearsal";
  system.stateVersion = lib.mkForce "26.05";
  # Building the VM also builds the lint of the scripts it runs.
  system.extraDependencies = [ lint ];

  environment.systemPackages = with pkgs; [
    btrfs-progs
    dosfstools
    e2fsprogs
    gptfdisk
  ];

  virtualisation = {
    memorySize = 6144;
    cores = 6;
    diskSize = 4096;
    graphics = false;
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
    # The closure of the system to install, registered in the guest's Nix
    # database so nixos-install can copy it into the target.
    additionalPaths = [ installed ];
    sharedDirectories.rehearsal = {
      source = ''"$REHEARSAL_DIR"'';
      target = "/rehearsal";
      securityModel = "none";
    };
  };

  systemd.services.rehearsal = {
    description = "think install rehearsal";
    wantedBy = [ "multi-user.target" ];
    after = [ "nix-daemon.service" "register-nix-paths.service" ];
    wants = [ "nix-daemon.service" ];
    # Everything the three rehearsal scripts call by name. On the live
    # ISO all of this is simply on root's PATH.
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
      # nixos-install shells out to nix-env & co.
      config.nix.package
      config.system.build.nixos-install
      "/run/current-system/sw/bin"
    ];
    serviceConfig = {
      Type = "oneshot";
      # Also to the serial console, so the runner's log shows the install.
      StandardOutput = "journal+console";
      StandardError = "journal+console";
      TimeoutStartSec = "45min";
    };
    script = ''
      udevadm settle
      disk=/dev/disk/by-id/virtio-think-rehearsal-disk
      # The same install.sh, run the way the laptop runs it — minus the
      # password prompts, and from a prebuilt closure instead of a flake.
      export DISK="$disk" THINK_NO_PASSWORD=1 THINK_SYSTEM=${installed}
      if [ ! -e "$disk" ]; then
        echo FAIL > /rehearsal/result
        echo "REHEARSAL FAILED: fake disk not found at $disk"
      elif ! "${bash}" "${fakeLaptop}" "$disk" "${rehearsal.identity}" /rehearsal; then
        echo FAIL > /rehearsal/result
        echo "REHEARSAL FAILED: could not build the fake disk"
      # First run, deliberately interrupted after it has done real work —
      # what a power cut or a refused precondition leaves behind. It must
      # stop …
      elif THINK_ABORT_AFTER=subvolumes "${bash}" "${install}" > /rehearsal/interrupted.log 2>&1; then
        echo FAIL > /rehearsal/result
        echo "REHEARSAL FAILED: the deliberately interrupted install did not stop"
      # … and running it again must recover without anyone cleaning up.
      elif "${bash}" "${install}" \
        && "${bash}" "${verifyTarget}" "$disk" /rehearsal > /rehearsal/verify.log 2>&1; then
        echo PASS > /rehearsal/result
      else
        echo FAIL > /rehearsal/result
      fi
      cat /rehearsal/verify.log 2> /dev/null || true
      systemctl poweroff
    '';
  };
}
