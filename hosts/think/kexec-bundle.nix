# The no-USB switch as one directory, to put on the laptop before the
# day (`nix run .#think-stage`, ./stage.nix):
#
#   kexec-boot     root runs this on Bluefin: reboot into the switch installer
#   vmlinuz,
#   initrd.gz      … which is that installer: system and all, RAM-only
#   kexec          a static one: Bluefin has none
#   cmdline-base   the installer's kernel command line. It names the
#                  system to install, so that path is not inside the
#                  installer's own closure: the installer stays small
#                  and the system arrives as a cache (stage.nix).
#   cmdline-extra  appended to it; empty, for whoever drives the bundle
#
# Everything here runs on any Linux: no store path is needed at run
# time, so Bluefin needs no Nix.
{ lib, pkgs, nixpkgs }:
{ thinkSystem, verifyTarget ? null }:

let
  inherit (pkgs.stdenv.hostPlatform) system;
  installer = nixpkgs.lib.nixosSystem {
    inherit system;
    specialArgs = { inherit verifyTarget; };
    modules = [
      # A system that runs from memory alone, and nixos-install.
      "${nixpkgs}/nixos/modules/installer/netboot/netboot.nix"
      "${nixpkgs}/nixos/modules/installer/tools/tools.nix"
      ./kexec.nix
    ];
  };
  cfg = installer.config;

  # The RAM disk, by hand: stage 1 as NixOS builds it, unpacked, and
  # then the whole store as a squashfs, in one more cpio archive — at the
  # path stage 1 mounts (the netboot module's file systems). The kernel
  # reads plain archives one after the other. The module's own
  # `netbootRamdisk` cannot be used: it comes out without the store, since
  # the initrd builder is made for store trees rather than one image file.
  # And the store must not simply be appended to the compressed stage 1:
  # the kernel reads a plain archive only when it starts 4-byte aligned.
  initrd = pkgs.runCommand "think-switch-initrd" {
    nativeBuildInputs = [ pkgs.cpio pkgs.zstd pkgs.gzip ];
    stage1 = "${cfg.system.build.initialRamdisk}/initrd";
    compressor = cfg.boot.initrd.compressor;
  } ''
    unpack() {
      case "$compressor" in
        zstd*) zstd -dc "$stage1" ;;
        gzip*) gzip -dc "$stage1" ;;
        *)
          echo "think-switch: stage 1 is compressed with '$compressor', which is not handled here" >&2
          return 1
          ;;
      esac
    }
    unpack > stage1.cpio
    mkdir root
    # Reflink where the filesystem can: the image is not copied a second time.
    cp --reflink=auto ${cfg.system.build.squashfsStore} root/nix-store.squashfs
    (cd root && find . -print0 | sort -z | cpio --quiet -o -H newc --null) > store.cpio
    cat stage1.cpio store.cpio > $out
  '';

  bootScript = pkgs.writeText "kexec-boot" ''
    #!/bin/sh
    # Reboot this machine into the think switch installer: a RAM-only NixOS
    # that installs NixOS beside Bluefin and reboots into it. Loading the
    # kernel writes nothing to the disk.
    set -eu
    DIR=$(cd "$(dirname "$0")" && pwd)
    if [ "$(id -u)" != 0 ]; then
      echo "run as root: sudo $DIR/kexec-boot" >&2
      exit 1
    fi
    if [ "$(cat /sys/kernel/kexec_loaded 2>/dev/null)" = 1 ]; then
      echo "a kernel is already loaded for kexec; reboot first" >&2
      exit 1
    fi
    CMDLINE=$(cat "$DIR/cmdline-base")
    if [ -s "$DIR/cmdline-extra" ]; then
      CMDLINE="$CMDLINE $(cat "$DIR/cmdline-extra")"
    fi
    "$DIR/kexec" --load "$DIR/vmlinuz" --initrd="$DIR/initrd.gz" \
      --command-line "$CMDLINE"
    sync
    echo "Switch installer loaded. Rebooting into it now."
    echo "It installs NixOS beside Bluefin and reboots when done (a few"
    echo "minutes). The screen may stay dark the whole time."
    echo "Bluefin stays bootable: hold the power button to get back to it."
    sleep 3
    # A clean shutdown, then the jump: systemd does that when a kernel is
    # pre-loaded. Only if it refuses does the jump happen right here.
    if ! systemctl kexec; then
      echo "systemctl kexec failed; switching directly" >&2
      "$DIR/kexec" --exec
    fi
  '';
in pkgs.runCommand "think-switch-kexec" { } ''
  mkdir -p $out
  cp ${cfg.system.build.kernel}/${cfg.system.boot.loader.kernelFile} $out/vmlinuz
  cp ${initrd} $out/initrd.gz
  cp ${pkgs.pkgsStatic.kexec-tools}/bin/kexec $out/kexec
  install -m 0755 ${bootScript} $out/kexec-boot
  echo "init=${cfg.system.build.toplevel}/init ${
    toString cfg.boot.kernelParams
  } think-switch.system=${thinkSystem}" > $out/cmdline-base
  : > $out/cmdline-extra
''
