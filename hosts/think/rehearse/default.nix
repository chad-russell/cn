# Rehearsal for the think switch — `nix run .#think-rehearsal`.
#
# Mirrors the switch step for step. A stand-in for the running Bluefin
# (./bluefin-standin.nix) is given a disk image with the ThinkPad's
# partition layout and UUIDs, with the NixOS store staged on it as a
# cache. It runs the bundle's kexec-boot (../kexec-bundle.nix) and lands
# in the switch installer (../kexec.nix), which installs the think system
# from that cache through the same ../install.sh and verifies it. The
# runner (./runner.nix) then boots the result under OVMF and checks it.
#
# What it proves: the kexec hand-over, the install script, the disk
# layout, an offline install from the staged store, systemd-boot landing
# on an ESP that already holds Fedora's loader, carried-over state
# (crussell's password included), agenix at first boot, GDM coming up.
# What it cannot: anything about the real hardware (kernel, Wi-Fi
# firmware, GPU, audio) or the laptop's own firmware. That stays
# first-boot-on-the-laptop territory.
{ lib, pkgs, nixpkgs, self }:

let
  inherit (pkgs.stdenv.hostPlatform) system;

  # A throwaway age key pair and secrets encrypted to it. No real secret
  # exists anywhere in the rehearsal. `rehearsal.identity` is the private
  # key file; fake-laptop.sh plants it where the laptop keeps its real one.
  keyPair = pkgs.runCommand "think-rehearsal-age-identity" {
    nativeBuildInputs = [ pkgs.age ];
  } ''
    mkdir -p $out
    age-keygen -o $out/identity 2> $out/identity.pub
    sed -i 's/^Public key: //' $out/identity.pub
  '';
  identity = "${keyPair}/identity";
  secret = name:
    pkgs.runCommand "think-rehearsal-${name}" {
      nativeBuildInputs = [ pkgs.age ];
    } ''
      echo "rehearsal-${name}" > plain
      age -r "$(cat ${keyPair}/identity.pub)" -o $out plain
    '';

  # crussell's password on the stand-in Bluefin, as Bluefin keeps it: a
  # hash, in Fedora's scheme (yescrypt). The installer has to carry the
  # hash over untouched; the booted system is then asked if it still works.
  passwordHashFile = pkgs.runCommand "think-rehearsal-password-hash" {
    nativeBuildInputs = [ pkgs.mkpasswd ];
  } ''
    echo rehearsal | mkpasswd -m yescrypt -s > $out
  '';

  rehearsal = {
    inherit identity secret passwordHashFile;
    install = "${../install.sh}";
    verifyTarget = "${./verify-target.sh}";
  };

  # The system that gets installed: the real config plus ./system.nix.
  installed = (self.nixosConfigurations.think.extendModules {
    modules = [ ./system.nix ];
    specialArgs = { inherit rehearsal; };
  }).config.system.build.toplevel;

  # Build gate: a script that does not parse, or that shellcheck flags at
  # warning level, fails the rehearsal's flake check. (The first rehearsal
  # run died on a `done` where `esac` belonged.)
  lint = pkgs.runCommand "think-rehearsal-scripts-lint" {
    nativeBuildInputs = [ pkgs.shellcheck pkgs.bash ];
  } ''
    for script in ${../install.sh} ${./fake-laptop.sh} ${./verify-target.sh} ${
      ./check-booted.sh
    } ${./assert-booted.sh}; do
      bash -n "$script"
      shellcheck -S warning "$script"
    done
    touch $out
  '';

  # The stand-in for the running Bluefin.
  standin = nixpkgs.lib.nixosSystem {
    inherit system;
    specialArgs = { inherit rehearsal; };
    modules = [
      "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
      ./bluefin-standin.nix
    ];
  };
  vm = standin.config.system.build.vm;

  # The bundle the laptop gets, built for the rehearsal: it installs the
  # rehearsal's system, with the rehearsal's checks as its verification.
  kexecBundle = import ../kexec-bundle.nix { inherit lib pkgs nixpkgs; } {
    thinkSystem = installed;
    inherit (rehearsal) verifyTarget;
  };
in {
  inherit vm installed kexecBundle;

  # What `nix flake check` builds: the lint, and a forced evaluation of
  # the VM's and the bundle's derivations (so the rehearsal cannot rot
  # without CI noticing). Building the VM would realise the whole 11G
  # system closure on the runner, and running it needs KVM — neither
  # belongs in a check.
  evalCheck = pkgs.runCommand "think-rehearsal-eval" { inherit lint; } ''
    test -n "${vm.drvPath}"
    test -n "${kexecBundle.drvPath}"
    test -e "${lint}"
    touch $out
  '';

  runner = pkgs.writeShellScriptBin "think-rehearsal" (
    # The scripts above are linted at build time.
    ''
      # ${lint}
    '' + import ./runner.nix {
      inherit lib pkgs standin vm kexecBundle installed;
    });
}
