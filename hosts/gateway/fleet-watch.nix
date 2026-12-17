# ── gateway: off-box fleet liveness watch → Discord ──────────────────
#
# Closes the 2026-09-08 gap: bees went dark ~4h with ZERO alerts because
# every alert path lived on the home LAN.
#
# Design:
#   - Watcher runs on gateway — always-up, off-LAN vantage. bees, bee,
#     and nas share home LAN + power, so none of them is an independent
#     failure domain for the others.
#   - Probe: ping bees (10.10.0.6), bee (10.10.0.12), nas (10.10.0.3), and
#     homeassistant (10.10.0.51) over Nebula every 2 min with independent
#     per-host state files (/var/lib/bees-watch/state-<host>). Cheap, no creds,
#     no agent on the targets. (Nebula loss also manifests as ping loss from
#     here — still an outage worth paging for.)
#   - Alert path: DIRECT to Discord #infra via webhook — does not depend
#     on bees, bee, nas, or the home LAN. Uses the shared agenix secret
#     `config.age.secrets.discord-infra-webhook` from
#     modules/freshness-checks.nix.
#   - 3 consecutive failures (~6 min) → alert once per host; re-fire
#     every 30 min while still down (no spam); all-clear with downtime
#     duration on recovery.
#   - State in /var/lib/bees-watch so a gateway reboot mid-outage does
#     not re-alert (and recovery still reports).
#
# Drill (test without touching any host): the drill units probe a dead IP
# on the same cadence with a separate state file:
#   systemctl start bees-watch-drill@10.10.0.99.timer   # → alert ~7 min
#   systemctl stop bees-watch-drill@10.10.0.99.timer
#   systemctl start bees-watch-drill@10.10.0.6.timer    # → all-clear
#   systemctl stop 'bees-watch-drill@*' && rm -f /var/lib/bees-watch/drill*

{
  config,
  pkgs,
  ...
}:

let
  fleet = import ../../lib/fleet.nix;

  # Single-host probe: bees-watch-probe <label> <target-ip> <state-file>
  # Exit 0 always (a failed probe is DATA, not a unit failure); journal
  # lines tell the story. All binaries are explicit store paths.
  probeHost = pkgs.writeShellScript "bees-watch-probe" ''
    set -u
    label="$1"
    target="$2"
    state="$3"
    now=$(${pkgs.coreutils}/bin/date +%s)

    fail_count=0   # consecutive failed probes
    first_fail=0   # epoch of first failure in the current streak
    last_alert=0   # epoch of the last Discord alert (0 = never alerted)
    if [ -f "$state" ]; then
      # shellcheck disable=SC1090
      . "$state" || true
    fi

    send() { # $1 = message text
      if ${pkgs.curl}/bin/curl -fsS --max-time 15 -X POST \
          -H 'Content-Type: application/json' \
          --data-binary "$(${pkgs.jq}/bin/jq -cn --arg c "$1" '{content: $c}')" \
          "$DISCORD_WEBHOOK_URL" >/dev/null 2>&1; then
        echo "[$label] sent: $1"
      else
        echo "[$label] WARN: Discord webhook POST failed"
      fi
    }

    save() { # fail_count first_fail last_alert
      umask 027
      printf 'fail_count=%s\nfirst_fail=%s\nlast_alert=%s\n' "$1" "$2" "$3" \
        > "$state.tmp" && ${pkgs.coreutils}/bin/mv "$state.tmp" "$state"
    }

    dur() { # seconds → "1h 23m"
      printf '%dh %02dm' $(( $1 / 3600 )) $(( ($1 % 3600) / 60 ))
    }

    if ${pkgs.iputils}/bin/ping -c 2 -W 2 "$target" >/dev/null 2>&1; then
      if [ "$last_alert" -gt 0 ]; then
        send "✅ bees-watch: $label ($target) is back UP — was unreachable for $(dur $((now - first_fail)))"
        save 0 0 0
      elif [ "$fail_count" -gt 0 ]; then
        echo "[$label] recovered before alerting (streak was $fail_count)"
        save 0 0 0
      else
        echo "[$label] ok: $target reachable"
      fi
      exit 0
    fi

    if [ "$fail_count" -eq 0 ]; then
      first_fail=$now
    fi
    fail_count=$(( fail_count + 1 ))

    if [ "$fail_count" -ge 3 ]; then
      if [ "$last_alert" -eq 0 ]; then
        send "🚨 bees-watch: $label ($target) UNREACHABLE from gateway — 3 consecutive probes failed (~6 min)"
        last_alert=$now
      elif [ $(( now - last_alert )) -ge 1800 ]; then
        send "🚨 bees-watch: $label ($target) still unreachable — down $(dur $((now - first_fail))) (re-alert, next in 30m)"
        last_alert=$now
      else
        echo "[$label] still down (fail streak $fail_count), within 30m re-alert window"
      fi
    else
      echo "[$label] probe FAILED $fail_count/3 at $(${pkgs.coreutils}/bin/date -Is)"
    fi
    save "$fail_count" "$first_fail" "$last_alert"
  '';

  probeAll = pkgs.writeShellScript "bees-watch-probe-all" ''
    set -u
    ${probeHost} bees ${fleet.hosts.bees.nebula} /var/lib/bees-watch/state-bees
    ${probeHost} bee ${fleet.hosts.bee.nebula} /var/lib/bees-watch/state-bee
    ${probeHost} nas ${fleet.hosts.nas.nebula} /var/lib/bees-watch/state-nas
    ${probeHost} homeassistant ${fleet.hosts.homeassistant.nebula} /var/lib/bees-watch/state-homeassistant
  '';
in
{
  users.users.bees-watch = {
    isSystemUser = true;
    group = "bees-watch";
    extraGroups = [ "users" ];
    useDefaultShell = true;
    description = "off-box fleet liveness watcher";
  };
  users.groups.bees-watch = { };

  systemd.services.bees-watch = {
    description = "Fleet liveness probe (bees, bee, nas, homeassistant) with Discord alerting";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    onFailure = [ "alert-failure@bees-watch.service" ];

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${probeAll}";
      User = "bees-watch";
      Group = "bees-watch";
      StateDirectory = "bees-watch";
      StateDirectoryMode = "0750";
      EnvironmentFile = config.age.secrets.discord-infra-webhook.path;
      # Unprivileged ping sockets (no CAP_NET_RAW needed on NixOS).
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
    };
  };

  systemd.timers.bees-watch = {
    description = "Fleet liveness probe (bees, bee, nas, homeassistant) every 2 min";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "2min";
      AccuracySec = "30s";
      Unit = "bees-watch.service";
    };
  };

  # ── Drill template: identical probe, arbitrary target, separate state ──
  systemd.services."bees-watch-drill@" = {
    description = "bees-watch drill: probe %i with isolated state";
    serviceConfig = {
      Type = "oneshot";
      # %i (instance = target IP) expands in ExecStart.
      ExecStart = "${probeHost} drill %i /var/lib/bees-watch/drill";
      User = "bees-watch";
      Group = "bees-watch";
      EnvironmentFile = config.age.secrets.discord-infra-webhook.path;
    };
  };

  systemd.timers."bees-watch-drill@" = {
    description = "bees-watch drill cadence every 2 min";
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "2min";
      AccuracySec = "30s";
      Unit = "bees-watch-drill@%i.service";
    };
  };
}
