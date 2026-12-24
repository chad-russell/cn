# ── Paseo: self-hosted coding-agent daemon & bundled web UI ─────────
#
# Shared NixOS module for bees, bee, and think:
#   - Installs the `paseo` CLI and `paseo-server` daemon onto system PATH.
#   - Runs `paseo-server` as a lingering systemd user service (`paseo.service`)
#     for crussell, loading shared agenix provider/Forgejo tokens via
#     EnvironmentFile and putting bubblebox + Nix harness CLIs on PATH.
#   - Sets `PODMAN_NO_PAUSE_PROCESS=1` for agent shells, so the disposable
#     Podman stores agent scripts build leave no pause process behind.
#   - Listens on loopback (`127.0.0.1:6767`) as the primary listener (so boot
#     never races `nebula@homelab.service`, and local CLI + `ssh://` remote
#     connections + Paseo Desktop auto-attach work out of the box) plus the
#     host's Nebula IP as an extra listener (auto-retried by Paseo until Nebula
#     is up) for direct overlay access and cross-host proxying behind bees's
#     internal Caddy (`hosts/bees/caddy/routes/internal/paseo.caddy`).
#   - Keeps `~/.paseo/config.json` unmanaged by Nix so interactive UI/CLI
#     settings persist across restarts; network/security posture is pinned via
#     PASEO_* deployment env vars.
{
  config,
  lib,
  pkgs,
  paseo,
  ...
}:

let
  cfg = config.services.paseo;
  fleet = import ../lib/fleet.nix;
  hostMeta = import ../lib/host-meta.nix;
  system = pkgs.stdenv.hostPlatform.system;
  paseoPkg = paseo.packages.${system}.paseo;
  portStr = toString cfg.port;
  crussellHome = config.users.users.crussell.home;
  crussellGroup = config.users.users.crussell.group;
  nebulaInterface =
    let
      dev = config.services.nebula.networks.homelab.tun.device or null;
    in
    if dev != null && dev != "" then dev else "nebula.homelab";
  listenAddresses =
    if cfg.bindAddress == "127.0.0.1" then
      "127.0.0.1:${portStr}"
    else
      "127.0.0.1:${portStr},${cfg.bindAddress}:${portStr}";
in
{
  imports = [ ./agent-secrets.nix ];

  options.services.paseo = {
    enable = lib.mkEnableOption "Paseo coding-agent daemon, CLI, and bundled web UI";

    port = lib.mkOption {
      type = lib.types.port;
      default = 6767;
      description = "TCP port for the Paseo daemon (bound on 127.0.0.1 and bindAddress).";
    };

    bindAddress = lib.mkOption {
      type = lib.types.str;
      default = hostMeta.${config.networking.hostName}.nebula;
      description = "Extra IP address to bind alongside 127.0.0.1 (defaults to this host's Nebula IP from lib/host-meta.nix).";
    };

    hostnames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ".internal.crussell.io" ];
      description = "Additional Host header entries allowed by Paseo's DNS-rebinding check (PASEO_HOSTNAMES).";
    };

    corsOrigins = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "https://paseo.internal.crussell.io"
        "https://paseo-bees.internal.crussell.io"
      ];
      description = "Additional browser origins allowed to connect cross-origin to this daemon (PASEO_CORS_ORIGINS), so the single web UI on bees can control headless peer daemons on bee and think.";
    };

    trustedProxies = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "loopback"
        fleet.hosts.bees.nebula
      ];
      description = "Trusted reverse proxy addresses for X-Forwarded-* headers (PASEO_TRUSTED_PROXIES).";
    };

    webUi.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Serve the bundled Paseo browser web UI from the daemon.";
    };

    relay.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Paseo's outbound E2EE relay (disabled by default for Nebula-only access).";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ paseoPkg ];

    # Keep crussell's user manager running at boot without an interactive login.
    users.users.crussell.linger = true;

    # Ensure ~/.paseo exists before first start so nightly restic backups
    # never fail with ENOENT on a fresh install.
    systemd.tmpfiles.rules = [
      "d ${crussellHome}/.paseo 0700 crussell ${crussellGroup} -"
    ];

    systemd.user.services.paseo = {
      description = "Paseo coding-agent daemon (${listenAddresses})";
      after = [ "network-online.target" ];
      wantedBy = [ "default.target" ];
      # User-manager alert-failure@ template from modules/freshness-checks.nix
      # (present on servers; omitted on hosts that don't import it).
      onFailure = lib.optionals (config.systemd.user.services ? "alert-failure@") [
        "alert-failure@paseo.service"
      ];
      unitConfig.ConditionUser = "crussell";
      environment = {
        PASEO_HOME = "${crussellHome}/.paseo";
        PASEO_LISTEN = listenAddresses;
        PASEO_WEB_UI_ENABLED = if cfg.webUi.enable then "true" else "false";
        PASEO_RELAY_ENABLED = if cfg.relay.enable then "true" else "false";
        # Keep /run/wrappers/bin first (sudo, rootless podman newuidmap), followed
        # by bubblebox user/system bins (gh, delta, lazygit, agent-browser),
        # cargo bin, and the NixOS system profile (claude, codex, opencode, fj, git, just).
        PATH = lib.mkForce "/run/wrappers/bin:${crussellHome}/.local/bin:/usr/local/bin:${crussellHome}/.cargo/bin:/run/current-system/sw/bin";
        # Rootless Podman starts a `podman pause` process for every store, and
        # nothing ends it: not the command that started it, a later command,
        # `prune` or `system reset`. Agent scripts build a disposable store each
        # time they run, and with this user manager lingering, every one stayed
        # behind for good (fifteen from one evening of sessions, 2026-12-24).
        # Set on the daemon so every agent shell inherits it: Podman then keeps
        # namespace handles instead and starts no pause process. Other units,
        # the default store included, are untouched.
        PODMAN_NO_PAUSE_PROCESS = "1";
      }
      // lib.optionalAttrs (cfg.hostnames != [ ]) {
        PASEO_HOSTNAMES = lib.concatStringsSep "," cfg.hostnames;
      }
      // lib.optionalAttrs (cfg.corsOrigins != [ ]) {
        PASEO_CORS_ORIGINS = lib.concatStringsSep "," cfg.corsOrigins;
      }
      // lib.optionalAttrs (cfg.trustedProxies != [ ]) {
        PASEO_TRUSTED_PROXIES = lib.concatStringsSep "," cfg.trustedProxies;
      };
      serviceConfig = {
        WorkingDirectory = "%h";
        # Boot-started user units do not source /etc/zshenv; load shared agenix
        # provider and Forgejo tokens for harnesses spawned by Paseo.
        EnvironmentFile = [
          config.age.secrets.zai-api-key.path
          config.age.secrets.gloo-api-key.path
          config.age.secrets.openrouter-api-key.path
          config.age.secrets.forgejo-token.path
          config.age.secrets.cloudflare-lab-token.path
        ];
        ExecStart = "${paseoPkg}/bin/paseo-server" + lib.optionalString (!cfg.relay.enable) " --no-relay";
        Restart = "on-failure";
        RestartSec = "5s";
        KillSignal = "SIGTERM";
        TimeoutStopSec = 15;
      };
    };

    # Keep the Nebula firewall port declared in case the host firewall is
    # enabled (follows tun.device on think).
    networking.firewall.interfaces.${nebulaInterface}.allowedTCPPorts = lib.mkIf (
      cfg.bindAddress != "127.0.0.1"
    ) [ cfg.port ];
  };
}
