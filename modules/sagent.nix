# ── sagent + preview: isolated OCI sandboxes & HTTP/SSE server ──────
#
# Shared NixOS module for bee (10.10.0.12) and bees (10.10.0.6):
#   - Installs `sagent` and its sibling `preview` CLI onto PATH for crussell.
#   - Runs `sagent serve --bind <host-nebula-ip>:7474` as a lingering systemd
#     user service (`sagent.service`) for crussell, fronted by bees Caddy
#     (hosts/bees/caddy/routes/internal/sagent.caddy).
#
# `KillMode = "process"` ensures upgrading/restarting `sagent.service` leaves
# running sandbox containers and detached `preview bridge serve` daemons alive.
# Shared service boilerplate lives in lib/mk-toolkit-service.nix.
{
  config,
  lib,
  pkgs,
  preview,
  sagent,
  toolkit-ui,
  ...
}:

let
  system = pkgs.stdenv.hostPlatform.system;
  sagentPkg = sagent.packages.${system}.default;
  sagentUiPkg = toolkit-ui.packages.${system}.sagent;
  previewPkg = preview.packages.${system}.default;
in
import ../lib/mk-toolkit-service.nix {
  inherit config lib;
  imports = [ ./agent-secrets.nix ];

  name = "sagent";
  # Skills bundled with the tools (versioned with them). sagent-sandbox is
  # for agents inside sandboxes, which sagent mounts itself.
  skills = {
    sagent = "${sagent}/skills/sagent";
    preview = "${preview}/skills/preview";
  };
  enableDescription = "sagent and preview CLIs plus the sagent serve user service";
  serviceDescription = "sagent HTTP/SSE API server and web UI";
  defaultPort = 7474;
  package = sagentPkg;
  staticDir = sagentUiPkg;
  extraPackages = [ previewPkg ];

  # Guarantee preview, podman, and git on PATH alongside sagent and the
  # system profile (conmon, crun, pasta, kill, ssh).
  extraPath = [
    previewPkg
    pkgs.podman
    pkgs.git
  ];

  # Boot-started user units do not source /etc/zshenv; load the shared
  # agenix env files so sagent's `env_passthrough` forwards provider and
  # Forgejo keys into sandboxes launched from `sagent serve`.
  environmentFiles = [
    config.age.secrets.zai-api-key.path
    config.age.secrets.gloo-api-key.path
    config.age.secrets.openrouter-api-key.path
    config.age.secrets.forgejo-token.path
    config.age.secrets.cloudflare-lab-token.path
  ];

  extraServiceConfig.KillMode = "process";

  # Ensure config + durable state dirs exist on every host where sagent is
  # enabled so nightly restic backups (modules/agent-backups.nix) never
  # fail with ENOENT before the first interactive sagent run.
  extraConfig.systemd.tmpfiles.rules = [
    "d /home/crussell/.config/sagent 0755 crussell users -"
    "d /home/crussell/.local/state/sagent 0755 crussell users -"
  ];
}
