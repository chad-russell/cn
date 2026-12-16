# ── bubblebox Host Support ─────────────────────────────────────────
#
# Installs the Nix-packaged bubblebox engine (pkgs/bubblebox) and its
# rootless runtime dependencies (bubblewrap, fuse3, composefs, util-linux),
# enables the setuid fusermount3 wrapper (programs.fuse.enable, opt-in in
# NixOS 26.11+), adds ~/.local/bin to PATH so exported bubblebox wrappers
# resolve automatically in interactive and login shells, and automatically
# re-points stale ~/.local/bin wrappers whenever pkgs/bubblebox upgrades to
# a new /nix/store path.
#
# Optional `serverProfile` mode (default-enabled on bee and bees via
# modules/base-server.nix, disabled on think) bundles hosts/server-bubblebox/
# into the Nix store, pins ~/.config/bubblebox/profile.toml to the deployed
# generation, automatically applies the committed profile + lock on NixOS
# switch and boot (`server-bubblebox-apply.service`), and runs a daily
# drift + update check with Discord alerting (`server-bubblebox-check.timer`).
#
# Optional `systemProfile` mode (default-disabled; enabled on bee and bees) enables
# root/system-scope bubblebox (`bubblebox --system`) using kernel-native
# composefs mounts (`mount.composefs` at `/run/bubblebox/<pkg>`) and the 0 ms
# direct-exec fast path (`sandbox = "direct"` symlinks in `/usr/local/bin`).
# Bundles hosts/system-bubblebox/ (and optional per-host overlay `profileDir`)
# into the Nix store, links `/etc/bubblebox/profile.toml`, preloads `erofs` +
# `overlay`, appends `/usr/local/bin` to system PATH, and manages
# `bubblebox-mount.service`, `bubblebox-system-apply.service`, and
# `bubblebox-system-check.{service,timer}`.
#
# Imported by modules/base-server.nix (default-enabled on bee and bees)
# and hosts/think/configuration.nix (explicitly enabled).

{
  config,
  lib,
  pkgs,
  bubblebox,
  ...
}:

