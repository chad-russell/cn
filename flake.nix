{
  description = "Unified NixOS configurations for homelab infrastructure";

  inputs = {
    # ── Nixpkgs ────────────────────────────────────────────────────
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # ── Disk partitioning ──────────────────────────────────────────
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    # ── Secret management ──────────────────────────────────────────
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # ── Hermes Agent (gateway on bee, Desktop on think) ────────────
    # Does NOT follow our nixpkgs: the module builds its own package
    # internally with its pinned Python/Node toolchain. Pinned to v1.0.0
    # ("The Olympus Release"). One rev for the whole fleet: bee's gateway
    # and think's desktop package (hosts/think/hermes-desktop.nix) come
    # from this same input, so the client and the brain share a version.
    hermes-agent = {
      url = "github:NousResearch/hermes-agent/v1.0.0";
    };

    # Keep Numtide's nixpkgs pin so its harnesses can use upstream cache paths.
    llm-agents.url = "github:numtide/llm-agents.nix";

    # ── preview (isolated multi-container preview environments CLI) ─
    # Private Forgejo repo — fetched over SSH (bees runner + crussell
    # shells hold crussell's ed25519 key for git.crussell.io:2222).
    # Only forced by bee and bees (via extraSpecialArgs), so hosts that
    # don't import modules/preview.nix (nas, gateway, think) never drift.
    preview = {
      url = "git+ssh://git@git.crussell.io:2222/chad/preview.git?ref=main";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # ── Paseo (self-hosted coding-agent daemon & bundled web UI) ────
    # Does NOT follow our nixpkgs: upstream nix/package.nix pins npmDepsHash
    # against upstream's nixpkgs revision, and upstream CI keeps
    # nix/npm-deps.hash in sync. Only forced by hosts that import
    # modules/paseo.nix (via extraSpecialArgs), so other hosts never drift.
    paseo = {
      url = "github:getpaseo/paseo";
    };

  };

  outputs =
    {
      self,
      nixpkgs,
      disko,
      agenix,
      hermes-agent,
      llm-agents,
      preview,
      paseo,
      ...
    }:
    let
      lib = nixpkgs.lib;

      # ── Host metadata (single source of truth) ───────────────────
      hostMeta = import ./lib/host-meta.nix;
      deployable = lib.filterAttrs (_: h: h ? deployUser) hostMeta;

      # ── bubblebox ─────────────────────────────────────────────────
      # Prebuilt portable engine release (bubblebox + bubblebox-fuse +
      # shell helpers). Imported by modules/bubblebox-host.nix.
      bubbleboxPkg = pkgs.callPackage ./pkgs/bubblebox { };

      # System pkgs for callPackage above.
      pkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfree = true;
      };

      # The regression test runs the same cleanup function as the deploy app.
      deployCleanup = builtins.readFile ./apps/deploy-cleanup.sh;

      # ── Shared args passed to all NixOS hosts ────────────────────
      specialArgs = {
        bubblebox = bubbleboxPkg;
        inherit llm-agents;
      };

      # ── Helper to build a NixOS configuration ────────────────────
      mkHost =
        {
          hostname,
          system ? "x86_64-linux",
          extraModules ? [ ],
          extraSpecialArgs ? { },
        }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = specialArgs // extraSpecialArgs;
          modules = [
            ./hosts/${hostname}/configuration.nix
            disko.nixosModules.disko
            agenix.nixosModules.default
            { nixpkgs.config.allowUnfree = true; }
            {
              # experimental-features only. Don't add `nix.registry.<x>.flake
              # = self`: it writes the flake source's store path (keyed to the
              # exact commit) into /etc/nix/registry.json on every host, so
              # every merge to main, even a docs- or CI-only one, drifts every
              # toplevel and auto-deploys the whole fleet.
              nix.settings.experimental-features = [
                "nix-command"
                "flakes"
              ];
            }
          ]
          ++ extraModules;
        };
    in
    {
      # ── NixOS Configurations ─────────────────────────────────────
      nixosConfigurations.bee = mkHost {
        hostname = "bee";
        extraSpecialArgs = {
          inherit preview paseo;
        };
        extraModules = [ hermes-agent.nixosModules.default ];
      };
      nixosConfigurations.bees = mkHost {
        hostname = "bees";
        extraSpecialArgs = {
          inherit preview paseo;
        };
      };
      nixosConfigurations.nas = mkHost { hostname = "nas"; };
      nixosConfigurations.gateway = mkHost { hostname = "gateway"; };
      # The laptop. Not a deploy target: no `deployUser` in
      # lib/host-meta.nix, so the deploy/install apps refuse it and
      # deploy.yml never targets it. `nix flake check` builds it here;
      # it is applied on the laptop itself (hosts/think/README.md).
      nixosConfigurations.think = mkHost {
        hostname = "think";
        # Hermes Desktop (hosts/think/hermes-desktop.nix) and Paseo
        # (modules/paseo.nix + hosts/think/paseo-desktop.nix) pull their
        # packages from the same fleet-pinned flake inputs as bee/bees.
        extraSpecialArgs = {
          inherit hermes-agent paseo;
        };
      };

      # ── Deploy targets (JSON-evaluable; consumed by deploy.yml & deploy.sh) ──
      deployTargets = lib.mapAttrs (_: h: {
        inherit (h) nebula lan deployUser;
        target = "${h.deployUser}@${h.nebula}";
      }) deployable;

      # ── Deploy toplevel outPaths (single-eval JSON; consumed by deploy.yml) ──
      deployToplevels = lib.mapAttrs (
        name: _: self.nixosConfigurations.${name}.config.system.build.toplevel.outPath
      ) deployable;

      # ── Dev shell (nix develop) ──────────────────────────────────
      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = with pkgs; [
          treefmt
          nixfmt
          python3
          shellcheck
          age
          jq
          just
          nebula
          sqlite
        ];
      };

      # ── Packages ─────────────────────────────────────────────────
      packages.x86_64-linux.bubblebox = bubbleboxPkg;

      # CI builds every host, including think, plus the focused regression tests.
      checks.x86_64-linux =
        lib.mapAttrs (_: host: host.config.system.build.toplevel) self.nixosConfigurations
        // {
          deploy-exit-trap = import ./checks/deploy-exit-trap.nix { inherit pkgs deployCleanup; };
          freshness-command-mode-status = import ./checks/freshness-command-mode-status.nix {
            inherit pkgs lib agenix;
          };
          hermes-prune-models = import ./checks/hermes-prune-models.nix { inherit pkgs; };
        };

      apps.x86_64-linux = import ./apps {
        inherit lib deployable deployCleanup;
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
      };
    };
}
