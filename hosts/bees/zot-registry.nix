# ── bees: zot OCI registry ──────────────────────────────────────────
#
# Serves CI-built images over Nebula (10.10.0.6:5000, plain HTTP inside
# the WireGuard tunnel): comfylab/app and tastyquant/app, pulled and run as
# quadlets on bee (hosts/bee/).
#
# zot retention (zot/zot-config.json): catch-all `**` policy with a 24h
# delete delay and `deleteUntagged: true`. PATTERNS ARE UNANCHORED GO REGEX
# (retention/matcher.go), NOT globs: the original ["44"]/["44-*"] kept
# EVERYTHING — "44" substring-matches every "44-…" tag, first-match-wins
# bound them all to the rule-less policy (observed 2026-09-17: 39 tags
# accumulating, 31G). Always anchor: "^(main|latest|stable)$" /
# "^[0-9a-f]{7,40}$".
#
# Active policy keeps:
#   - `main`, `latest`, `stable` indefinitely
#   - the 5 most recently pushed commit-SHA tags (7–40 hex chars, covering
#     both tastyquant's 7-char SHAs and comfylab's 40-char SHAs)
#   - the 5 most recently pushed tags overall as a fallback for any future
#     semver or timestamped tag format

{ config, lib, ... }:

let
  fleet = import ../../lib/fleet.nix;
in
{
  environment.etc."containers/systemd/zot.container" = {
    text = fleet.render ./zot/zot.container;
    mode = "0644";
  };
  environment.etc."zot/config.json" = {
    source = ./zot/zot-config.json;
    mode = "0644";
  };

  # Restart zot.service on switch whenever /etc/zot/config.json changes
  # (handled alongside zot.container by modules/quadlet-reload.nix — NixOS's
  # switch-to-configuration-ng skips generator-created quadlet units even with
  # overrideStrategy = "asDropin" + restartTriggers).
  services.homelab-quadlet-reload.extraWatchFiles.zot = [ "/etc/zot/config.json" ];

  system.activationScripts.zot-dirs = lib.stringAfter [ "users" ] ''
    mkdir -p /var/lib/zot
  '';
}