let
  cfg = config.services.homelab-bubblebox;
  hostname = config.networking.hostName;
  notifyBin = config.homelab.notifyBin or "/run/current-system/sw/bin/homelab-notify";

  # Wrapper around `bubblebox check --json` that handles fingerprint-deduplicated
  # Discord #infra alerting via `homelab-notify`.
  mkCheckScript =
    {
      name,
      system ? false,
      preSnippet ? "",
      profilePath,
      stateDirDefault,
      driftSource,
      driftFix,
      upgradeHint,
    }:
    pkgs.writeShellScript name ''
      set -euo pipefail

      ${preSnippet}

      if [ ! -r "${profilePath}" ]; then
        echo "==> ${profilePath} not linked — skipping"
        exit 0
      fi

      JQ="${pkgs.jq}/bin/jq"
      STATE_DIR="''${BUBBLEBOX_STATE_DIR:-${stateDirDefault}}"
      DRY_RUN=false
      JSON_MODE=false
      PASSTHROUGH=()

      while [ $# -gt 0 ]; do
        case "$1" in
          --dry-run)
            DRY_RUN=true
            PASSTHROUGH+=("$1")
            ;;
          --json)
            JSON_MODE=true
            ;;
          *)
            PASSTHROUGH+=("$1")
            ;;
        esac
        shift
      done

      json_out="$("${bubblebox}/bin/bubblebox" ${lib.optionalString system "--system "}check \
        --json \
        --host "${hostname}" \
        --state-dir "$STATE_DIR" \
        --drift-source "${driftSource}" \
        --drift-fix "${driftFix}" \
        --upgrade-hint "${upgradeHint}" \
        "''${PASSTHROUGH[@]}")"

      if [ "$JSON_MODE" = true ]; then
        printf '%s\n' "$json_out"
        exit 0
      fi

      skipped="$("$JQ" -r '.skipped_cache // false' <<<"$json_out")"
      if [ "$skipped" = "true" ]; then
        echo "==> bubblebox cache unreachable — skipping"
        exit 0
      fi

      notify_dedup() {
        local key="$1" fp="$2" severity="$3" title="$4" body="$5"
        local sf="$STATE_DIR/$key"
        if [ "$DRY_RUN" = true ]; then
          echo "==> DRY-RUN ALERT ($key): $title [severity=$severity fp=$fp]"
          printf '%s\n' "$body" | sed 's/^/    /'
          return 0
        fi
        mkdir -p "$STATE_DIR"
        if [ -r "$sf" ] && [ "$(cat "$sf")" = "$fp" ]; then
          echo "==> $key: alert already sent for fingerprint $fp"
          return 0
        fi
        if "${notifyBin}" --severity "$severity" "$title" "$body"; then
          printf '%s' "$fp" >"$sf"
        else
          echo "warn: failed to post Discord alert for $key" >&2
        fi
      }

      clear_state() {
        [ "$DRY_RUN" = true ] && return 0
        rm -f "$STATE_DIR/$1"
      }

      has_drift="$("$JQ" -r '.drift // false' <<<"$json_out")"
      if [ "$has_drift" = "true" ]; then
        drift_fp="$("$JQ" -r '(.alerts[] | select(.key == "drift") | .fingerprint) // .drift_fingerprint // "drift"' <<<"$json_out")"
        drift_title="$("$JQ" -r '(.alerts[] | select(.key == "drift") | .title) // "${hostname} bubblebox: drift detected"' <<<"$json_out")"
        echo "==> drift detected: $drift_title"
        notify_dedup drift "$drift_fp" warn "$drift_title" \
          "Source: ${driftSource}
      Fix: ${driftFix}"
      else
        echo "==> drift: clean"
        clear_state drift
      fi

      upd_count="$("$JQ" -r '.updates_available // 0' <<<"$json_out")"
      if [ "$upd_count" -gt 0 ]; then
        upd_fp="$("$JQ" -r '(.alerts[] | select(.key == "updates") | .fingerprint) // .updates_fingerprint // "updates"' <<<"$json_out")"
        upd_title="$("$JQ" -r '(.alerts[] | select(.key == "updates") | .title) // "${hostname} bubblebox: updates available"' <<<"$json_out")"
        upd_list="$("$JQ" -r '(.updates // []) | join(", ")' <<<"$json_out")"
        echo "==> updates ($upd_count): $upd_list"
        notify_dedup updates "$upd_fp" info "$upd_title" \
          "Packages: $upd_list
      Upgrade: ${upgradeHint}"
      else
        echo "==> updates: none"
        clear_state updates
      fi
    '';

  # Bundle hosts/server-bubblebox/ alongside its included hosts/bubblebox-shared/
  # base, optional per-host overlay (e.g. hosts/bee/bubblebox/), and any
  # declared extraFiles (e.g. encrypted .age secrets) into the Nix store
  # (excluding README.md so doc-only edits never drift host toplevels).
  # Preserving the repo-relative layout lets relative `include = [...]` and
  # `[[secrets]].src` resolve directly inside /nix/store, decoupling bee and
  # bees from whatever branch or state ~/Code/cn happens to be on locally.
  serverProfilesRoot = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions (
      [
        (lib.fileset.difference ../hosts/server-bubblebox ../hosts/server-bubblebox/README.md)
        ../hosts/bubblebox-shared
      ]
      ++ lib.optional (cfg.hostProfileDir != null) (../hosts + "/${cfg.hostProfileDir}")
      ++ cfg.extraFiles
    );
  };
  serverProfileRel = if cfg.hostProfileDir != null then cfg.hostProfileDir else "server-bubblebox";
  serverProfileDir = "${serverProfilesRoot}/hosts/${serverProfileRel}";

  # Bundle hosts/system-bubblebox/ alongside hosts/bubblebox-shared/, optional
  # per-host overlay (e.g. hosts/bees/system-bubblebox/), and any extraFiles
  # into the Nix store (excluding README.md so doc-only edits never drift host
  # toplevels). Preserving the repo-relative layout lets relative
  # `include = ["../../system-bubblebox/profile.toml"]` and `[[secrets]].src`
  # resolve directly inside /nix/store.
  systemProfileSrc = ../hosts + "/${cfg.systemProfile.profileDir}";
  systemProfileReadme = systemProfileSrc + "/README.md";
  systemProfilesRoot = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions (
      [
        (lib.fileset.difference ../hosts/system-bubblebox ../hosts/system-bubblebox/README.md)
        ../hosts/bubblebox-shared
      ]
      ++ lib.optional (cfg.systemProfile.profileDir != "system-bubblebox") (
        if builtins.pathExists systemProfileReadme then
          lib.fileset.difference systemProfileSrc systemProfileReadme
        else
          systemProfileSrc
      )
      ++ cfg.systemProfile.extraFiles
    );
  };
  systemProfileDir = "${systemProfilesRoot}/hosts/${cfg.systemProfile.profileDir}";

  # bubblebox >= 0.5.0 reads the committed profile.lock directly beside the
  # symlinked profile.toml, handles 0444 Nix-store source blobs atomically,
  # and exports missing wrappers convergently — no writable staging copy or
  # manual lock-copy cleanup script needed.
  linkServerProfileSnippet = ''
    cfg_dir="''${XDG_CONFIG_HOME:-$HOME/.config}/bubblebox"
    profile_dst="$cfg_dir/profile.toml"
    profile_src="${serverProfileDir}/profile.toml"
    mkdir -p "$cfg_dir"
    if [ "$(readlink "$profile_dst" 2>/dev/null || true)" != "$profile_src" ]; then
      ln -sfn "$profile_src" "$profile_dst"
      echo "bubblebox: linked $profile_dst -> $profile_src"
    fi
  '';

  repointScript = pkgs.writeShellScript "bubblebox-repoint-wrappers" ''
    set -euo pipefail
    export PATH="/run/wrappers/bin:${
      lib.makeBinPath [
        bubblebox
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.gnused
        pkgs.bubblewrap
        pkgs.fuse3
        pkgs.composefs
        pkgs.util-linux
      ]
    }:/run/current-system/sw/bin"

    ${lib.optionalString cfg.serverProfile linkServerProfileSnippet}

    engine="${bubblebox}/bin/bubblebox"
    engine_real="$(readlink -f "$engine")"
    bin_dir="$HOME/.local/bin"

    [ -d "$bin_dir" ] || exit 0

    shopt -s nullglob
    stale=()
    for w in "$bin_dir"/*; do
      # Only touch regular files generated by `bubblebox export` (skip symlinks
      # managed by [[files]] and skip binaries via grep -I).
      [ ! -L "$w" ] && [ -f "$w" ] || continue
      grep -Iq 'Auto-generated by `bubblebox export`' "$w" || continue
      baked="$(sed -n "s/^[[:space:]]*exec[[:space:]]\{1,\}\(['\"]\)\(.*\)\1[[:space:]]\{1,\}run[[:space:]].*/\2/p" "$w" | head -1)"
      if [ -n "$baked" ] && {
        [ "$baked" = "/run/current-system/sw/bin/bubblebox" ] \
        || [ "$(readlink -f "$baked" 2>/dev/null || true)" = "$engine_real" ];
      }; then
        continue
      fi
      stale+=("$(basename "$w")")
    done

    if [ "''${#stale[@]}" -gt 0 ]; then
      "$engine" -q export "''${stale[@]}" >/dev/null
      echo "bubblebox-repoint-wrappers: re-pointed ''${#stale[@]} wrapper(s) at $engine: ''${stale[*]}"
    fi
  '';

  serverApplyScript = pkgs.writeShellScript "server-bubblebox-apply" ''
    set -euo pipefail

    ${linkServerProfileSnippet}

    BB="${bubblebox}/bin/bubblebox"
    CACHE="https://bubblebox.internal.crussell.io"
    LOCK_SRC="${serverProfileDir}/profile.lock"
    LOCK_DST="$cfg_dir/profile.lock"

    read_lock_id() {
      [ -r "$1" ] || return 0
      python3 -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb")).get("id", ""))' "$1" 2>/dev/null || true
    }

    want_id="$(read_lock_id "$LOCK_SRC")"
    have_id="$(read_lock_id "$LOCK_DST")"

    if [ "$have_id" != "$want_id" ]; then
      # Wait briefly for the signed bees cache (e.g. if Caddy restarted during
      # the same NixOS switch).
      reachable=false
      for _ in 1 2 3 4 5; do
        if curl -fsS --max-time 10 -o /dev/null "''${CACHE}/index/rg"; then
          reachable=true
          break
        fi
        sleep 3
      done
      if [ "$reachable" != true ]; then
        echo "server-bubblebox-apply: cache ''${CACHE} unreachable; cannot realize generation ''${want_id:0:12}" >&2
        exit 1
      fi
    fi

    # Drop the legacy 0-byte ~/.zshrc placeholder left by the old
    # systemd-tmpfiles rule so bubblebox links ~/.zshrc cleanly without leaving
    # a 0-byte ~/.zshrc.bak.* clutter file (non-empty user files are preserved
    # and backed up by bubblebox apply as usual).
    if [ ! -L "$HOME/.zshrc" ] && [ -f "$HOME/.zshrc" ] && [ ! -s "$HOME/.zshrc" ]; then
      rm -f "$HOME/.zshrc"
    fi

    # Realize the committed profile + lock from the Nix store (bubblebox >= 0.5.0
    # reads the committed mirror lock directly, diffs removals against the local
    # lock, pulls missing digests from the signed bees cache, syncs [[files]]
    # and [[units]], and heals missing wrappers convergently).
    "$BB" apply

    # Also re-point any existing ~/.local/bin wrappers baked to an older
    # /nix/store/.../bubblebox engine path.
    "${repointScript}"
  '';

  serverCheckScript = mkCheckScript {
    name = "server-bubblebox-check";
    preSnippet = linkServerProfileSnippet;
    profilePath = "$profile_dst";
    stateDirDefault = "$HOME/.local/state/server-bubblebox-check";
    driftSource = "deployed hosts/server-bubblebox (profile.toml + lock)";
    driftFix = "systemctl --user start server-bubblebox-apply.service";
    upgradeHint = "bubblebox source update personal && bubblebox --profile ~/Code/cn/hosts/server-bubblebox/profile.toml apply --refresh, then commit hosts/server-bubblebox/profile.lock";
  };

  systemApplyScript = pkgs.writeShellScript "bubblebox-system-apply" ''
        set -euo pipefail

        BB="${bubblebox}/bin/bubblebox"
        CACHE="https://bubblebox.internal.crussell.io"
        LOCK_SRC="${systemProfileDir}/profile.lock"
        LOCK_DST="/etc/bubblebox/profile.lock"

        read_lock_id() {
          [ -r "$1" ] || return 0
          python3 -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb")).get("id", ""))' "$1" 2>/dev/null || true
        }

        want_id="$(read_lock_id "$LOCK_SRC")"
        have_id="$(read_lock_id "$LOCK_DST")"

        if [ "$have_id" != "$want_id" ]; then
          # Wait briefly for the signed bees cache (e.g. if Caddy restarted during
          # the same NixOS switch).
          reachable=false
          for _ in 1 2 3 4 5; do
            if curl -fsS --max-time 10 -o /dev/null "''${CACHE}/index/rg"; then
              reachable=true
              break
            fi
            sleep 3
          done
          if [ "$reachable" != true ]; then
            echo "bubblebox-system-apply: cache ''${CACHE} unreachable; cannot realize generation ''${want_id:0:12}" >&2
            exit 1
          fi
        fi

        # Realize the committed system profile + lock from the Nix store.
        "$BB" --system apply

        # Reconcile /usr/local/bin exports after [[files]] has linked
        # /etc/bubblebox/entrypoints/*.toml:
        #   1. On a fresh host, `bubblebox --system apply` runs `sync_exports`
        #      before `sync_files`, so newly linked `sandbox = "direct"` overrides
        #      aren't visible until after `apply` — re-export any direct-exec root
        #      that is still a regular wrapper file (or missing) into a direct
        #      symlink.
        #   2. Re-point any non-direct /usr/local/bin/* wrapper baked to an older
        #      /nix/store/.../bubblebox engine path.
        engine_real="$(readlink -f "$BB")"
        bin_dir="/usr/local/bin"
        ep_dir="/etc/bubblebox/entrypoints"
        reexport=()

        if [ -r "$LOCK_DST" ] && [ -d "$ep_dir" ]; then
          while IFS= read -r root_name; do
            [ -n "$root_name" ] || continue
            ep="$ep_dir/$root_name.toml"
            [ -r "$ep" ] || continue
            is_direct="$(python3 -c '
    import sys, tomllib
    d = tomllib.load(open(sys.argv[1], "rb"))
    sb = d.get("sandbox")
    mode = sb if isinstance(sb, str) else (sb.get("mode") if isinstance(sb, dict) else None)
    print("1" if mode in ("direct", "none") else "")
    ' "$ep" 2>/dev/null || true)"
            if [ -n "$is_direct" ] && [ ! -L "$bin_dir/$root_name" ]; then
              reexport+=("$root_name")
            fi
          done < <(python3 -c 'import sys, tomllib; print("\n".join(tomllib.load(open(sys.argv[1], "rb")).get("roots", [])))' "$LOCK_DST" 2>/dev/null || true)
        fi

        if [ -d "$bin_dir" ]; then
          shopt -s nullglob
          for w in "$bin_dir"/*; do
            [ ! -L "$w" ] && [ -f "$w" ] || continue
            grep -Iq 'Auto-generated by `bubblebox export`' "$w" || continue
            baked="$(sed -n "s/^[[:space:]]*exec[[:space:]]\{1,\}\(['\"]\)\(.*\)\1[[:space:]]\{1,\}--system[[:space:]]\{1,\}run[[:space:]].*/\2/p" "$w" | head -1)"
            if [ -n "$baked" ] && {
              [ "$baked" = "/run/current-system/sw/bin/bubblebox" ] \
              || [ "$(readlink -f "$baked" 2>/dev/null || true)" = "$engine_real" ];
            }; then
              continue
            fi
            name="$(basename "$w")"
            if [[ " ''${reexport[*]} " != *" $name "* ]]; then
              reexport+=("$name")
            fi
          done
        fi

        if [ "''${#reexport[@]}" -gt 0 ]; then
          "$BB" --system -q export "''${reexport[@]}" >/dev/null
          echo "bubblebox-system-apply: reconciled ''${#reexport[@]} export(s): ''${reexport[*]}"
        fi

        # Ensure every direct-exec package is mounted (and remounted after digest
        # upgrades) via kernel-native mount.composefs at /run/bubblebox/<pkg>.
        "$BB" --system mount --all
  '';

  systemCheckScript = mkCheckScript {
    name = "bubblebox-system-check";
    system = true;
    profilePath = "/etc/bubblebox/profile.toml";
    stateDirDefault = "/var/lib/bubblebox/check-state";
    driftSource = "deployed hosts/${cfg.systemProfile.profileDir} (profile.toml + lock)";
    driftFix = "sudo systemctl start bubblebox-system-apply.service";
    upgradeHint = "sudo bubblebox --system source update personal && sudo bubblebox --system --profile ~/Code/cn/hosts/${cfg.systemProfile.profileDir}/profile.toml apply --refresh, then commit hosts/${cfg.systemProfile.profileDir}/profile.lock";
  };
