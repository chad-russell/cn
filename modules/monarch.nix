# modules/monarch.nix — read-only Monarch Money CLI on bee, bees, and think.
#
# Installs pkgs/monarch (`monarch`, `monarch-login`, `monarch-session-encrypt`)
# and decrypts the shared Monarch session (secrets/monarch-session.age, the
# engine's token JSON) to /run/agenix/monarch-session, owner crussell 0400.
# `monarch` reads only that file, through a throwaway HOME, so every host uses
# the same session and nothing persists under ~/.monarch-mcp-server.
#
# Refresh (cookie expired → 401): see the monarch skill, "Auth failures".
{ config, pkgs, ... }:

{
  age.secrets.monarch-session = {
    file = ../secrets/monarch-session.age;
    owner = "crussell";
    mode = "0400";
  };

  environment.systemPackages = [
    (pkgs.callPackage ../pkgs/monarch {
      sessionFile = config.age.secrets.monarch-session.path;
    })
  ];
}
