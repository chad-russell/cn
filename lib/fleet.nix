# ── Fleet addressing derived from lib/host-meta.nix ─────────────────
#
# Nix code reads addresses from here instead of hard-coding them:
#
#   fleet = import ../../lib/fleet.nix;
#   "${fleet.hosts.bee.nebula}:8888"   fleet.registry
#
# Plain files Nix installs (quadlets, Caddy routes) use placeholders,
# rendered at build time by `fleet.render` (one file) or
# `fleet.renderDir` (a directory):
#
#   @<host>.nebula@   that host's Nebula IP, for every host in host-meta.nix
#   @registry@        the zot OCI registry (host:port)
#
# Rendering fails the build if a `@<x>.nebula@` placeholder names an
# unknown host, so a typo can't ship as a literal.

let
  hosts = import ./host-meta.nix;
  names = builtins.attrNames hosts;

  # zot on bees (hosts/bees/system-bubblebox/quadlets/zot.container): plain HTTP, Nebula-only.
  registry = "${hosts.bees.nebula}:5000";

  placeholders = map (n: "@${n}.nebula@") names ++ [ "@registry@" ];
  values = map (n: hosts.${n}.nebula) names ++ [ registry ];

  substitute =
    name: text:
    let
      out = builtins.replaceStrings placeholders values text;
    in
    if builtins.length (builtins.split "\\.nebula@" out) > 1 then
      throw "lib/fleet.nix: ${name} has a @<host>.nebula@ placeholder for a host not in lib/host-meta.nix"
    else
      out;
in
{
  inherit hosts registry;

  # Rendered contents of one file, for `environment.etc.<x>.text`.
  render = file: substitute (toString file) (builtins.readFile file);

  # A store directory with every file under `dir` rendered. Real files,
  # not symlinks: consumers bind-mount it into containers (the bees Caddy
  # routes) where /nix/store symlinks would dangle.
  renderDir =
    pkgs: name: dir:
    let
      walk =
        rel:
        let
          entries = builtins.readDir (dir + "/${rel}");
        in
        builtins.concatLists (
          map (
            e:
            let
              path = if rel == "" then e else "${rel}/${e}";
            in
            if entries.${e} == "directory" then walk path else [ path ]
          ) (builtins.attrNames entries)
        );
    in
    pkgs.runCommand name { } (
      builtins.concatStringsSep "\n" (
        map (
          path:
          let
            rendered = pkgs.writeText (baseNameOf path) (
              substitute path (builtins.readFile (dir + "/${path}"))
            );
          in
          ''
            mkdir -p "$out/$(dirname '${path}')"
            cp ${rendered} "$out/${path}"
          ''
        ) (walk "")
      )
    );
}
