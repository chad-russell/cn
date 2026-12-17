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

{
  config,
  pkgs,
  ...
}:

let
  fleet = import ../../lib/fleet.nix;
  gatewayIp = fleet.hosts.gateway.nebula;
  probeUrl = "https://git.crussell.io/api/v1/version";

  probeGateway = pkgs.writeShellScript "gateway-watch-probe" ''
    set -u
    state="/var/lib/gateway-watch/state"
    now=$(${pkgs.coreutils}/bin/date +%s)

    fail_count=0
    first_fail=0
    last_alert=0
    if [ -f "$state" ]; then
      # shellcheck disable=SC1090
      . "$state" || true
    fi

    send() { # $1 = message text
      if ${pkgs.curl}/bin/curl -fsS --max-time 15 -X POST \
          -H 'Content-Type: application/json' \
          --data-binary "$(${pkgs.jq}/bin/jq -cn --arg c "$1" '{content: $c}')" \
          "$DISCORD_WEBHOOK_URL" >/dev/null 2>&1; then
        echo "[gateway] sent: $1"
      else
        echo "[gateway] WARN: Discord webhook POST failed"
      fi
    }

    save() {
      umask 027
      printf 'fail_count=%s\nfirst_fail=%s\nlast_alert=%s\n' "$1" "$2" "$3" \
        > "$state.tmp" && ${pkgs.coreutils}/bin/mv "$state.tmp" "$state"
    }

    dur() {
      printf '%dh %02dm' $(( $1 / 3600 )) $(( ($1 % 3600) / 60 ))
    }

    reason=""
    if ! ${pkgs.iputils}/bin/ping -c 2 -W 2 "${gatewayIp}" >/dev/null 2>&1; then
      reason="Nebula ping ${gatewayIp} failed"
    elif ! ${pkgs.curl}/bin/curl -fsS --connect-timeout 5 --max-time 10 -o /dev/null "${probeUrl}" 2>/dev/null; then
      reason="HTTPS probe ${probeUrl} failed"
    fi

    if [ -z "$reason" ]; then
      if [ "$last_alert" -gt 0 ]; then
        send "✅ gateway-watch: gateway (${gatewayIp} / git.crussell.io) is back UP — was unreachable for $(dur $((now - first_fail)))"
        save 0 0 0
      elif [ "$fail_count" -gt 0 ]; then
        echo "[gateway] recovered before alerting (streak was $fail_count)"
        save 0 0 0
      else
        echo "[gateway] ok: ${gatewayIp} + ${probeUrl} reachable"
      fi
      exit 0
    fi

    if [ "$fail_count" -eq 0 ]; then
      first_fail=$now
    fi
    fail_count=$(( fail_count + 1 ))

    if [ "$fail_count" -ge 3 ]; then
      if [ "$last_alert" -eq 0 ]; then
        send "🚨 gateway-watch: gateway UNREACHABLE from bees ($reason) — 3 consecutive probes failed (~6 min)"
        last_alert=$now
      elif [ $(( now - last_alert )) -ge 1800 ]; then
        send "🚨 gateway-watch: gateway still unreachable ($reason) — down $(dur $((now - first_fail))) (re-alert, next in 30m)"
        last_alert=$now
      else
        echo "[gateway] still down ($reason, fail streak $fail_count), within 30m re-alert window"
      fi
    else
      echo "[gateway] probe FAILED $fail_count/3 ($reason) at $(${pkgs.coreutils}/bin/date -Is)"
    fi
    save "$fail_count" "$first_fail" "$last_alert"
  '';
in
{
  users.users.gateway-watch = {
    isSystemUser = true;
    group = "gateway-watch";
    extraGroups = [ "users" ];
    useDefaultShell = true;
    description = "reverse liveness watcher for Hetzner gateway";
  };
  users.groups.gateway-watch = { };

  systemd.services.gateway-watch = {
    description = "Gateway liveness probe (Nebula + HTTPS) with Discord alerting";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    onFailure = [ "alert-failure@gateway-watch.service" ];

    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${probeGateway}";
      User = "gateway-watch";
      Group = "gateway-watch";
      StateDirectory = "gateway-watch";
      StateDirectoryMode = "0750";
      EnvironmentFile = config.age.secrets.discord-infra-webhook.path;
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

  systemd.timers.gateway-watch = {
    description = "Gateway liveness probe every 2 min";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "2min";
      AccuracySec = "30s";
      Unit = "gateway-watch.service";
    };
  };
}
