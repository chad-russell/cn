# ── bees: zot OCI registry ──────────────────────────────────────────
#
# Serves CI-built images over Nebula (10.10.0.6:5000, plain HTTP inside
# the WireGuard tunnel): sweatshop/app and comfylab/app, pulled and run as
# quadlets on bee (hosts/bee/), and tastyquant's image.
#
# zot retention (zot-config.json): per-repo policies, last N tags per
# pattern. PATTERNS ARE UNANCHORED GO REGEX (retention/matcher.go), NOT
# globs: the original ["44"]/["44-*"] kept EVERYTHING — "44" substring-
# matches every "44-…" tag, first-match-wins bound them all to the
# rule-less policy (observed 2026-09-17: 39 tags accumulating, 31G).
# Always anchor: "^stable$" / "^[0-9a-f]{7,40}$".
#
# The `cn/*` policy is left in place on purpose: it is what lets zot's GC
# age out the Bluefin host images that were published here until the
# thinkpad moved to NixOS (2026-12-09). Nothing pushes to it any more.
# Remove the policy together with /var/lib/zot's `cn/` directory, once
# those blobs are confirmed gone.

{ config, lib, ... }:

{
  environment.etc."containers/systemd/zot.container" = {
    source = ./zot.container;
    mode = "0644";
  };
  environment.etc."zot/config.json" = {
    source = ./zot-config.json;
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
