# ── gateway: off-box fleet liveness watch → Discord ──────────────────
#
# Closes the 2026-09-08 gap: bees went dark ~4h with ZERO alerts because
# every alert path lived on the home LAN.
#
# Design:
#   - Watcher runs on gateway — always-up, off-LAN vantage. bees, bee,
#     and nas share home LAN + power, so none of them is an independent
#     failure domain for the others.
#   - Probes bees (10.10.0.6), bee (10.10.0.12), nas (10.10.0.3), and
#     homeassistant (10.10.0.51) over Nebula every 2 min with independent
#     per-host state files (/var/lib/fleet-watch/state-<host>).
#   - 3 consecutive failures (~6 min) → Discord #infra alert via
#     `homelab-notify`; re-alert every 30 min; all-clear on recovery.
#
# Drill (test without touching any host):
#   systemctl start fleet-watch-drill@10.10.0.99.timer   # → alert ~7 min
#   systemctl stop fleet-watch-drill@10.10.0.99.timer
#   systemctl start fleet-watch-drill@10.10.0.6.timer    # → all-clear
#   systemctl stop 'fleet-watch-drill@*' && rm -f /var/lib/fleet-watch/drill*

{ ... }:

let
  fleet = import ../../lib/fleet.nix;
in
{
  imports = [ ../../modules/liveness-watch.nix ];

  services.homelab-liveness-watch = {
    enable = true;
    name = "fleet-watch";
    description = "Fleet liveness probe (bees, bee, nas, homeassistant) with Discord alerting";
    enableDrill = true;
    targets = {
      bees.ping = fleet.hosts.bees.nebula;
      bee.ping = fleet.hosts.bee.nebula;
      nas.ping = fleet.hosts.nas.nebula;
      homeassistant.ping = fleet.hosts.homeassistant.nebula;
    };
  };
}
