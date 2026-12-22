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

      # Bash case bodies, generated from hostMeta so the deploy/install
      # scripts never drift from lib/host-meta.nix.
      deployCase = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (n: h: "          ${n}) TARGET=\"${h.deployUser}@${h.nebula}\" ;;") deployable
      );
      installIpCase = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (n: h: "          ${n}) IP=\"\${IP:-${h.lan}}\" ;;") deployable
      );
      installUserCase = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (n: h: "          ${n}) SSH_USER=\"${h.installUser}\" ;;") deployable
      );
      availableHosts = lib.concatStringsSep " " (lib.attrNames deployable);

      # ── Deploy app EXIT trap ─────────────────────────────────────
      # Shared by the deploy app below and checks.<system>.deploy-exit-trap,
      # so the check exercises the exact snippet that ships. A trap must
      # return 0 in every state: under `set -e` the trap's last status
      # becomes the script's exit status. The first version ended in
      # `[ -n "$OUT_LINK" ] && rm -f …`, which returns 1 when there is
      # nothing to clean — so every deploy that switched a remote host
      # printed "All hosts deployed." and then exited 1. deploy.yml took
      # that as a failure: it skipped its bees and verify steps and pinged
      # a false "cn deploy FAILED" (runs 1163, 1178, 1181, 2026-12-17..21).
      deployCleanup = ''
        cleanup() {
            [ -z "$LOG_DIR" ] || rm -rf "$LOG_DIR"
            [ -z "$OUT_LINK" ] || rm -f "$OUT_LINK"
        }
      '';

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
      # ── Eval gate (nix flake check) ──────────────────────────────
      # Eval the full system toplevel for each NixOS host. Catches syntax
      # errors, option typos, and type mismatches without deploying.
      # Run with: nix flake check (or nix build .#checks.x86_64-linux.<host>)
      checks.x86_64-linux =
        (builtins.listToAttrs (
          builtins.map (host: {
            name = host;
            value = self.nixosConfigurations.${host}.config.system.build.toplevel;
          }) (builtins.attrNames self.nixosConfigurations)
        ))
        # The deploy app's EXIT trap in all four states (nothing to clean,
        # log dir only, out-link only, both): it must exit 0 and remove
        # exactly what the run created. See deployCleanup.
        // {
          deploy-exit-trap = pkgs.runCommand "deploy-exit-trap" { } ''
            scratch="$(mktemp -d)"
            for state in nothing log out both; do
              LOG_DIR=""; OUT_LINK=""
              case "$state" in
                log | both) LOG_DIR="$scratch/log"; mkdir -p "$LOG_DIR" ;;
                out | both) OUT_LINK="$scratch/out"; : >"$OUT_LINK" ;;
              esac
              LOG_DIR="$LOG_DIR" OUT_LINK="$OUT_LINK" ${pkgs.bash}/bin/bash -c '
                set -euo pipefail
                ${deployCleanup}
                trap cleanup EXIT
                echo deployed
              ' || {
                echo "deploy EXIT trap exited non-zero in state: $state" >&2
                exit 1
              }
              if [ -e "$scratch/log" ] || [ -e "$scratch/out" ]; then
                echo "deploy EXIT trap left files behind in state: $state" >&2
                exit 1
              fi
            done
            rmdir "$scratch"
            touch "$out"
          '';

          # Regression test for modules/freshness-checks.nix command mode:
          # a stale inline checkCommand must make the generated script exit
          # 1 and report STALE; a fresh one exits 0. A trailing `2>&1` on its
          # own line used to swallow the status, so every inline check said OK.
          freshness-command-mode-status =
            let
              testSystem = lib.nixosSystem {
                system = "x86_64-linux";
                modules = [
                  agenix.nixosModules.default
                  ./modules/freshness-checks.nix
                  {
                    # Inline bodies ending in a newline, like real checks.
                    homelab.freshnessChecks.t-stale = {
                      description = "regression: always stale";
                      checkCommand = ''
                        echo "stale on purpose"
                        false
                      '';
                    };
                    homelab.freshnessChecks.t-fresh = {
                      description = "regression: always fresh";
                      checkCommand = ''
                        echo "fresh on purpose"
                        true
                      '';
                    };
                  }
                ];
              };
              checkScript =
                name:
                let
                  e = testSystem.config.systemd.services."freshness-${name}".serviceConfig.ExecStart;
                in
                if builtins.isList e then lib.head e else e;
            in
            pkgs.runCommand "freshness-command-mode-status" { } ''
              rc=0
              msg="$(${checkScript "t-stale"} 2>&1)" || rc=$?
              echo "stale -> rc=$rc: $msg"
              [ "$rc" -eq 1 ] || { echo "FAIL: stale check exited $rc, expected 1" >&2; exit 1; }
              case "$msg" in
                *STALE*) ;;
                *) echo "FAIL: stale check did not report STALE" >&2; exit 1 ;;
              esac
              rc=0
              msg="$(${checkScript "t-fresh"} 2>&1)" || rc=$?
              echo "fresh -> rc=$rc: $msg"
              [ "$rc" -eq 0 ] || { echo "FAIL: fresh check exited $rc, expected 0" >&2; exit 1; }
              case "$msg" in
                *": OK — "*) ;;
                *) echo "FAIL: fresh check did not report OK" >&2; exit 1 ;;
              esac
              touch "$out"
            '';

          # Regression test for hosts/bee/hermes-prune-models.py: the
          # activation step that keeps providers.<name>.models in Hermes'
          # config.yaml equal to the Nix declaration. The upstream module's
          # config merge only ever adds keys, so without it retired models
          # pile up (the live file held 46 entries for a 24-model list on
          # 2026-12-22). Over a fixture with a stale model, a provider Nix
          # declares nothing for, and unrelated settings: a dry run changes
          # nothing, the real run removes exactly the stale key and keeps
          # content, order and file mode, a clean file is not rewritten, a
          # missing file is not created, and an empty declaration prunes
          # nothing.
          hermes-prune-models =
            let
              prunePython = pkgs.python3.withPackages (ps: [ ps.ruamel-yaml ]);
              prune = "${prunePython}/bin/python ${./hosts/bee/hermes-prune-models.py}";
            in
            pkgs.runCommand "hermes-prune-models" { } ''
              scratch="$(mktemp -d)"
              trap 'rm -rf "$scratch"' EXIT
              fail() { echo "FAIL: $*" >&2; exit 1; }

              cat >"$scratch/declared.json" <<'JSON'
              {"gloo": ["keep-c", "keep-a"], "absent": ["x"], "handmade": []}
              JSON
              cat >"$scratch/config.yaml" <<'YAML'
              model:
                provider: zai-coding
                default: glm-5.3
              auto_resume: yes
              verbose: off
              providers:
                zai:
                  enabled: false
                zai-coding:
                  api: https://api.z.ai/api/coding/paas/v4
                  models:
                    auto-1: {}
                    auto-2:
                      supports_vision: true
                gloo:
                  api: https://platform.ai.gloo.com/ai/v2
                  models:
                    keep-a:
                      supports_vision: true
                    stale-b: {}
                    keep-c: {}
                handmade:
                  api: https://handmade.invalid
                  models:
                    own-model: {}
              YAML
              cat >"$scratch/verify.py" <<'PY'
              import sys
              from ruamel.yaml import YAML
              yaml = YAML(typ="safe", pure=True)
              yaml.version = (1, 1)
              with open(sys.argv[1]) as f:
                  cfg = yaml.load(f)
              gloo = cfg["providers"]["gloo"]["models"]
              assert list(gloo) == ["keep-a", "keep-c"], gloo
              assert gloo["keep-a"] == {"supports_vision": True}, gloo
              assert list(cfg["providers"]["zai-coding"]["models"]) == ["auto-1", "auto-2"]
              assert cfg["providers"]["zai"] == {"enabled": False}
              assert list(cfg["providers"]["handmade"]["models"]) == ["own-model"]
              assert cfg["model"] == {"provider": "zai-coding", "default": "glm-5.3"}
              assert cfg["auto_resume"] is True and cfg["verbose"] is False
              PY

              cfg="$scratch/config.yaml"
              chmod 0640 "$cfg"
              cp "$cfg" "$scratch/pristine.yaml"

              msg="$(${prune} --dry-run "$scratch/declared.json" "$cfg")" || fail "dry run exited nonzero"
              case "$msg" in
                *"would remove 1 undeclared model(s): gloo/stale-b"*) ;;
                *) fail "dry run said: $msg" ;;
              esac
              cmp -s "$cfg" "$scratch/pristine.yaml" || fail "dry run changed the file"

              msg="$(${prune} "$scratch/declared.json" "$cfg")" || fail "prune exited nonzero"
              case "$msg" in
                *"removed 1 undeclared model(s): gloo/stale-b"*) ;;
                *) fail "prune said: $msg" ;;
              esac
              ${prunePython}/bin/python "$scratch/verify.py" "$cfg" || fail "content after prune"
              [ "$(stat -c %a "$cfg")" = 640 ] || fail "mode not preserved"
              [ -z "$(ls -A "$scratch" | grep '^\.config\.yaml\.')" ] || fail "temp file left behind"

              ino_after="$(stat -c %i "$cfg")"
              msg="$(${prune} "$scratch/declared.json" "$cfg")" || fail "second run exited nonzero"
              [ -z "$msg" ] || fail "clean file reported: $msg"
              [ "$(stat -c %i "$cfg")" = "$ino_after" ] || fail "clean file was rewritten"

              ${prune} "$scratch/declared.json" "$scratch/none.yaml" || fail "missing file exited nonzero"
              [ ! -e "$scratch/none.yaml" ] || fail "missing file was created"

              printf 'model:\n  default: x\n' >"$scratch/bare.yaml"
              msg="$(${prune} "$scratch/declared.json" "$scratch/bare.yaml")" || fail "no-providers file exited nonzero"
              [ -z "$msg" ] || fail "no-providers file reported: $msg"
              [ "$(cat "$scratch/bare.yaml")" = "$(printf 'model:\n  default: x')" ] || fail "no-providers file changed"

              rc=0
              ${prune} "$scratch/declared.json" >/dev/null 2>&1 || rc=$?
              [ "$rc" = 2 ] || fail "usage error exited $rc, expected 2"

              echo "PASS: hermes-prune-models"
              touch "$out"
            '';
        };

      # ── Deploy script (nix run .#deploy) ─────────────────────────
      apps.x86_64-linux.deploy = {
        type = "app";
        program = "${nixpkgs.legacyPackages.x86_64-linux.writeShellScriptBin "deploy" ''
          set -euo pipefail

          if [ $# -lt 1 ]; then
            echo "Usage: nix run .#deploy -- <host> [host...]"
            echo "  Example: nix run .#deploy -- bee bees"
            echo ""
            echo "Run from the deploy origin (bees). Builds happen on this"
            echo "machine; remote targets are switched in parallel over SSH,"
            echo "and a local self-switch runs last via detached systemd-run"
            echo "(registering the system profile generation before switching)."
            echo ""
            echo "Available hosts: ${availableHosts}"
            exit 1
          fi

          # /bin/hostname may be missing in minimal PATHs (Forgejo runner
          # jobs hit this 2026-09-16: deploy exit 127, whole job failed).
          # Prefer coreutils hostname via PATH, fall back to /proc.
          THIS_HOST="$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname)"

          # Prefer the setuid wrapper so bare `sudo` works in minimal/agent/runner PATHs.
          SUDO="sudo"
          if [ -x /run/wrappers/bin/sudo ]; then
            SUDO="/run/wrappers/bin/sudo"
          fi
          SYSTEMD_RUN="$(command -v systemd-run 2>/dev/null || echo /run/current-system/sw/bin/systemd-run)"

          declare -a REMOTE_HOSTS=()
          declare -A REMOTE_TARGETS=()
          LOCAL_HOST=""
          LOG_DIR=""
          OUT_LINK=""
          # Runs on every exit path (success, set -e abort, signal) and must
          # return 0 — see deployCleanup above.
          ${deployCleanup}
          trap cleanup EXIT

          for host in "$@"; do
            case "$host" in
          ${deployCase}
              *)
                echo "Unknown host: $host" >&2
                exit 1
                ;;
            esac

            if [ "$host" = "$THIS_HOST" ]; then
              LOCAL_HOST="$host"
            elif [ -z "''${REMOTE_TARGETS[$host]+x}" ]; then
              REMOTE_HOSTS+=("$host")
              REMOTE_TARGETS["$host"]="$TARGET"
            fi
          done

          if [ "''${#REMOTE_HOSTS[@]}" -eq 1 ]; then
            host="''${REMOTE_HOSTS[0]}"
            echo ">>> Deploying to $host (''${REMOTE_TARGETS[$host]})..."
            nixos-rebuild switch --flake ".#$host" --target-host "''${REMOTE_TARGETS[$host]}" --sudo
            echo ">>> $host done."
            echo ""
          elif [ "''${#REMOTE_HOSTS[@]}" -gt 1 ]; then
            LOG_DIR="$(mktemp -d "''${TMPDIR:-/tmp}/cn-deploy-parallel.XXXXXX")"
            echo ">>> Deploying ''${#REMOTE_HOSTS[@]} remote hosts in parallel: ''${REMOTE_HOSTS[*]}..."
            declare -A PIDS=()
            for host in "''${REMOTE_HOSTS[@]}"; do
              (
                nixos-rebuild switch --flake ".#$host" --target-host "''${REMOTE_TARGETS[$host]}" --sudo
              ) >"$LOG_DIR/$host.log" 2>&1 &
              PIDS["$host"]=$!
            done

            failed=0
            for host in "''${REMOTE_HOSTS[@]}"; do
              rc=0
              wait "''${PIDS[$host]}" || rc=$?
              echo ">>> $host (''${REMOTE_TARGETS[$host]}) [exit $rc]:"
              sed "s/^/  [$host] /" "$LOG_DIR/$host.log"
              echo ""
              if [ "$rc" -ne 0 ]; then
                failed=1
              fi
            done
            if [ "$failed" -ne 0 ]; then
              echo "One or more remote host deploys failed." >&2
              exit 1
            fi
          fi

          if [ -n "$LOCAL_HOST" ]; then
            echo ">>> Deploying to $LOCAL_HOST (local, detached systemd-run)..."
            OUT_LINK="$(mktemp -u "''${TMPDIR:-/tmp}/cn-deploy-local-''${LOCAL_HOST}.XXXXXX")"
            nix build ".#nixosConfigurations.''${LOCAL_HOST}.config.system.build.toplevel" --out-link "$OUT_LINK"
            TOPLEVEL="$(readlink -f "$OUT_LINK")"
            # Register the generation BEFORE switching so rollback, boot entries,
            # and GC roots stay in sync (see deploy.yml incident 2026-09-24).
            "$SUDO" "$SYSTEMD_RUN" --wait --collect --unit="cn-set-profile-''${LOCAL_HOST}" \
              /run/current-system/sw/bin/nix-env \
                -p /nix/var/nix/profiles/system --set "$TOPLEVEL"
            "$SUDO" "$SYSTEMD_RUN" --wait --collect --unit="cn-switch-''${LOCAL_HOST}" \
              "$TOPLEVEL/bin/switch-to-configuration" switch
            echo ">>> $LOCAL_HOST done."
            echo ""
          fi

          echo "All hosts deployed."
        ''}/bin/deploy";
      };

      # ── Install script (nix run .#install <host>) ────────────────
      # Destructive: runs nixos-anywhere to wipe and install NixOS.
      # Requires an explicit --i-understand-this-wipes-the-disk flag so
      # agents (and humans) can't confuse it with `deploy`.
      apps.x86_64-linux.install = {
        type = "app";
        program = "${nixpkgs.legacyPackages.x86_64-linux.writeShellScriptBin "install" ''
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
        ''}/bin/install";
      };
    };
}
