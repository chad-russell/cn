# ── quadview: Podman + Quadlet + systemd dashboard & CLI ───────────
#
# Shared NixOS module for bee (10.10.0.12) and bees (10.10.0.6):
#   - Installs `quadview` CLI onto PATH for crussell.
#   - Runs `quadview serve --bind <host-nebula-ip>:7476` as a lingering
#     systemd user service (`quadview.service`) for crussell, fronted by
#     bees Caddy (hosts/bees/caddy/routes/internal/quadview.caddy).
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
in
import ../lib/mk-toolkit-service.nix {
  inherit config lib;

  name = "quadview";
  enableDescription = "quadview CLI and the quadview serve user service";
  serviceDescription = "quadview Podman/Quadlet/systemd dashboard and HTTP/SSE API";
  defaultPort = 7476;
  package = quadviewPkg;
  staticDir = quadviewUiPkg;

  # Guarantee podman and systemd (systemctl/journalctl) on PATH alongside
  # quadview and the system profile.
  extraPath = [
    pkgs.podman
    pkgs.systemd
  ];
}
