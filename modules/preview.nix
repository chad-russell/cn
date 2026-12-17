# ── preview: isolated multi-container preview environments CLI ─────
#
# Shared NixOS module for bee and bees:
#   - Installs the `preview` CLI onto PATH.
#   - Links the bundled `preview` skill into ~/.agents/skills and
#     ~/.claude/skills via modules/agent-skills.nix.
{
  config,
  lib,
  pkgs,
  preview,
  ...
}:

let
  cfg = config.services.preview;
  system = pkgs.stdenv.hostPlatform.system;
  previewPkg = preview.packages.${system}.default;
in
{
  imports = [ ./agent-skills.nix ];

  options.services.preview.enable = lib.mkEnableOption "preview CLI and bundled agent skill";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ previewPkg ];
    homelab.agentSkills.fromNix.preview = "${preview}/skills/preview";
  };
}
