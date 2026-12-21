# ── OpenCode system configuration ───────────────────────────────────
#
# On Linux OpenCode reads /etc/opencode/opencode.json as its system
# configuration: highest precedence, merged with ~/.config/opencode and
# project files, which cannot override the keys set here.
#
# Today it carries only the Gloo providers, generated from lib/models.nix
# so OpenCode and Hermes (hosts/bee/hermes.nix) list the same models on
# every host that installs OpenCode. Fleet-wide OpenCode settings (agents,
# permissions, MCP) belong in this object too, not in per-host dotfiles.

{
  lib,
  pkgs,
  ...
}:

let
  models = import ../lib/models.nix;
  ids = map (m: m.id) models.glooModels;
  # listToAttrs would silently drop a duplicate id; fail the build instead.
  duplicates = lib.filter (id: lib.count (x: x == id) ids > 1) ids;
in
{
  assertions = [
    {
      assertion = duplicates == [ ];
      message = "lib/models.nix: glooModels has duplicate ids: ${lib.concatStringsSep ", " (lib.unique duplicates)}";
    }
  ];

  environment.etc."opencode/opencode.json".source = (pkgs.formats.json { }).generate "opencode.json" {
    "$schema" = "https://opencode.ai/config.json";
    providers = models.glooOpenCodeProviders;
  };
}
