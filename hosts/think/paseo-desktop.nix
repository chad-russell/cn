# ── think: Paseo Desktop (Electron app) ───────────────────────────────
#
# Installs the upstream `paseo` flake's `desktop` package — the same rev
# that runs the Paseo daemons on bees, bee, and think (modules/paseo.nix),
# so the desktop client and every host daemon stay version-locked together
# and arrive pre-built from bees's Harmonia cache.
#
# Local daemon coexistence: `hosts/think/configuration.nix` also enables
# `services.paseo.enable = true` (lingering user systemd service bound to
# 127.0.0.1:6767 + 10.10.0.10:6767). Paseo Desktop probes ~/.paseo on
# startup, sees the non-desktopManaged daemon already running, attaches to
# it directly, and leaves it running when the desktop window quits — so
# local agents survive closing the app and think stays reachable over
# Nebula from mobile and other hosts.
#
# Ships its own XDG launcher (`paseo-desktop.desktop`, `Name=Paseo`) and
# 512px hicolor icon from the Nix store, so GNOME picks it up directly
# with no bubblebox [[files]] entries or stale icon-theme.cache.

{ pkgs, paseo, ... }:

{
  environment.systemPackages = [
    paseo.packages.${pkgs.stdenv.hostPlatform.system}.desktop
  ];
}
