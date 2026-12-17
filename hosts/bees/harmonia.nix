# ── Harmonia Nix Binary Cache (bees) ────────────────────────────────
#
# Serves bees's local /nix/store as a signed Nix binary cache behind
# bees's internal Caddy at https://nix-cache.internal.crussell.io so
# think (and bee/nas/gateway) pull pre-built closures over Nebula instead
# of compiling locally.
#
# Socket-activated (harmonia.socket -> harmonia.service) with systemd
# LoadCredential loading the root-owned agenix signing key into the
# DynamicUser service. Consumer substituter config lives in
# modules/common.nix.

{ config, ... }:

{
  age.secrets.harmonia-signing-key.file = ../../secrets/harmonia-signing-key.age;

  services.harmonia.cache = {
    enable = true;
    signKeyPaths = [ config.age.secrets.harmonia-signing-key.path ];
    settings = {
      # Port 5000 is taken by zot; bees is IPv4-only.
      bind = "127.0.0.1:5001";
      # Preferred ahead of cache.nixos.org (default priority 40).
      priority = 30;
    };
  };

  # Alert Discord #infra if the binary cache daemon exhausts its restart limit.
  systemd.services.harmonia = {
    startLimitIntervalSec = 60;
    onFailure = [ "alert-failure@harmonia.service" ];
  };
}
