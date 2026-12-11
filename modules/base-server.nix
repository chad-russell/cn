# ── Base Server Configuration ──────────────────────────────────────
#
# Shared config for all server hosts (bee, bees, nas, gateway).
# Thinkpad is NOT a server and has its own config.

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./common.nix
    ./server-shell.nix
    ./nebula-hosts.nix
    ./bubblebox-host.nix
  ];

  # Default-enable bubblebox host support on interactive/dev servers (bee, bees);
  # minimal storage/ingress appliances (nas, gateway) stay off unless opted in.
  services.homelab-bubblebox.enable = lib.mkDefault (
    config.networking.hostName == "bee" || config.networking.hostName == "bees"
  );

  # ── Users ────────────────────────────────────────────────────────
  users.users.crussell = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOpNEpdHo8X0L9rgsJ+8fuXA4DodZftJaCd3Q6eCrVsw crussell@fedora"
    ];
  };
  security.sudo.wheelNeedsPassword = false;

  # Root SSH keys (for nixos-anywhere and emergency access)
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOpNEpdHo8X0L9rgsJ+8fuXA4DodZftJaCd3Q6eCrVsw crussell@fedora"
  ];

  # ── SSH ──────────────────────────────────────────────────────────
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = lib.mkDefault false;
    };
  };

  # ── Networking (systemd-networkd) ────────────────────────────────
  systemd.network.enable = true;
  networking.useDHCP = false;
  networking.nameservers = [
    "8.8.8.8"
    "1.1.1.1"
  ];
  networking.enableIPv6 = false;

  # ── Base packages ────────────────────────────────────────────────
  environment.systemPackages = with pkgs; [
    git
    vim
    curl
    htop
    jq
    ethtool
    nfs-utils
    ripgrep
    fd
    # Python one-offs: `uv run --with <pkgs> python …` or PEP 723 inline
    # script metadata. Replaces ad-hoc `nix-shell -p python3.withPackages`
    # (quoting hell, eval cost per invocation). uv envs cache in ~/.cache/uv.
    uv
  ];

  # ── Allow unfree packages ────────────────────────────────────────
  nixpkgs.config.allowUnfree = true;

  boot.loader.systemd-boot.configurationLimit = 15;
  boot.loader.grub.configurationLimit = 15;

  # ── Firmware (shared by all hosts; bees/gateway mkForce for
  #    enableAllFirmware/microcode interactions) ─────────────────────
  hardware.enableRedistributableFirmware = true;

  # ── NFS client support ───────────────────────────────────────────
  services.rpcbind.enable = true;
}
