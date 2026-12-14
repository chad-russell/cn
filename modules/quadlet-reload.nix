# ── System Podman Quadlet Reload on NixOS Switch ────────────────────
#
# Why this module exists:
#   System Podman quadlets installed under `/etc/containers/systemd/` are
#   converted into systemd units at `/run/systemd/generator/` by
#   `podman-system-generator` during `systemctl daemon-reload`.
#   NixOS's `switch-to-configuration-ng` intentionally skips every unit whose
#   `FragmentPath` is not under `/etc/systemd/system` — which skips ALL
#   generator-created quadlet units, even when a drop-in (`overrideStrategy =
#   "asDropin"`) carries `restartTriggers` / `X-Restart-Triggers`.
#   Consequently, editing a `.container`/`.network`/`.volume` file or a
#   bind-mounted config file (like `/etc/zot/config.json`) silently did
#   nothing on `nixos-rebuild switch` until a manual restart or reboot.
#   (And declaring a bare `systemd.services.<name>` without `asDropin`
#   writes an ExecStart-less stub in `/etc/systemd/system/` that SHADOWS the
#   generator output and breaks the service completely.)
#
# How it works:
#   - Auto-discovers every enabled NixOS-declared system quadlet in
#     `environment.etc."containers/systemd/*.{container,network,volume}"`,
#     excluding any unit listed in `exclude` (e.g. `caddy`, which owns its
#     own image-build-before-restart activation script in hosts/bees/caddy.nix).
#   - Computes a content hash per unit covering the quadlet file plus any
#     `extraWatchFiles.<unit>` (bind-mounted configs like `/etc/zot/config.json`
#     or agenix env files) and stores it under
#     `/var/lib/quadlet-reload/<unit>.hash`.
#   - On first run on an existing host (state directory not yet seeded) or
#     during boot/offline activation (no `/run/systemd/private` socket),
#     writes all hash markers without invoking `systemctl` — avoiding a
#     surprise mass-restart on initial rollout and keeping markers in sync
#     across `nixos-rebuild boot` + reboot.
#   - On subsequent live switches, if any tracked unit's hash changed (or a
#     brand-new unit was added), runs `systemctl daemon-reload` once so
#     `podman-system-generator` regenerates `/run/systemd/generator/*.service`,
#     then reconciles only the changed units (networks/volumes first, then
#     containers: `try-restart` for already-tracked units so intentionally
#     stopped containers stay stopped; `start` for newly added containers
#     that carry an `[Install]` section).
#   - Leaves non-NixOS quadlets (e.g. `linkding.container` managed by
#     `bubblebox --system`) untouched.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.homelab-quadlet-reload;

  quadletEntries = lib.filterAttrs (
    name: val:
    val.enable
    && lib.hasPrefix "containers/systemd/" name
    && (
      lib.hasSuffix ".container" name || lib.hasSuffix ".network" name || lib.hasSuffix ".volume" name
    )
  ) config.environment.etc;

  entryToUnit =
    name:
    let
      file = lib.removePrefix "containers/systemd/" name;
    in
    if lib.hasSuffix ".container" file then
      {
        unit = "${lib.removeSuffix ".container" file}.service";
        stem = lib.removeSuffix ".container" file;
        kind = "container";
        path = "/etc/${name}";
      }
    else if lib.hasSuffix ".network" file then
      {
        unit = "${lib.removeSuffix ".network" file}-network.service";
        stem = "${lib.removeSuffix ".network" file}-network";
        kind = "network";
        path = "/etc/${name}";
      }
    else
      {
        unit = "${lib.removeSuffix ".volume" file}-volume.service";
        stem = "${lib.removeSuffix ".volume" file}-volume";
        kind = "volume";
        path = "/etc/${name}";
      };

  isExcluded = q: builtins.elem q.stem cfg.exclude || builtins.elem q.unit cfg.exclude;

  rawUnits = lib.filter (q: !isExcluded q) (map entryToUnit (lib.attrNames quadletEntries));

  # Order networks and volumes before containers so a changed network or
  # volume unit is reconciled before any container unit that depends on it.
  kindRank = kind: if kind == "container" then 1 else 0;
  managedUnits = lib.sort (
    a: b:
    if kindRank a.kind != kindRank b.kind then kindRank a.kind < kindRank b.kind else a.unit < b.unit
  ) rawUnits;

  extraPathsFor = q: (cfg.extraWatchFiles.${q.stem} or [ ]) ++ (cfg.extraWatchFiles.${q.unit} or [ ]);

  manifestJson = pkgs.writeText "quadlet-reload-manifest.json" (
    builtins.toJSON (
      map (q: {
        inherit (q) unit kind path;
        extraPaths = extraPathsFor q;
      }) managedUnits
    )
  );

  reconcileScript = pkgs.writeShellScript "homelab-quadlet-reload" ''
    set -euo pipefail
    export PATH="${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.jq
        pkgs.systemd
      ]
    }"

    STATE_DIR="/var/lib/quadlet-reload"
    SEED_FILE="$STATE_DIR/.initialized"
    MANIFEST="${manifestJson}"

    hash_path() {
      local p="$1"
      if [ -d "$p" ]; then
        printf 'dir:%s\n' "$(readlink -f "$p")"
      elif [ -f "$p" ]; then
        printf 'file:%s\n' "$(sha256sum "$p" | cut -d' ' -f1)"
      else
        printf 'missing:%s\n' "$p"
      fi
    }

    compute_hash() {
      local main_path="$1"
      shift
      {
        printf 'main=%s ' "$main_path"
        hash_path "$main_path"
        for ep in "$@"; do
          printf 'extra=%s ' "$ep"
          hash_path "$ep"
        done
      } | sha256sum | cut -d' ' -f1
    }

    live_systemd=false
    if [ -S /run/systemd/private ]; then
      live_systemd=true
    fi

    seed_only=false
    if [ "$live_systemd" != true ] || [ ! -f "$SEED_FILE" ]; then
      seed_only=true
    fi
    mkdir -p "$STATE_DIR"

    changed_units=()
    new_units=()
    declare -A pending_hashes=()
    declare -A current_units=()

    while IFS= read -r entry; do
      unit="$(jq -r '.unit' <<<"$entry")"
      kind="$(jq -r '.kind' <<<"$entry")"
      main_path="$(jq -r '.path' <<<"$entry")"
      mapfile -t extra_paths < <(jq -r '.extraPaths[]' <<<"$entry")

      current_units["$unit"]=1
      marker="$STATE_DIR/$unit.hash"
      new_hash="$(compute_hash "$main_path" ''${extra_paths[@]+"''${extra_paths[@]}"})"

      if [ "$seed_only" = true ]; then
        printf '%s' "$new_hash" > "$marker"
        continue
      fi

      if [ ! -f "$marker" ]; then
        # Brand-new quadlet added in this switch.
        pending_hashes["$unit"]="$new_hash"
        new_units+=("$unit:$kind:$main_path")
      else
        old_hash="$(cat "$marker" 2>/dev/null || true)"
        if [ "$new_hash" != "$old_hash" ]; then
          pending_hashes["$unit"]="$new_hash"
          changed_units+=("$unit")
        fi
      fi
    done < <(jq -c '.[]' "$MANIFEST")

    # Prune markers for quadlets that were removed from NixOS config.
    shopt -s nullglob
    for marker in "$STATE_DIR"/*.hash; do
      u="$(basename "$marker" .hash)"
      if [ -z "''${current_units[$u]+x}" ]; then
        rm -f "$marker"
      fi
    done

    if [ "$seed_only" = true ]; then
      touch "$SEED_FILE"
      if [ "$live_systemd" = true ]; then
        echo "quadlet-reload: seeded initial hashes for ''${#current_units[@]} system quadlet(s) without restarting"
      fi
      exit 0
    fi

    if [ "''${#changed_units[@]}" -eq 0 ] && [ "''${#new_units[@]}" -eq 0 ]; then
      exit 0
    fi

    # Regenerate /run/systemd/generator/*.service from the updated /etc/containers/systemd/*.
    systemctl daemon-reload || true

    for unit in "''${changed_units[@]}"; do
      echo "quadlet-reload: reconciling changed unit $unit"
      if systemctl try-restart "$unit"; then
        printf '%s' "''${pending_hashes[$unit]}" > "$STATE_DIR/$unit.hash"
      else
        echo "quadlet-reload: WARNING: try-restart failed for $unit (marker left stale for retry)" >&2
      fi
    done

    for spec in "''${new_units[@]}"; do
      IFS=':' read -r unit kind main_path <<<"$spec"
      if [ "$kind" = "container" ] && grep -q '^\[Install\]' "$main_path" 2>/dev/null; then
        echo "quadlet-reload: starting newly declared unit $unit"
        if systemctl start "$unit"; then
          printf '%s' "''${pending_hashes[$unit]}" > "$STATE_DIR/$unit.hash"
        else
          echo "quadlet-reload: WARNING: start failed for $unit (marker left stale for retry)" >&2
        fi
      else
        printf '%s' "''${pending_hashes[$unit]}" > "$STATE_DIR/$unit.hash"
      fi
    done
  '';
in
{
  options.services.homelab-quadlet-reload = {
    enable = lib.mkEnableOption "automatic daemon-reload and try-restart of NixOS-declared system Podman quadlets on switch";

    exclude = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "caddy" ];
      description = ''
        Quadlet unit names (either bare stem like `"caddy"` or full systemd unit
        name like `"caddy.service"`) to skip because another activation path
        manages their reload lifecycle.
      '';
    };

    extraWatchFiles = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      example = {
        zot = [ "/etc/zot/config.json" ];
      };
      description = ''
        Additional host file or directory paths whose content changes should
        trigger a `try-restart` of the keyed quadlet (keyed by bare stem or
        full `.service` unit name), e.g. bind-mounted config files.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    system.activationScripts.homelab-quadlet-reload =
      lib.stringAfter ([ "etc" ] ++ lib.optional (config ? age && config.age.secrets != { }) "agenix")
        ''
          ${reconcileScript}
        '';
  };
}
