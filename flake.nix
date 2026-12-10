{
  description = "Unified NixOS configurations for homelab infrastructure";

  inputs = {
    # ── Nixpkgs ────────────────────────────────────────────────────
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # ── Disk partitioning ──────────────────────────────────────────
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    # ── Secret management ──────────────────────────────────────────
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # ── Hermes Agent (gateway on bee) ─────────────────────────────
    # Does NOT follow our nixpkgs: the module builds its own package
    # internally with its pinned Python/Node toolchain. Pinned to v1.0.0
    # ("The Olympus Release").
    hermes-agent = { url = "github:NousResearch/hermes-agent/v1.0.0"; };

    # Keep Numtide's nixpkgs pin so its harnesses can use upstream cache paths.
    llm-agents.url = "github:numtide/llm-agents.nix";

    # ── preview + sagent (isolated OCI sandboxes & preview envs) ───
    # Private Forgejo repos — fetched over SSH (bees runner + crussell
    # shells hold crussell's ed25519 key for git.crussell.io:2222).
    # Only forced by bee and bees (via extraSpecialArgs), so hosts that
    # don't import modules/sagent.nix (nas, gateway, think) never drift.
    preview = {
      url = "git+ssh://git@git.crussell.io:2222/chad/preview.git?ref=main";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    sagent = {
      url = "git+ssh://git@git.crussell.io:2222/chad/sagent.git?ref=main";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
      inputs.llm-agents.follows = "llm-agents";
      inputs.preview.follows = "preview";
    };

    # ── forgery + quadview (PR/CI inbox & Quadlet/systemd dashboard) ─
    # Private Forgejo repos — fetched over SSH (same key setup as preview and
    # sagent). Only forced by bee and bees (via extraSpecialArgs), so hosts
    # that don't import modules/forgery.nix or modules/quadview.nix never drift.
    forgery = {
      url = "git+ssh://git@git.crussell.io:2222/chad/forgery.git?ref=main";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    quadview = {
      url = "git+ssh://git@git.crussell.io:2222/chad/quadview.git?ref=main";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # ── Forgejo pin (gateway) ─────────────────────────────────────
    # Like hermes-agent, deliberately does NOT follow our nixpkgs: the NixOS
    # forgejo module's default package is forgejo-lts (the 15.x line), so the
    # weekly lock bumps never move the forge forward — gateway wants the
    # latest stable feature release. nixos-26.05 branch HEAD at this rev
    # carries forgejo 17.0.1. Drop this pin once forgejo-lts reaches 17.x.
    nixpkgs-forgejo.url =
      "github:NixOS/nixpkgs/ac588ef1c914865dad517b337ea0eb9694a4021c";

    # ── Hermes WebUI (community web frontend for Hermes Agent) ────────
    # https://github.com/nesquena/hermes-webui — runs the agent in-process
    # against HERMES_HOME. Like hermes-agent, does NOT follow our nixpkgs;
    # the NixOS module derives the agent interpreter from
    # services.hermes-agent.package's passthru.hermesVenv.
    # hermes-webui = { url = "github:nesquena/hermes-webui"; };  # retired 2026-09-01

  };

  outputs = { self, nixpkgs, nixpkgs-unstable, disko, agenix, hermes-agent
    , llm-agents, nixpkgs-forgejo, preview, sagent, forgery, quadview, ... }:
    let
      lib = nixpkgs.lib;

      # ── Host metadata (single source of truth) ───────────────────
      hostMeta = import ./lib/host-meta.nix;
      deployable = lib.filterAttrs (_: h: h ? deployUser) hostMeta;

      # ── DeepSeek Harness (dsh) ────────────────────────────────────
      # Official npm dist, packaged via buildNpmPackage. Imported by
      # modules/dsh.nix (services.dsh on bee).
      dshPkg = pkgs.callPackage ./pkgs/dsh { };

      # ── bubblebox ─────────────────────────────────────────────────
      # Prebuilt portable engine release (bubblebox + bubblebox-fuse +
      # shell helpers). Imported by modules/bubblebox-host.nix.
      bubbleboxPkg = pkgs.callPackage ./pkgs/bubblebox { };

      # System pkgs for callPackage above.
      pkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfree = true;
      };

      # Pinned pkgs set that carries forgejo 17.0.1 (see the
      # nixpkgs-forgejo input comment above). Passed to gateway only.
      forgejo-pkgs = import nixpkgs-forgejo {
        system = "x86_64-linux";
        config.allowUnfree = true;
      };

      # Bash case bodies, generated from hostMeta so the deploy/install
      # scripts never drift from lib/host-meta.nix.
      deployCase = lib.concatStringsSep "\n" (lib.mapAttrsToList
        (n: h: "          ${n}) TARGET=\"${h.deployUser}@${h.nebula}\" ;;")
        deployable);
      installIpCase = lib.concatStringsSep "\n"
        (lib.mapAttrsToList (n: h: "          ${n}) IP=\"\${IP:-${h.lan}}\" ;;")
          deployable);
      installUserCase = lib.concatStringsSep "\n" (lib.mapAttrsToList
        (n: h: "          ${n}) SSH_USER=\"${h.installUser}\" ;;") deployable);
      availableHosts = lib.concatStringsSep " " (lib.attrNames deployable);

      # ── Shared args passed to all NixOS hosts ────────────────────
      specialArgs = {
        unstable = import nixpkgs-unstable {
          system = "x86_64-linux";
          config.allowUnfree = true;
        };
        dsh = dshPkg;
        bubblebox = bubbleboxPkg;
        inherit llm-agents;
      };

      # ── Helper to build a NixOS configuration ────────────────────
      mkHost = { hostname, system ? "x86_64-linux", extraModules ? [ ]
        , extraSpecialArgs ? { } }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = specialArgs // extraSpecialArgs;
          modules = [
            ./hosts/${hostname}/configuration.nix
            disko.nixosModules.disko
            agenix.nixosModules.default
            { nixpkgs.config.allowUnfree = true; }
            {
              # experimental-features only. The former `nix.registry.cn.flake
              # = self` (added 2026-05-02 as "self-referential for
              # deployments") embedded the flake source's store path — keyed
              # to the exact commit — into /etc/nix/registry.json on EVERY
              # host, so every merge to main (even docs/ci-only) drifted all
              # four toplevels and auto-deployed the whole fleet. Nothing in
              # the repo or docs uses `cn#` on a host (the documented
              # fallback is github:chad-russell/cn#<host>), so the entry was
              # vestigial; removed 2026-10-27. Deploy drift now reflects real
              # config changes per host, as deploy.yml's design describes.
              nix.settings.experimental-features = [ "nix-command" "flakes" ];
            }
          ] ++ extraModules;
        };
    in {
      # ── NixOS Configurations ─────────────────────────────────────
      nixosConfigurations.bee = mkHost {
        hostname = "bee";
        extraSpecialArgs = { inherit preview sagent forgery quadview; };
        extraModules = [
          hermes-agent.nixosModules.default
          # hermes-webui.nixosModules.default  # retired 2026-09-01
        ];
      };
      nixosConfigurations.bees = mkHost {
        hostname = "bees";
        extraSpecialArgs = { inherit preview sagent forgery quadview; };
      };
      nixosConfigurations.nas = mkHost { hostname = "nas"; };
      nixosConfigurations.gateway = mkHost {
        hostname = "gateway";
        # forgejo on gateway tracks the pinned nixpkgs-forgejo input (17.0.1),
        # not our nixpkgs' forgejo-lts default.
        extraSpecialArgs = { inherit forgejo-pkgs; };
      };
      # The laptop. Not a deploy target: no `deployUser` in
      # lib/host-meta.nix, so the deploy/install apps refuse it and
      # deploy.yml never targets it. `nix flake check` builds it here;
      # it is applied on the laptop itself (hosts/think/README.md).
      nixosConfigurations.think = mkHost { hostname = "think"; };

      # ── Deploy targets (JSON-evaluable; consumed by deploy.yml) ──
      deployTargets = lib.mapAttrs (_: h: {
        inherit (h) nebula lan deployUser;
        target = "${h.deployUser}@${h.nebula}";
      }) deployable;

      # ── Dev shell (nix develop) ──────────────────────────────────
      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = with pkgs; [
          treefmt
          nixfmt-classic
          shellcheck
          age
          jq
          just
          nebula
        ];
      };

      # ── Packages ─────────────────────────────────────────────────
      packages.x86_64-linux.dsh = dshPkg;
      packages.x86_64-linux.bubblebox = bubbleboxPkg;
      # ── Eval gate (nix flake check) ──────────────────────────────
      # Eval the full system toplevel for each NixOS host. Catches syntax
      # errors, option typos, and type mismatches without deploying.
      # Run with: nix flake check (or nix build .#checks.x86_64-linux.<host>)
      checks.x86_64-linux = (builtins.listToAttrs (builtins.map (host: {
        name = host;
        value = self.nixosConfigurations.${host}.config.system.build.toplevel;
      }) (builtins.attrNames self.nixosConfigurations)));

      # ── Deploy script (nix run .#deploy) ─────────────────────────
      apps.x86_64-linux.deploy = {
        type = "app";
        program = "${
            nixpkgs.legacyPackages.x86_64-linux.writeShellScriptBin "deploy" ''
              set -euo pipefail

              if [ $# -lt 1 ]; then
                echo "Usage: nix run .#deploy -- <host> [host...]"
                echo "  Example: nix run .#deploy -- bee bees"
                echo ""
                echo "Run from the deploy origin (bees). Builds happen on this"
                echo "machine; the target is switched over SSH (or locally if it"
                echo "is this host)."
                echo ""
                echo "Available hosts: ${availableHosts}"
                exit 1
              fi

              HOSTS="$@"
              # /bin/hostname may be missing in minimal PATHs (Forgejo runner
              # jobs hit this 2026-09-16: deploy exit 127, whole job failed).
              # Prefer coreutils hostname via PATH, fall back to /proc.
              THIS_HOST="$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname)"

              for host in $HOSTS; do
                case "$host" in
              ${deployCase}
                  *)
                    echo "Unknown host: $host" >&2
                    exit 1
                    ;;
                esac

                if [ "$host" = "$THIS_HOST" ]; then
                  echo ">>> Deploying to $host (local)..."
                  sudo nixos-rebuild switch --flake .#$host
                else
                  echo ">>> Deploying to $host ($TARGET)..."
                  nixos-rebuild switch --flake .#$host --target-host "$TARGET" --sudo
                fi

                echo ">>> $host done."
                echo ""
              done

              echo "All hosts deployed."
            ''
          }/bin/deploy";
      };

      # ── Install script (nix run .#install <host>) ────────────────
      # Destructive: runs nixos-anywhere to wipe and install NixOS.
      # Requires an explicit --i-understand-this-wipes-the-disk flag so
      # agents (and humans) can't confuse it with `deploy`.
      apps.x86_64-linux.install = {
        type = "app";
        program = "${
            nixpkgs.legacyPackages.x86_64-linux.writeShellScriptBin "install" ''
              set -euo pipefail

              CONFIRM_FLAG="--i-understand-this-wipes-the-disk"

              # Filter out the confirm flag from positional args
              ARGS=()
              CONFIRMED=false
              for arg in "$@"; do
                if [ "$arg" = "$CONFIRM_FLAG" ]; then
                  CONFIRMED=true
                else
                  ARGS+=("$arg")
                fi
              done
              set -- "''${ARGS[@]}"

              if [ $# -lt 1 ] || [ "$CONFIRMED" = false ]; then
                echo "Usage: nix run .#install -- <host> <ip> $CONFIRM_FLAG"
                echo "  Example: nix run .#install -- bees 192.168.20.41 $CONFIRM_FLAG"
                echo ""
                echo "Runs nixos-anywhere to WIPE the target disk and install NixOS."
                echo "The $CONFIRM_FLAG flag is MANDATORY."
                echo ""
                echo "Available hosts: ${availableHosts}"
                exit 1
              fi

              HOST="$1"
              IP="''${2:-}"

              case "$HOST" in
              ${installIpCase}
                *)
                  echo "Unknown host: $HOST" >&2
                  exit 1
                  ;;
              esac

              echo ">>> Installing NixOS on $HOST ($IP)..."
              echo ">>> WARNING: This will ERASE the disk on $IP"

              case "$HOST" in
              ${installUserCase}
              esac

              nix run github:nix-community/nixos-anywhere -- --flake .#$HOST $SSH_USER@$IP
            ''
          }/bin/install";
      };
    };
}
