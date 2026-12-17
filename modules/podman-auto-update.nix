# ── Unified Nightly Podman Auto-Update + Weekly Dangling Prune ───────
#
# Opt-in per container via `AutoUpdate=registry` in the .container file
# (quadlet sets the io.containers.autoupdate=registry label). The nightly
# `podman auto-update` run compares the remote digest of each labeled
# tag against local storage; on drift it pulls and systemd restarts the
# unit onto the new image. Containers WITHOUT the label are never
# touched — pinned images stay where they are.
#
# Also runs a weekly `podman image prune -f` (dangling/untagged `<none>`
# layers only — NEVER touches named/tagged images, even for stopped or
# on-demand containers) at idle I/O priority to prevent CI and build
# layers from accumulating unboundedly. Runs in the user manager for
# rootless storage on every enabled host, and also in the system manager
# when `mode = "system"`.
#
# Supports two modes:
#   - mode = "system": rootful quadlets in the system systemd manager (e.g. bees)
#   - mode = "user":   rootless quadlets in the user systemd manager (e.g. bee)
#
# Requires modules/freshness-checks.nix for the `alert-failure@` template
# (both system and user variants live there).

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.homelab-podman-auto-update;
in
{
  options.services.homelab-podman-auto-update = {
    enable = lib.mkEnableOption "nightly podman auto-update for quadlets with AutoUpdate=registry";

    mode = lib.mkOption {
      type = lib.types.enum [
        "system"
        "user"
      ];
      default = "system";
      description = "Run in the system manager (rootful quadlets) or user manager (rootless quadlets).";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "crussell";
      description = ''User account to guard with ConditionUser when mode = "user".'';
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      (lib.mkIf (cfg.mode == "system") {
        systemd.services.podman-auto-update = {
          description = "podman auto-update (system quadlets with AutoUpdate=registry)";
          after = [ "network-online.target" ];
          wants = [ "network-online.target" ];
          # alert-failure@ template from modules/freshness-checks.nix
          onFailure = [ "alert-failure@podman-auto-update.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.podman}/bin/podman auto-update";
          };
        };

        systemd.timers.podman-auto-update = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "*-*-* 04:30";
            RandomizedDelaySec = "45min";
            Persistent = true;
          };
        };

        systemd.services.podman-image-prune = {
          description = "Weekly dangling Podman image prune (system/rootful)";
          onFailure = [ "alert-failure@podman-image-prune.service" ];
          serviceConfig = {
            Type = "oneshot";
            Nice = 15;
            IOSchedulingClass = "idle";
            ExecStart = "${pkgs.podman}/bin/podman image prune -f";
          };
        };

        systemd.timers.podman-image-prune = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnCalendar = "Sun *-*-* 05:00";
            RandomizedDelaySec = "30min";
            Persistent = true;
          };
        };
      })

      (lib.mkIf (cfg.mode == "user") {
        systemd.user.services.podman-auto-update = {
          description = "podman auto-update (rootless quadlets with AutoUpdate=registry)";
          # user-manager alert-failure@ template from modules/freshness-checks.nix
          onFailure = [ "alert-failure@podman-auto-update.service" ];
          unitConfig.ConditionUser = cfg.user;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.podman}/bin/podman auto-update";
          };
        };

        systemd.user.timers.podman-auto-update = {
          wantedBy = [ "default.target" ];
          timerConfig = {
            OnCalendar = "*-*-* 04:30";
            RandomizedDelaySec = "45min";
            Persistent = true;
          };
        };
      })

      # Always prune dangling rootless images on enabled hosts (bees runs
      # rootful quadlets via mode="system" AND rootless builds/CI/wankbank).
      {
        systemd.user.services.podman-image-prune = {
          description = "Weekly dangling Podman image prune (user/rootless)";
          onFailure = [ "alert-failure@podman-image-prune.service" ];
          unitConfig.ConditionUser = cfg.user;
          serviceConfig = {
            Type = "oneshot";
            Nice = 15;
            IOSchedulingClass = "idle";
            ExecStart = "${pkgs.podman}/bin/podman image prune -f";
          };
        };

        systemd.user.timers.podman-image-prune = {
          wantedBy = [ "default.target" ];
          timerConfig = {
            OnCalendar = "Sun *-*-* 05:00";
            RandomizedDelaySec = "30min";
            Persistent = true;
          };
        };
      }
    ]
  );
}
