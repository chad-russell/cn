# ── bubblebox Host Support ─────────────────────────────────────────
#
# Installs the Nix-packaged bubblebox engine (pkgs/bubblebox) and its
# rootless runtime dependencies (bubblewrap, fuse3, composefs, util-linux),
# enables the setuid fusermount3 wrapper (programs.fuse.enable, opt-in in
# NixOS 26.11+), and adds ~/.local/bin to PATH so exported bubblebox
# wrappers resolve automatically in interactive and login shells.
#
# Imported by modules/base-server.nix (default-enabled on bee and bees)
# and hosts/think/configuration.nix (explicitly enabled).

{
  config,
  lib,
  pkgs,
  bubblebox,
  ...
}:

let
  cfg = config.services.homelab-bubblebox;
in
{
  options.services.homelab-bubblebox = {
    enable = lib.mkEnableOption "bubblebox engine, rootless FUSE/composefs runtime dependencies, and ~/.local/bin on PATH";
  };

  config = lib.mkIf cfg.enable {
    # Setuid /run/wrappers/bin/fusermount3 for rootless bubblebox-fuse mounts
    # (default-on in 26.05, explicit opt-in from 26.11 onward).
    programs.fuse.enable = true;

    # Put ~/.local/bin on PATH so exported bubblebox wrappers work everywhere.
    environment.localBinInPath = true;

    environment.systemPackages = [
      bubblebox
      pkgs.bubblewrap
      pkgs.fuse3
      pkgs.composefs
      pkgs.util-linux
    ];
  };
}
