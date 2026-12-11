# Forgejo Actions runner on bees — `nix-host` label for real nix work.
#
# Second runner in the fleet (bee runs ubuntu-latest:host, see
# hosts/bee/forgejo-runner.nix). bees is the big iron (16C/32T, 62 GB,
# deploy origin), so it gets the `nix-host` label for CI that needs real
# nix evaluation/builds. Host-exec backend — docker-label runners cannot
# do nix closures sanely; no docker labels for nix build jobs.
#
# nix works for the job user without extra grants (daemon socket is
# 0666, allowed-users = *, flakes enabled system-wide, and /nix/store
# is readable); pinned flake inputs are already in bees's store.
# Uses NixOS 26.11's native services.forgejo-runner with declarative UUID +
# LoadCredential token_url (raw runner token extracted from the pre-26.11
# .runner state file, so no runner re-registration is needed).
{
  config,
  lib,
  pkgs,
  ...
}:

{
  services.forgejo-runner.instances.bees = {
    enable = true;
    settings = {
      log.level = "info";
      runner.labels = [ "nix-host:host" ];
      server.connections.default = {
        url = "https://git.crussell.io";
        uuid = "b683cec3-1bfc-4ed1-a43c-827617e0527a";
      };
    };
    secrets.server.connections.default.token_url = config.age.secrets.forgejo-runner-auth-bees.path;
    # Module defaults (bash … wget) + nix. hostPackages become the unit
    # PATH for :host jobs — the job shell sees exactly these (+ actions
    # tooling), NOT bees's systemPackages, so keep the list explicit.
    # Deploy jobs (deploy.yml) additionally need ssh/sudo/nixos-rebuild/
    # systemd-run. The bubblebox block (2026-09-22, DESIGN-gitops.md §4 in
    # bubblebox-pkgs) covers tools/verify.sh + tools/nightly.sh + the
    # engine's shelled-out deps (mountpoint, tar, grep) for CI on this
    # runner.
    hostPackages = with pkgs; [
      bash
      coreutils
      curl
      gawk
      gitMinimal
      gnused
      jq # update-flake.yml flake.lock revision lookup
      nodejs
      wget
      nix
      openssh
      sudo
      nixos-rebuild
      systemd # systemd-run (detached bees self-switch in deploy.yml)
      # ── bubblebox CI (verify/nightly/publish workflows) ──
      podman # package builds (rootless; subuid already configured)
      python3 # verify.sh smoke/gate helpers (tomllib)
      composefs # mkcomposefs + composefs-info (engine store primitives)
      bubblewrap # sandbox runtime for smoke runs
      fuse3 # fusermount3 (setuid wrapper is resolved by the engine ≥8d59009)
      util-linux # mountpoint (staleness probes)
      findutils
      gnutar
      gnugrep
      gzip # tar -czf shells out to gzip (build-portable.sh artifact packing)
    ];
  };

  age.secrets.forgejo-runner-auth-bees.file = ../../secrets/forgejo-runner-auth-bees.age;

  # composefs + bubblewrap are runtime deps of the bubblebox CI jobs this
  # runner now serves (DESIGN-gitops.md §4): the engine's store/descriptor
  # primitives and the sandbox runtime for smoke runs. Installed system-wide
  # (not just hostPackages) so interactive debugging on bees has them too.
  environment.systemPackages = with pkgs; [
    composefs
    bubblewrap
  ];

  # CI deploys (deploy.yml) run the daemon and its :host job shells as
  # crussell — the module default DynamicUser can build but has no SSH
  # keys or sudo for `nix run .#deploy`. State stays under
  # /var/lib/forgejo-runner/bees (WorkingDirectory + StateDirectory), so
  # repointing HOME is safe: job shells resolve ~/.ssh and gitconfig as
  # crussell. ExecPaths is cleared because DynamicUser is disabled (the
  # module only sets ExecPaths to undo DynamicUser's noexec id-mapped
  # mount). Trust note: single-user forge (registration disabled) — only
  # chad/glen can open PRs that execute jobs here.
  systemd.services.forgejo-runner-bees = {
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = lib.mkForce "crussell";
      Group = lib.mkForce "users";
      ExecPaths = lib.mkForce [ ];
    };
    environment.HOME = lib.mkForce "/home/crussell";
  };
}
