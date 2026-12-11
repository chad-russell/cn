# ── Shared Web Services (Podman Quadlets on bees) ──────────────────
# Linkding, Papra

{
  config,
  lib,
  pkgs,
  ...
}:

{
  age.secrets.papra-env.file = ../../secrets/papra-env.age;

  environment.etc."containers/systemd/linkding.container" = {
    source = ./services/linkding.container;
    mode = "0644";
  };
  environment.etc."containers/systemd/papra.container" = {
    source = ./services/papra.container;
    mode = "0644";
  };

  system.activationScripts.services-dirs = lib.stringAfter [ "users" ] ''
    mkdir -p /var/lib/linkding/data
    mkdir -p /var/lib/papra/data
  '';
}
