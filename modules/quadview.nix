# ── quadview: Podman + Quadlet + systemd dashboard & CLI ───────────
#
# Shared NixOS module for bee (10.10.0.12) and bees (10.10.0.6):
#   - Installs `quadview` CLI onto PATH for crussell.
#   - Runs `quadview serve --bind <host-nebula-ip>:7476` as a lingering
#     systemd user service (`quadview.service`) for crussell.
#   - On the hub (`bees`), aggregates remote `peers` into one unified fleet
#     dashboard served at `quadview.internal.crussell.io`
#     (hosts/bees/caddy/routes/internal/quadview.caddy).
#   - On peer nodes (`bee`), runs API-only (`serveUi = false`).
#
# Shared service boilerplate lives in lib/mk-toolkit-service.nix.
{
  config,
  lib,
  pkgs,
  quadview,
  toolkit-ui,
  ...
}:

let
  system = pkgs.stdenv.hostPlatform.system;
  quadviewPkg = quadview.packages.${system}.default;
  quadviewUiPkg = toolkit-ui.packages.${system}.quadview;
  cfg = config.services.quadview;

  peerArg = peer: "${peer.name}=${peer.url}${lib.optionalString (peer.role != null) "#${peer.role}"}";
in
import ../lib/mk-toolkit-service.nix {
  inherit config lib;

  name = "quadview";
  # Skill bundled with the tool (versioned with it).
  skills.quadview = "${quadview}/skills/quadview";
  enableDescription = "quadview CLI and the quadview serve user service";
  serviceDescription = "quadview Podman/Quadlet/systemd dashboard and HTTP/SSE API";
  defaultPort = 7476;
  package = quadviewPkg;
  staticDir = if cfg.serveUi then quadviewUiPkg else null;

  extraOptions = {
    serveUi = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to serve the static toolkit-ui web frontend from this host (set false on API-only peers).";
    };

    hostRole = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional role label shown for this host in the fleet UI (e.g. `production`, `dev`, `storage`).";
    };

    peers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Display name / route slug for the peer host.";
            };
            url = lib.mkOption {
              type = lib.types.str;
              description = "Base HTTP URL of the peer's quadview serve endpoint over Nebula.";
            };
            role = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Optional role label shown for this peer in the fleet UI.";
            };
          };
        }
      );
      default = [ ];
      description = "Remote quadview peers aggregated by this hub into one multi-host dashboard.";
    };
  };

  extraArgs =
    lib.optionals (cfg.hostRole != null) [
      "--host-role"
      cfg.hostRole
    ]
    ++ lib.concatMap (peer: [
      "--peer"
      (peerArg peer)
    ]) cfg.peers;

  # Guarantee podman and systemd (systemctl/journalctl) on PATH alongside
  # quadview and the system profile.
  extraPath = [
    pkgs.podman
    pkgs.systemd
  ];
}
