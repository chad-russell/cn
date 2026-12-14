# ── Shared Web Services (Podman Quadlets on bees) ──────────────────
# Papra (Linkding migrated to hosts/bees/system-bubblebox/)

{
  config,
  lib,
  pkgs,
  ...
}:

{
  age.secrets.papra-env.file = ../../secrets/papra-env.age;

  environment.etc."containers/systemd/papra.container" = {
    source = ./services/papra.container;
    mode = "0644";
  };

  services.homelab-quadlet-reload.extraWatchFiles.papra = [
    config.age.secrets.papra-env.path
  ];

  system.activationScripts.services-dirs = lib.stringAfter [ "users" ] ''
    mkdir -p /var/lib/papra/data
  '';
}
