# ── sagent + preview: isolated OCI sandboxes & HTTP/SSE server ──────
#
# Shared NixOS module for bee (10.10.0.12) and bees (10.10.0.6):
#   - Installs `sagent` and its sibling `preview` CLI onto PATH for crussell.
#   - Runs `sagent serve --bind <host-nebula-ip>:7474` as a lingering systemd
#     user service (`sagent.service`) for crussell, fronted by bees Caddy
#     (hosts/bees/caddy/routes/internal/sagent.caddy).
#
# Boot race: user units cannot order after the system `nebula@homelab.service`
# unit, so `sagent serve` may hit EADDRNOTAVAIL once if the tun address is not
# up yet. `Restart = "on-failure"` with `RestartSec = "5s"` retries cleanly
# without tripping systemd's default StartLimitBurst (5 in 10s).
#
# `KillMode = "process"` ensures upgrading/restarting `sagent.service` leaves
# running sandbox containers and detached `preview bridge serve` daemons alive.
#
# Nebula firewall: `modules/nebula-client.nix` allows any/any inbound, and
# `modules/sweatshop-sandbox-host.nix` narrows only TCP 8750 (leaving 1-8749
# and 8751-65535 open to `host = "any"`), so TCP 7474 is already permitted
# between overlay hosts without conflicting with that module's `mkForce` rule.
# We still open TCP 7474 on `nebula.homelab` in `networking.firewall` in case
# the host firewall is ever re-enabled.
{
  config,
  lib,
  pkgs,
  preview,
  sagent,
  toolkit-ui,
  ...
}:

let
  cfg = config.services.sagent;
  hostMeta = import ../lib/host-meta.nix;
  system = pkgs.stdenv.hostPlatform.system;
  sagentPkg = sagent.packages.${system}.default;
  sagentUiPkg = toolkit-ui.packages.${system}.sagent;
  previewPkg = preview.packages.${system}.default;
  portStr = toString cfg.port;
in
{
  imports = [ ./agent-secrets.nix ];

  options.services.sagent = {
    enable = lib.mkEnableOption "sagent and preview CLIs plus the sagent serve user service";

    port = lib.mkOption {
      type = lib.types.port;
      default = 7474;
      description = "TCP port for sagent serve on the host's Nebula IP.";
    };

    bindAddress = lib.mkOption {
      type = lib.types.str;
      default = hostMeta.${config.networking.hostName}.nebula;
      description = "IP address for sagent serve to bind (defaults to this host's Nebula IP from lib/host-meta.nix).";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      sagentPkg
      previewPkg
    ];

    # Keep crussell's user manager running at boot without an interactive login.
    users.users.crussell.linger = true;

    systemd.user.services.sagent = {
      description = "sagent HTTP/SSE API server and web UI (${cfg.bindAddress}:${portStr})";
      after = [ "network-online.target" ];
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = "crussell";
      # Keep /run/wrappers/bin first so rootless podman resolves setuid
      # newuidmap/newgidmap; guarantee sagent, preview, podman, and git on PATH
      # alongside the system profile (conmon, crun, pasta, kill, ssh).
      environment.PATH = lib.mkForce "/run/wrappers/bin:${
        lib.makeBinPath [
          sagentPkg
          previewPkg
          pkgs.podman
          pkgs.git
        ]
      }:/run/current-system/sw/bin";
      serviceConfig = {
        WorkingDirectory = "%h";
        # Boot-started user units do not source /etc/zshenv; load the shared
        # agenix env files so sagent's `env_passthrough` forwards provider and
        # Forgejo keys into sandboxes launched from `sagent serve`.
        EnvironmentFile = [
          config.age.secrets.zai-api-key.path
          config.age.secrets.gloo-api-key.path
          config.age.secrets.openrouter-api-key.path
          config.age.secrets.forgejo-token.path
        ];
        ExecStart = "${sagentPkg}/bin/sagent serve --bind ${cfg.bindAddress}:${portStr} --static-dir ${sagentUiPkg}";
        Restart = "on-failure";
        RestartSec = "5s";
        KillMode = "process";
      };
    };

    networking.firewall.interfaces."nebula.homelab".allowedTCPPorts = [ cfg.port ];
  };
}
