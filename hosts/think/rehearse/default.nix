# Rehearsal for the think switch — `nix run .#think-rehearsal`.
#
# Installs the think system onto a disk image that mirrors the ThinkPad's
# partition layout and UUIDs, through the same ../install.sh the laptop
# gets, then boots the result under OVMF and checks it.
#
# What it proves: the install script, the disk layout, systemd-boot
# landing on an ESP that already holds Fedora's loader, carried-over
# state, agenix at first boot, GDM coming up.
# What it cannot: anything about the real hardware (kernel, Wi-Fi
# firmware, GPU, audio). That stays first-boot-on-the-laptop territory.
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

  rehearsal = { inherit identity secret; };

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

  installer = nixpkgs.lib.nixosSystem {
    inherit system;
    specialArgs = { inherit installed rehearsal lint; };
    modules = [
      "${nixpkgs}/nixos/modules/virtualisation/qemu-vm.nix"
      # nixos-install and friends
      "${nixpkgs}/nixos/modules/installer/tools/tools.nix"
      ./installer.nix
    ];
  };

  vm = installer.config.system.build.vm;
in {
  inherit vm installed;

  # What `nix flake check` builds: the lint, and a forced evaluation of the
  # VM's derivation (so the rehearsal cannot rot without CI noticing).
  # Building the VM itself would realise the whole 11G system closure on
  # the runner, and running it needs KVM — neither belongs in a check.
  evalCheck = pkgs.runCommand "think-rehearsal-eval" { inherit lint; } ''
    test -n "${vm.drvPath}"
    test -e "${lint}"
    touch $out
  '';

  # Phase 2 lives in a script so it can use the same firmware and EFI
  # variable store the installer VM wrote the boot entry into.
  runner = pkgs.writeShellScriptBin "think-rehearsal"
    # The scripts above are linted at build time.
    (''
      # ${lint}
    '' + import ./runner.nix { inherit lib pkgs installer vm; });
}
