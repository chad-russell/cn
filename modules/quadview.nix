# ── quadview: Podman + Quadlet + systemd dashboard & CLI ───────────
#
# Shared NixOS module for bee (10.10.0.12) and bees (10.10.0.6):
#   - Installs `quadview` CLI onto PATH for crussell.
#   - Runs `quadview serve --bind <host-nebula-ip>:7476` as a lingering
#     systemd user service (`quadview.service`) for crussell, fronted by
#     bees Caddy (hosts/bees/caddy/routes/internal/quadview.caddy).
#
# Boot race: user units cannot order after the system `nebula@homelab.service`
# unit, so `quadview serve` may hit EADDRNOTAVAIL once if the tun address is
# not up yet. `Restart = "on-failure"` with `RestartSec = "5s"` retries
# cleanly without tripping systemd's default StartLimitBurst (5 in 10s).
#
# Nebula firewall: `modules/nebula-client.nix` allows any/any inbound, and
# `modules/sweatshop-sandbox-host.nix` narrows only TCP 8750 (leaving 1-8749
# and 8751-65535 open to `host = "any"`), so TCP 7476 is already permitted
# between overlay hosts without conflicting with that module's `mkForce` rule.
# We still open TCP 7476 on `nebula.homelab` in `networking.firewall` in case
# the host firewall is ever re-enabled.
{
  config,
  lib,
  pkgs,
  quadview,
  toolkit-ui,
  ...
}:

let
  cfg = config.services.quadview;
  hostMeta = import ../lib/host-meta.nix;
  system = pkgs.stdenv.hostPlatform.system;
  quadviewPkg = quadview.packages.${system}.default;
  quadviewUiPkg = toolkit-ui.packages.${system}.quadview;
  portStr = toString cfg.port;
in
{
  options.services.quadview = {
    enable = lib.mkEnableOption "quadview CLI and the quadview serve user service";

    port = lib.mkOption {
      type = lib.types.port;
      default = 7476;
      description = "TCP port for quadview serve on the host's Nebula IP.";
    };

    bindAddress = lib.mkOption {
      type = lib.types.str;
      default = hostMeta.${config.networking.hostName}.nebula;
      description = "IP address for quadview serve to bind (defaults to this host's Nebula IP from lib/host-meta.nix).";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ quadviewPkg ];

    # Keep crussell's user manager running at boot without an interactive login.
    users.users.crussell.linger = true;

    systemd.user.services.quadview = {
      description = "quadview Podman/Quadlet/systemd dashboard and HTTP/SSE API (${cfg.bindAddress}:${portStr})";
      after = [ "network-online.target" ];
      wantedBy = [ "default.target" ];
      unitConfig.ConditionUser = "crussell";
      # Keep /run/wrappers/bin first so rootless podman resolves setuid
      # newuidmap/newgidmap; guarantee quadview, podman, and systemd
      # (systemctl/journalctl) on PATH alongside the system profile.
      environment.PATH = lib.mkForce "/run/wrappers/bin:${
        lib.makeBinPath [
          quadviewPkg
          pkgs.podman
          pkgs.systemd
        ]
      }:/run/current-system/sw/bin";
      serviceConfig = {
        WorkingDirectory = "%h";
        ExecStart = "${quadviewPkg}/bin/quadview serve --bind ${cfg.bindAddress}:${portStr} --static-dir ${quadviewUiPkg}";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };

    networking.firewall.interfaces."nebula.homelab".allowedTCPPorts = [ cfg.port ];
  };
}
