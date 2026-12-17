# ── Nebula VPN Client Module ───────────────────────────────────────
#
# Standard Nebula client config for homelab machines.
# Lighthouses: 10.10.0.1 (bee local) and 10.10.0.2 (Hetzner)
#
# Usage in host config:
#   imports = [ ./modules/nebula-client.nix ];
#
# Certs and keys are managed declaratively for every NixOS client host
# listed in `pkiStems` below: `ca.crt` and `<stem>.crt` come from
# `nebula/pki/` in the Nix store, and `<stem>.key.age` is decrypted at
# activation by agenix into `/run/agenix/nebula-host-key` (owned
# `root:nebula-homelab`, mode `0440`) using `/etc/ssh/ssh_host_ed25519_key`.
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

  # Map NixOS networking.hostName -> file stem under nebula/pki/.
  pkiStems = {
    bee = "bee-host";
    bees = "bees";
    nas = "nas";
    think = "thinkpad";
  };
  pkiStem = pkiStems.${config.networking.hostName} or null;
  nebulaEnabled = config.services.nebula.networks.homelab.enable;
in
{
  config = {
    age.secrets.nebula-host-key = lib.mkIf (nebulaEnabled && pkiStem != null) {
      file = ../nebula/pki/${pkiStem}.key.age;
      owner = "root";
      group = "nebula-homelab";
      mode = "0440";
    };

    services.nebula.networks.homelab = {
      enable = lib.mkDefault true;

      # Content-addressed single-file store paths (builtins.path) so unrelated
      # repo commits don't embed `${self}` and trigger Nebula restarts.
      ca = lib.mkDefault (
        builtins.path {
          path = ../nebula/pki/ca.crt;
          name = "nebula-ca.crt";
        }
      );
      cert = lib.mkIf (pkiStem != null) (
        lib.mkDefault (
          builtins.path {
            path = ../nebula/pki/${pkiStem}.crt;
            name = "nebula-${pkiStem}.crt";
          }
        )
      );
      key = lib.mkIf (pkiStem != null) (lib.mkDefault config.age.secrets.nebula-host-key.path);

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
  };
}
