# ── Shared toolkit CLI + lingering user-service helper ──────────────
#
# Factors the repeated NixOS module boilerplate for the homelab toolkit
# services (modules/sagent.nix, modules/forgery.nix, modules/quadview.nix):
#   - options.services.<name>.{enable, [server.enable], port, bindAddress}
#   - environment.systemPackages (CLI + optional extraPackages)
#   - users.users.crussell.linger = true
#   - systemd.user.services.<name> with ConditionUser = "crussell",
#     Restart = "on-failure", RestartSec = "5s",
#     onFailure = [ "alert-failure@<name>.service" ],
#     --static-dir UI serving, and /run/wrappers/bin first on PATH
#   - networking.firewall.interfaces."nebula.homelab".allowedTCPPorts
#   - homelab.agentSkills.fromNix for skills bundled with the tool
#     (modules/agent-skills.nix links them into the harness skill roots)
#
# Boot race: user units cannot order after the system `nebula@homelab.service`
# unit, so `<name> serve` may hit EADDRNOTAVAIL once if the tun address is not
# up yet. `Restart = "on-failure"` with `RestartSec = "5s"` retries cleanly
# without tripping systemd's default StartLimitBurst (5 in 10s).
#
# Nebula firewall: `modules/nebula-client.nix` allows any/any inbound. We still
# open `cfg.port` on `nebula.homelab` in `networking.firewall` in case the host
# firewall is ever re-enabled.

{
  config,
  lib,
  name,
  enableDescription,
  serviceDescription,
  defaultPort,
  package,
  staticDir ? null,
  extraArgs ? [ ],
  extraOptions ? { },
  extraPackages ? [ ],
  extraPath ? [ ],
  environmentFiles ? [ ],
  extraServiceConfig ? { },
  extraConfig ? { },
  hasServerToggle ? false,
  imports ? [ ],
  # name → skill dir shipped with the tool, e.g. { forgery = "${src}/skills/forgery"; }
  skills ? { },
}:

let
  cfg = config.services.${name};
  hostMeta = import ./host-meta.nix;
  portStr = toString cfg.port;
  serverEnabled = if hasServerToggle then cfg.server.enable else true;
  execArgs = [
    "${package}/bin/${name}"
    "serve"
    "--bind"
    "${cfg.bindAddress}:${portStr}"
  ]
  ++ lib.optionals (staticDir != null) [
    "--static-dir"
    (toString staticDir)
  ]
  ++ extraArgs;
in
{
  imports = imports ++ [ ../modules/agent-skills.nix ];

  options.services.${name} = {
    enable = lib.mkEnableOption enableDescription;

    port = lib.mkOption {
      type = lib.types.port;
      default = defaultPort;
      description = "TCP port for ${name} serve on the host's Nebula IP.";
    };

    bindAddress = lib.mkOption {
      type = lib.types.str;
      default = hostMeta.${config.networking.hostName}.nebula;
      description = "IP address for ${name} serve to bind (defaults to this host's Nebula IP from lib/host-meta.nix).";
    };
  }
  // extraOptions
  // lib.optionalAttrs hasServerToggle {
    server.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to run the ${name} serve lingering systemd user service and open its firewall port.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        environment.systemPackages = [ package ] ++ extraPackages;
        homelab.agentSkills.fromNix = skills;
      }

      (lib.mkIf serverEnabled {
        # Keep crussell's user manager running at boot without an interactive login.
        users.users.crussell.linger = true;

        systemd.user.services.${name} = {
          description = "${serviceDescription} (${cfg.bindAddress}:${portStr})";
          after = [ "network-online.target" ];
          wantedBy = [ "default.target" ];
          # User-manager alert-failure@ template from modules/freshness-checks.nix.
          onFailure = [ "alert-failure@${name}.service" ];
          unitConfig.ConditionUser = "crussell";
          # Keep /run/wrappers/bin first so rootless podman resolves setuid
          # newuidmap/newgidmap alongside the tool's own binary + extraPath.
          environment.PATH = lib.mkForce "/run/wrappers/bin:${
            lib.makeBinPath ([ package ] ++ extraPath)
          }:/run/current-system/sw/bin";
          serviceConfig = {
            WorkingDirectory = "%h";
            ExecStart = lib.escapeShellArgs execArgs;
            Restart = "on-failure";
            RestartSec = "5s";
          }
          // lib.optionalAttrs (environmentFiles != [ ]) {
            EnvironmentFile = environmentFiles;
          }
          // extraServiceConfig;
        };

        networking.firewall.interfaces."nebula.homelab".allowedTCPPorts = [ cfg.port ];
      })

      extraConfig
    ]
  );
}
