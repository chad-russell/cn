# hosts/bee/artifacts.nix — static artifact host
#
# https://artifacts.internal.crussell.io — bees caddy terminates TLS
# (wildcard *.internal.crussell.io) and proxies to bee 10.10.0.12:8910
# (route: hosts/bees/caddy/routes/internal/artifacts.caddy).
#
# Serves ~/artifacts (restic-covered) + a tiny JSON API:
#   POST /-/publish, POST /-/delete, POST /-/reindex, GET /-/health
# consumed by the catalog page (~/artifacts/index.html) and the
# fleet-wide `publish-artifact` CLI (pkgs/publish-artifact, installed on
# bee/bees/think by modules/ai-harnesses.nix), which uploads to /-/publish
# so any Nebula host can publish.
#
# Replaces the hermes-era off-repo `python -m http.server` user unit
# (2026-09-07, ~/.config/systemd/user/artifacts-server.service — FBQ
# pattern) now that the catalog needs delete/reindex. The agent skill
# `artifacts` documents the publishing workflow.
{ config, pkgs, ... }:
let
  fleet = import ../../lib/fleet.nix;
  # Copy into the store AND gate on byte-compilation — a SyntaxError in the
  # python must fail the *build*, not the running unit (that bit us once:
  # 2026-09-14, `global` after use shipped through a clean nix eval).
  serverPy =
    pkgs.runCommand "artifacts-server.py"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        install -Dm644 ${./artifacts-server.py} $out
        python3 -m py_compile $out
      '';
in
{
  systemd.services.artifacts-server = {
    description = "Static artifact host — ~/artifacts → artifacts.internal.crussell.io";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      User = "crussell";
      Group = "users";
      ExecStart = "${pkgs.python3}/bin/python3 ${serverPy} --bind ${fleet.hosts.bee.nebula} --port 8910 --root /home/crussell/artifacts";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };
}
