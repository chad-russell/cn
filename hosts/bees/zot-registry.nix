# ── bees: zot OCI registry ──────────────────────────────────────────
#
# Serves CI-built images over Nebula (10.10.0.6:5000, plain HTTP inside
# the WireGuard tunnel): sweatshop/app and comfylab/app, pulled and run as
# quadlets on bee (hosts/bee/), and tastyquant's image.
#
# zot retention (zot/zot-config.json): per-repo policies, last N tags per
# pattern. PATTERNS ARE UNANCHORED GO REGEX (retention/matcher.go), NOT
# globs: the original ["44"]/["44-*"] kept EVERYTHING — "44" substring-
# matches every "44-…" tag, first-match-wins bound them all to the
# rule-less policy (observed 2026-09-17: 39 tags accumulating, 31G).
# Always anchor: "^stable$" / "^[0-9a-f]{7,40}$".
#
# Only sweatshop/* has a policy. Every other repository (comfylab/app,
# tastyquant/app, and anything added later) matches none, so retention
# never deletes their tags. (The `cn/*` policy went away on 2026-12-10
# with the Bluefin host image it retained.)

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
  # Quadlet units don't restart when a bind-mounted config file changes;
  # without this a retention-policy edit only applies on the next reboot.
  # overrideStrategy = "asDropin" is REQUIRED: a bare option here would make
  # NixOS write a top-level zot.service that SHADOWS the podman quadlet
  # generator's unit (/etc/systemd/system beats /run/systemd/generator) —
  # an ExecStart-less stub systemd refuses to start. That is exactly what
  # took zot down at the 2026-11-12 switch (first trigger-fired restart in a
  # month). As a drop-in it merges into the generated unit instead.
  systemd.services.zot = {
    overrideStrategy = "asDropin";
    restartTriggers = [ config.environment.etc."zot/config.json".source ];
  };
  system.activationScripts.zot-dirs = lib.stringAfter [ "users" ] ''
    mkdir -p /var/lib/zot
  '';
}
