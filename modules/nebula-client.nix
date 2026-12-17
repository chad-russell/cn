# ── Nebula VPN Client Module ───────────────────────────────────────
#
# Standard Nebula client config for homelab machines.
# Lighthouses: 10.10.0.1 (bee local) and 10.10.0.2 (Hetzner)
#
# Usage in host config:
#   imports = [ ./modules/nebula-client.nix ];
#   # Then place certs at /etc/nebula/{ca.crt,host.crt,host.key}
#
# Certs are NOT managed by this module — deploy them separately
# (via agenix or manual copy) before enabling.
#
# This module enables the homelab network and sets its connection
# defaults. Don't import it on lighthouse hosts (gateway configures
# Nebula manually); a host can opt out with
# `services.nebula.networks.homelab.enable = lib.mkForce false;`.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  hostMeta = import ../lib/host-meta.nix;
  localLhIp = hostMeta.nebula-lh.nebula;
  publicLhIp = hostMeta.gateway.nebula;
in
{
  config = {
    services.nebula.networks.homelab = {
      enable = lib.mkDefault true;

      ca = "/etc/nebula/ca.crt";
      cert = "/etc/nebula/host.crt";
      key = "/etc/nebula/host.key";

      staticHostMap = {
        ${localLhIp} = [ "${hostMeta.bee.lan}:4243" ];
        ${publicLhIp} = [ "${hostMeta.gateway.lan}:4242" ];
      };

      isLighthouse = false;
      isRelay = false;
      lighthouses = [
        localLhIp
        publicLhIp
      ];
      relays = [ publicLhIp ];

      listen.host = "0.0.0.0";
      listen.port = lib.mkDefault null;

      tun.disable = false;

      firewall.outbound = [
        {
          port = "any";
          proto = "any";
          host = "any";
        }
      ];
      # Default inbound policy: allow the trusted inner mesh (group "servers"
      # plus personal devices by cert CN — NOT group "client", which the
      # public-facing hetzner-lighthouse cert currently shares) plus ICMP for
      # gateway's off-box fleet-watch. Hosts with narrower or public-proxy
      # exposure override this list in their own configuration.nix.
      firewall.inbound = lib.mkDefault [
        {
          port = "any";
          proto = "icmp";
          host = "any";
        }
        {
          port = "any";
          proto = "any";
          group = "servers";
        }
        {
          port = "any";
          proto = "any";
          host = "thinkpad";
        }
        {
          port = "any";
          proto = "any";
          host = "phone";
        }
      ];

      settings = {
        punchy = {
          punch = true;
          respond = true;
        };
        preferred_ranges = [ "192.168.20.0/24" ];
        logging = {
          level = "info";
          format = "text";
        };
        lighthouse.interval = 60;
        firewall.conntrack = {
          tcp_timeout = "120h";
          udp_timeout = "3m";
          default_timeout = "10m";
          max_connections = 100000;
        };
      };
    };

    # Ensure nebula service user can read cert files when enabled
    systemd.tmpfiles.rules = lib.mkIf config.services.nebula.networks.homelab.enable [
      "Z /etc/nebula/ca.crt  0440 root nebula-homelab -"
      "Z /etc/nebula/host.crt 0440 root nebula-homelab -"
      "Z /etc/nebula/host.key 0440 root nebula-homelab -"
    ];
  };
}
