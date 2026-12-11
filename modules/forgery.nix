# ── forgery: unified GitHub + Forgejo PR inbox, review, and CI UI ──
#
# Shared NixOS module for bees (10.10.0.6, CLI + server) and bee (CLI only):
#   - Installs `forgery` CLI onto PATH for crussell.
#   - When `services.forgery.server.enable` is true (default), runs
#     `forgery serve --bind <host-nebula-ip>:7475` as a lingering systemd
#     user service (`forgery.service`) for crussell, fronted by bees Caddy
#     (hosts/bees/caddy/routes/internal/forgery.caddy).
#
# Boot race: user units cannot order after the system `nebula@homelab.service`
# unit, so `forgery serve` may hit EADDRNOTAVAIL once if the tun address is
# not up yet. `Restart = "on-failure"` with `RestartSec = "5s"` retries
# cleanly without tripping systemd's default StartLimitBurst (5 in 10s).
#
# Nebula firewall: `modules/nebula-client.nix` allows any/any inbound, and
# `modules/sweatshop-sandbox-host.nix` narrows only TCP 8750 (leaving 1-8749
# and 8751-65535 open to `host = "any"`), so TCP 7475 is already permitted
# between overlay hosts without conflicting with that module's `mkForce` rule.
# We still open TCP 7475 on `nebula.homelab` in `networking.firewall` in case
# the host firewall is ever re-enabled.
{
  config,
  lib,
  pkgs,
  forgery,
  toolkit-ui,
  ...
}:

let
  cfg = config.services.forgery;
  hostMeta = import ../lib/host-meta.nix;
  system = pkgs.stdenv.hostPlatform.system;
  forgeryPkg = forgery.packages.${system}.default;
  forgeryUiPkg = toolkit-ui.packages.${system}.forgery;
  portStr = toString cfg.port;
in
{
  imports = [ ./agent-secrets.nix ];

  options.services.forgery = {
    enable = lib.mkEnableOption "forgery CLI and optional forgery serve user service";

    server.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to run the forgery serve lingering systemd user service and open its firewall port.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 7475;
      description = "TCP port for forgery serve on the host's Nebula IP.";
    };

    bindAddress = lib.mkOption {
      type = lib.types.str;
      default = hostMeta.${config.networking.hostName}.nebula;
      description = "IP address for forgery serve to bind (defaults to this host's Nebula IP from lib/host-meta.nix).";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      { environment.systemPackages = [ forgeryPkg ]; }

      (lib.mkIf cfg.server.enable {
        # Keep crussell's user manager running at boot without an interactive login.
        users.users.crussell.linger = true;

        systemd.user.services.forgery = {
          description = "forgery unified GitHub/Forgejo PR inbox and web UI (${cfg.bindAddress}:${portStr})";
          after = [ "network-online.target" ];
          wantedBy = [ "default.target" ];
          unitConfig.ConditionUser = "crussell";
          # Guarantee gh (`token_cmd = ["gh", "auth", "token"]`) and forgery on
          # PATH alongside the system profile.
          environment.PATH = lib.mkForce "/run/wrappers/bin:${
            lib.makeBinPath [
              forgeryPkg
              pkgs.gh
            ]
          }:/run/current-system/sw/bin";
          serviceConfig = {
            WorkingDirectory = "%h";
            # Boot-started user units do not source /etc/zshenv; load
            # forgejo-token so FORGEJO_TOKEN is available to `forgery serve`.
            EnvironmentFile = [ config.age.secrets.forgejo-token.path ];
            ExecStart = "${forgeryPkg}/bin/forgery serve --bind ${cfg.bindAddress}:${portStr} --static-dir ${forgeryUiPkg}";
            Restart = "on-failure";
            RestartSec = "5s";
          };
        };

        networking.firewall.interfaces."nebula.homelab".allowedTCPPorts = [ cfg.port ];
      })
    ]
  );
}