in
{
  options.services.homelab-bubblebox = {
    enable = lib.mkEnableOption "bubblebox engine, rootless FUSE/composefs runtime dependencies, and ~/.local/bin on PATH";

    serverProfile = lib.mkEnableOption "automatic server-bubblebox apply on switch/boot and daily drift/update checks";

    hostProfileDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "bee/bubblebox";
      description = "Optional per-host bubblebox profile directory relative to hosts/ (overrides server-bubblebox while inheriting it via include).";
    };

    extraFiles = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "Additional repo files (e.g. encrypted secrets/*.age referenced by [[secrets]]) bundled into the Nix store beside the server profile.";
    };

    systemProfile = {
      enable = lib.mkEnableOption "system-scope bubblebox (`bubblebox --system`) with kernel composefs mounts, direct-exec fast path, boot mount unit, apply service, and daily drift/update check";

      profileDir = lib.mkOption {
        type = lib.types.str;
        default = "system-bubblebox";
        example = "bees/system-bubblebox";
        description = "System-scope bubblebox profile directory relative to hosts/ (defaults to shared hosts/system-bubblebox/; per-host overlays inherit it via include). Bundled into the Nix store and linked at /etc/bubblebox/profile.toml.";
      };

      extraFiles = lib.mkOption {
        type = lib.types.listOf lib.types.path;
        default = [ ];
        description = "Additional repo files (e.g. encrypted secrets/*.age referenced by [[secrets]]) bundled into the Nix store beside the system profile.";
      };
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        # Setuid /run/wrappers/bin/fusermount3 for rootless bubblebox-fuse mounts
        # (default-on in 26.05, explicit opt-in from 26.11 onward).
        programs.fuse.enable = true;

        # Put ~/.local/bin on PATH so exported bubblebox wrappers work everywhere.
        environment.localBinInPath = true;

        environment.systemPackages = [
          bubblebox
          pkgs.bubblewrap
          pkgs.fuse3
          pkgs.composefs
          pkgs.util-linux
        ];

        # Re-point any ~/.local/bin/* wrapper generated by `bubblebox export`
        # whose baked engine path no longer resolves to the current NixOS
        # pkgs/bubblebox store path. Runs at user-manager start (boot/login)
        # AND immediately on `nixos-rebuild switch` via the activation script
        # below so engine upgrades never strand wrappers on an old store path.
        systemd.user.services.bubblebox-repoint-wrappers = {
          description = "Re-point stale bubblebox ~/.local/bin wrappers at the current NixOS engine";
          wantedBy = [ "default.target" ];
          unitConfig.ConditionUser = "crussell";
          restartTriggers = [ bubblebox ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${repointScript}";
          };
        };

        system.activationScripts.bubblebox-repoint-wrappers = lib.stringAfter [ "users" ] ''
          if id -u crussell >/dev/null 2>&1 && [ -d /home/crussell ]; then
            ${pkgs.util-linux}/bin/runuser -u crussell -- \
              env HOME=/home/crussell ${repointScript} || true
          fi
        '';
      }

      (lib.mkIf cfg.serverProfile {
        # Keep crussell's user manager alive so automatic apply and daily
        # drift/update timers run without an interactive SSH session.
        users.users.crussell.linger = true;

        # Realize the NixOS-bundled hosts/server-bubblebox/ profile + lock on
        # boot/login and immediately (non-blocking) after `nixos-rebuild switch`.
        # restartIfChanged = false prevents switch-to-configuration from
        # SIGTERMing the oneshot that the activation script just started (which
        # otherwise triggers a false-alarm alert-failure@ Discord ping before
        # the restarted run immediately succeeds).
        systemd.user.services.server-bubblebox-apply = {
          description = "Apply deployed hosts/server-bubblebox profile and lock";
          wantedBy = [ "default.target" ];
          after = [ "network-online.target" ];
          restartIfChanged = false;
          onFailure = [ "alert-failure@server-bubblebox-apply.service" ];
          unitConfig = {
            ConditionUser = "crussell";
            StartLimitBurst = 3;
            StartLimitIntervalSec = "5m";
          };
          environment.PATH = lib.mkForce "/run/wrappers/bin:${
            lib.makeBinPath [
              bubblebox
              pkgs.bash
              pkgs.coreutils
              pkgs.curl
              pkgs.git
              pkgs.gnugrep
              pkgs.gnused
              pkgs.jq
              pkgs.podman
              pkgs.python3
              pkgs.systemd
              pkgs.bubblewrap
              pkgs.fuse3
              pkgs.composefs
              pkgs.util-linux
            ]
          }:/run/current-system/sw/bin";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${serverApplyScript}";
            Restart = "on-failure";
            RestartSec = "30s";
          };
        };

        # Kick the user unit non-blockingly on every NixOS switch once /etc
        # (including /etc/systemd/user/server-bubblebox-apply.service) is live.
        # Non-blocking so switch-to-configuration never stalls if bees's Caddy
        # is restarting concurrently.
        system.activationScripts.server-bubblebox-apply = lib.stringAfter [ "users" "etc" ] ''
          if id -u crussell >/dev/null 2>&1; then
            uid="$(id -u crussell)"
            if [ -S "/run/user/$uid/bus" ]; then
              ${pkgs.util-linux}/bin/runuser -u crussell -- env \
                HOME=/home/crussell \
                XDG_RUNTIME_DIR="/run/user/$uid" \
                DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
                ${pkgs.systemd}/bin/systemctl --user daemon-reload || true
              ${pkgs.util-linux}/bin/runuser -u crussell -- env \
                HOME=/home/crussell \
                XDG_RUNTIME_DIR="/run/user/$uid" \
                DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
                ${pkgs.systemd}/bin/systemctl --user start --no-block server-bubblebox-apply.service || true
            fi
          fi
        '';

        systemd.user.services.server-bubblebox-check = {
          description = "server-bubblebox drift + update check (read-only plan) with Discord alert";
          after = [
            "network-online.target"
            "server-bubblebox-apply.service"
          ];
          # user-manager alert-failure@ template from modules/freshness-checks.nix
          onFailure = [ "alert-failure@server-bubblebox-check.service" ];
          unitConfig.ConditionUser = "crussell";
          environment.PATH = lib.mkForce "/run/wrappers/bin:${
            lib.makeBinPath [
              bubblebox
              pkgs.bash
              pkgs.coreutils
              pkgs.git
              pkgs.bubblewrap
              pkgs.fuse3
              pkgs.composefs
              pkgs.util-linux
            ]
          }:/run/current-system/sw/bin";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${serverCheckScript}";
          };
        };

        systemd.user.timers.server-bubblebox-check = {
          description = "Daily server-bubblebox drift + update check";
          wantedBy = [ "timers.target" ];
          unitConfig.ConditionUser = "crussell";
          timerConfig = {
            OnCalendar = "daily";
            Persistent = true;
            RandomizedDelaySec = "30m";
          };
        };
      })

      (lib.mkIf cfg.systemProfile.enable {
        # Ensure kernel composefs filesystem modules are loaded early at boot
        # before bubblebox-mount.service mounts /run/bubblebox/<pkg>.
        boot.kernelModules = [
          "erofs"
          "overlay"
        ];

        # Pin /etc/bubblebox/profile.toml to the deployed NixOS generation's
        # bundled system profile; /etc/bubblebox itself stays writable for
        # profile.lock and [[files]] entrypoints under /etc/bubblebox/entrypoints/.
        environment.etc."bubblebox/profile.toml".source = "${systemProfileDir}/profile.toml";

        # Expose system-scope direct-exec exports (/usr/local/bin) on PATH
        # after /run/wrappers/bin, ~/.local/bin, and /run/current-system/sw/bin
        # so setuid wrappers, user overrides, and NixOS packages keep precedence.
        environment.extraInit = ''
          case ":$PATH:" in
            *:/usr/local/bin:*) ;;
            *) export PATH="$PATH:/usr/local/bin" ;;
          esac
        '';

        # Offline boot mount unit: mounts every direct-exec (`sandbox = "direct"`)
        # package in /etc/bubblebox/profile.lock via kernel-native mount.composefs
        # before multi-user.target so /usr/local/bin/* symlinks are live at boot
        # with zero network access and 0 ms wrapper overhead.
        systemd.services.bubblebox-mount = {
          description = "Mount bubblebox system direct-exec composefs packages";
          documentation = [ "https://git.crussell.io/chad/bubblebox/wiki" ];
          wantedBy = [ "multi-user.target" ];
          after = [ "local-fs.target" ];
          before = [ "multi-user.target" ];
          unitConfig.DefaultDependencies = false;
          onFailure = lib.optionals (config.systemd.units ? "alert-failure@.service") [
            "alert-failure@bubblebox-mount.service"
          ];
          path = [
            bubblebox
            pkgs.composefs
            pkgs.util-linux
            pkgs.coreutils
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${bubblebox}/bin/bubblebox --system mount --all";
          };
        };

        # Realize the NixOS-bundled system profile + lock on boot and
        # non-blockingly on every NixOS switch via the activation script below.
        # restartIfChanged = false avoids switch-to-configuration SIGTERMing the
        # just-started activation run and firing a false OnFailure alert.
        systemd.services.bubblebox-system-apply = {
          description = "Apply deployed system-scope bubblebox profile and lock";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "bubblebox-mount.service"
          ];
          restartIfChanged = false;
          onFailure = lib.optionals (config.systemd.units ? "alert-failure@.service") [
            "alert-failure@bubblebox-system-apply.service"
          ];
          unitConfig = {
            StartLimitBurst = 3;
            StartLimitIntervalSec = "5m";
          };
          environment.PATH = lib.mkForce "/run/wrappers/bin:${
            lib.makeBinPath [
              bubblebox
              pkgs.bash
              pkgs.coreutils
              pkgs.curl
              pkgs.git
              pkgs.gnugrep
              pkgs.gnused
              pkgs.python3
              pkgs.systemd
              pkgs.bubblewrap
              pkgs.fuse3
              pkgs.composefs
              pkgs.util-linux
            ]
          }:/run/current-system/sw/bin";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${systemApplyScript}";
            Restart = "on-failure";
            RestartSec = "30s";
          };
        };

        # Kick bubblebox-system-apply.service non-blockingly on every NixOS
        # switch once /etc (including /etc/bubblebox/profile.toml and systemd
        # units) is live, so switch-to-configuration never stalls if bees's
        # Caddy is restarting concurrently.
        system.activationScripts.bubblebox-system-apply = lib.stringAfter [ "etc" ] ''
          if [ -S /run/systemd/private ]; then
            ${pkgs.systemd}/bin/systemctl daemon-reload || true
            ${pkgs.systemd}/bin/systemctl start --no-block bubblebox-system-apply.service || true
          fi
        '';

        systemd.services.bubblebox-system-check = {
          description = "System bubblebox drift + update check (read-only plan) with Discord alert";
          wants = [ "network-online.target" ];
          after = [
            "network-online.target"
            "bubblebox-system-apply.service"
          ];
          onFailure = lib.optionals (config.systemd.units ? "alert-failure@.service") [
            "alert-failure@bubblebox-system-check.service"
          ];
          environment.PATH = lib.mkForce "/run/wrappers/bin:${
            lib.makeBinPath [
              bubblebox
              pkgs.bash
              pkgs.coreutils
              pkgs.git
              pkgs.bubblewrap
              pkgs.fuse3
              pkgs.composefs
              pkgs.util-linux
            ]
          }:/run/current-system/sw/bin";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${systemCheckScript}";
          };
        };

        systemd.timers.bubblebox-system-check = {
          description = "Daily system bubblebox drift + update check";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "daily";
            Persistent = true;
            RandomizedDelaySec = "30m";
          };
        };
      })
    ]
  );
}
