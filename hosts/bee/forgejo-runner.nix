# Forgejo Actions runner on bee — executes CI jobs from git.crussell.io
# (Forgejo on gateway, see hosts/gateway/forgejo.nix).
#
# Single instance, host-exec backend ("seddit-rust:host", "ubuntu-latest:host")
# — jobs run directly on bee. Uses NixOS 26.11's native services.forgejo-runner
# with declarative UUID + LoadCredential token_url (raw runner token extracted
# from the pre-26.11 .runner state file, so no runner re-registration is needed).
{ config, pkgs, ... }:

{
  services.forgejo-runner.instances.bee = {
    enable = true;
    settings = {
      log.level = "info";
      # seddit-rust: chad/seddit's CI (the sdt gates — containerized
      # cargo via the podman API socket). The job env points sdt at the
      # ROOTFUL socket (ci.yml: SDT_CONTAINER_HOST) and the unit's
      # supplementary group below grants socket access.
      runner.labels = [
        "seddit-rust:host"
        "ubuntu-latest:host"
      ];
      server.connections.default = {
        url = "https://git.crussell.io";
        uuid = "f1515d10-c331-4fe0-bdae-ec4fe14783d2";
      };
    };
    secrets.server.connections.default.token_url = config.age.secrets.forgejo-runner-auth-bee.path;
    # podman + the sdt tooling: jobs drive containers through
    # /run/podman/podman.sock (0660 root:podman).
    hostPackages = with pkgs; [
      bash
      coreutils
      curl
      gitMinimal
      nodejs
      wget
      podman
    ];
  };

  # Socket access for the (DynamicUser) runner: the podman group owns
  # the rootful socket. SupplementaryGroups is the sanctioned shape for
  # shared groups on dynamic users (the primary Group must stay the
  # passwd one or rootless podman dies — nix gotcha).
  systemd.services.forgejo-runner-bee.serviceConfig.SupplementaryGroups = [ "podman" ];

  age.secrets.forgejo-runner-auth-bee.file = ../../secrets/forgejo-runner-auth-bee.age;
}
