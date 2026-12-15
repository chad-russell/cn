# ── forgery: unified GitHub + Forgejo PR inbox, review, and CI UI ──
#
# Shared NixOS module for bees (10.10.0.6, CLI + server) and bee (CLI only):
#   - Installs `forgery` CLI onto PATH for crussell.
#   - When `services.forgery.server.enable` is true (default), runs
#     `forgery serve --bind <host-nebula-ip>:7475` as a lingering systemd
#     user service (`forgery.service`) for crussell, fronted by bees Caddy
#     (hosts/bees/caddy/routes/internal/forgery.caddy).
#
# Shared service boilerplate lives in lib/mk-toolkit-service.nix.
{
  config,
  lib,
  pkgs,
  forgery,
  toolkit-ui,
  ...
}:

let
  system = pkgs.stdenv.hostPlatform.system;
  forgeryPkg = forgery.packages.${system}.default;
  forgeryUiPkg = toolkit-ui.packages.${system}.forgery;
in
import ../lib/mk-toolkit-service.nix {
  inherit config lib;
  imports = [ ./agent-secrets.nix ];

  name = "forgery";
  # Skill bundled with the tool (versioned with it).
  skills.forgery = "${forgery}/skills/forgery";
  hasServerToggle = true;
  enableDescription = "forgery CLI and optional forgery serve user service";
  serviceDescription = "forgery unified GitHub/Forgejo PR inbox and web UI";
  defaultPort = 7475;
  package = forgeryPkg;
  staticDir = forgeryUiPkg;

  # Guarantee gh (`token_cmd = ["gh", "auth", "token"]`) on PATH alongside
  # forgery and the system profile.
  extraPath = [ pkgs.gh ];

  # Boot-started user units do not source /etc/zshenv; load forgejo-token
  # so FORGEJO_TOKEN is available to `forgery serve`.
  environmentFiles = [ config.age.secrets.forgejo-token.path ];
}
