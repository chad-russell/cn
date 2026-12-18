# ── bees: reverse liveness watch for gateway (Hetzner VPS) → Discord ──
#
# Complements hosts/gateway/fleet-watch.nix (which watches home-LAN hosts from
# gateway): if the Hetzner VPS itself goes down or stops serving public ingress,
# gateway cannot alert for itself.
#
# Failure-domain property:
#   - Home WAN down: bees can't reach gateway OR Discord → silent (gateway's
#     fleet-watch alerts for the home outage instead; zero false positives).
#   - gateway down while home WAN is up: bees alerts Discord #infra after 3
#     consecutive failures (~6 min), re-alerts every 30 min, and posts an
#     all-clear with downtime duration on recovery.
#
# Probes both the Nebula overlay (ping 10.10.0.2) and public ingress HTTPS
# (https://git.crussell.io/api/v1/version) so either a VPS/Nebula outage or a
# broken public Caddy/Forgejo stack trips the alert.

{ ... }:

let
  fleet = import ../../lib/fleet.nix;
in
{
  imports = [ ../../modules/liveness-watch.nix ];

  services.homelab-liveness-watch = {
    enable = true;
    name = "gateway-watch";
    description = "Gateway liveness probe (Nebula + HTTPS) with Discord alerting";
    targets.gateway = {
      ping = fleet.hosts.gateway.nebula;
      httpUrl = "https://git.crussell.io/api/v1/version";
      label = "gateway (${fleet.hosts.gateway.nebula} / git.crussell.io)";
    };
  };
}
