# ── Common NixOS Defaults ──────────────────────────────────────────
#
# Universal NixOS baseline shared across hosts (imported by
# modules/base-server.nix for servers, and ready for desktop hosts like
# think). Contains only settings that apply fleet-wide without assuming
# server-only networking, users, or packages.

{ config, lib, ... }:

{
  # ── Time / Locale ────────────────────────────────────────────────
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # ── Nix settings ─────────────────────────────────────────────────
  nix.settings = lib.mkMerge [
    {
      trusted-users = [
        "root"
        "crussell"
      ];
      auto-optimise-store = true;
    }
    # Pull pre-built closures from bees's signed Harmonia cache on every other
    # host; bees itself is the cache server and must not query itself.
    (lib.mkIf (config.networking.hostName != "bees") {
      extra-substituters = [ "https://nix-cache.internal.crussell.io" ];
      extra-trusted-public-keys = [
        "nix-cache.internal.crussell.io-1:W0rxhqFxfTDPl6i0g3B7euYCC4OX5iubtnBuK2BGRbk="
      ];
      # Fail fast when think is away from Nebula so builds fall through cleanly.
      connect-timeout = 5;
    })
  ];

  # Flakes only. With channels on, NIX_PATH carries
  # /nix/var/nix/profiles/per-user/root/channels, which nobody populates,
  # so every `nix-shell -p` warns. Off, NIX_PATH is just
  # nixpkgs=flake:nixpkgs — the system's own pinned nixpkgs.
  nix.channel.enable = false;

  nix.gc = {
    automatic = true;
    dates = "weekly";
    persistent = true;
    randomizedDelaySec = "10m";
  };

  systemd.services.nix-gc.preStart = ''
    ${config.nix.package.out}/bin/nix-env --delete-generations +15 -p /nix/var/nix/profiles/system
  '';

  # ── Agenix: decrypt secrets at boot ──────────────────────────────
  # Each host decrypts its own secrets using its SSH ed25519 host key
  # (recipients are scoped per-host in secrets/secrets.nix). Because
  # /etc/ssh lives on the root filesystem, decryption does not depend on
  # /home being mounted or on manually placing ~/.config/age/key.txt on
  # nas or gateway after a reinstall.
  age.identityPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];

  # ── SSH client: drop systemd-ssh-proxy include ───────────────────
  # nixpkgs defaults this on, emitting `Include <systemd store
  # path>/…/20-systemd-ssh-proxy.conf` into /etc/ssh/ssh_config. The
  # root-owned store file trips OpenSSH's include security check inside
  # user namespaces (root maps to nobody), so sandboxed agent shells' ssh
  # fails with "Bad owner or permissions". The fragment only adds
  # machine/*, unix/*, vsock/* ProxyCommand aliases for machined-registered
  # containers/VMs — nothing here uses those.
  programs.ssh.systemd-ssh-proxy.enable = false;

  # ── Compressed swap in RAM ───────────────────────────────────────
  zramSwap.enable = lib.mkDefault true;
}
