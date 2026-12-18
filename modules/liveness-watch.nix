# ── Shared Liveness Watch Module → Discord #infra ────────────────────
#
# Runs periodic ICMP ping and/or HTTP(S) probes on a systemd timer with
# per-target persistent state, 3-strike alerting, 30-minute re-alerting,
# and recovery notifications with downtime duration via `homelab-notify`.
#
# A failed probe is DATA, not a unit failure: the probe script always exits 0
# so systemd only fires `alert-failure@<name>.service` if the watcher itself
# crashes or misbehaves.
#
# Used by:
#   - hosts/gateway/fleet-watch.nix  (off-box probe of home-LAN hosts)
#   - hosts/bees/gateway-watch.nix   (reverse probe of Hetzner gateway)

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.homelab-liveness-watch;
  hostname = config.networking.hostName;
  notifyBin = config.homelab.notifyBin;

  # Single-target probe: <script> <target-name> <label> <ping-ip-or-empty> <http-url-or-empty> <state-file>
  probeTarget = pkgs.writeShellScript "${cfg.name}-probe" ''
    set -u
    target_name="$1"
    label="$2"
    ping_ip="$3"
    http_url="$4"
    state="$5"
    now=$(${pkgs.coreutils}/bin/date +%s)

    fail_count=0   # consecutive failed probes
    first_fail=0   # epoch of first failure in the current streak
    last_alert=0   # epoch of the last Discord alert (0 = never alerted)
    if [ -f "$state" ]; then
      # shellcheck disable=SC1090
      . "$state" || true
    fi

    send() { # $1 = severity, $2 = title, $3 = body
      if ${notifyBin} --severity "$1" "$2" "$3" >/dev/null 2>&1; then
        echo "[$target_name] sent ($1): $2 — $3"
      else
        echo "[$target_name] WARN: Discord notification failed ($2)"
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

    reason=""
    if [ -n "$ping_ip" ] && ! ${pkgs.iputils}/bin/ping -c 2 -W 2 "$ping_ip" >/dev/null 2>&1; then
      reason="Nebula ping $ping_ip failed"
    elif [ -n "$http_url" ] && ! ${pkgs.curl}/bin/curl -fsS --connect-timeout 5 --max-time 10 -o /dev/null "$http_url" 2>/dev/null; then
      reason="HTTP probe $http_url failed"
    fi

    if [ -z "$reason" ]; then
      if [ "$last_alert" -gt 0 ]; then
        send info \
          "${cfg.name}: $label is back UP" \
          "Was unreachable from ${hostname} for $(dur $((now - first_fail)))."
        save 0 0 0
      elif [ "$fail_count" -gt 0 ]; then
        echo "[$target_name] recovered before alerting (streak was $fail_count)"
        save 0 0 0
      else
        echo "[$target_name] ok: $label reachable"
      fi
      exit 0
    fi

    if [ "$fail_count" -eq 0 ]; then
      first_fail=$now
    fi
    fail_count=$(( fail_count + 1 ))

    if [ "$fail_count" -ge ${toString cfg.failThreshold} ]; then
      if [ "$last_alert" -eq 0 ]; then
        send error \
          "${cfg.name}: $label UNREACHABLE from ${hostname}" \
          "$reason — ${toString cfg.failThreshold} consecutive probes failed."
        last_alert=$now
      elif [ $(( now - last_alert )) -ge ${toString cfg.realertIntervalSec} ]; then
        send error \
          "${cfg.name}: $label still unreachable from ${hostname}" \
          "$reason — down $(dur $((now - first_fail))) (re-alert, next in $(( ${toString cfg.realertIntervalSec} / 60 ))m)."
        last_alert=$now
      else
        echo "[$target_name] still down ($reason, fail streak $fail_count), within re-alert window"
      fi
    else
      echo "[$target_name] probe FAILED $fail_count/${toString cfg.failThreshold} ($reason) at $(${pkgs.coreutils}/bin/date -Is)"
    fi
    save "$fail_count" "$first_fail" "$last_alert"
  '';

  defaultLabel =
    targetName: t:
    if t.label != null then
      t.label
    else if t.ping != null && t.httpUrl != null then
      "${targetName} (${t.ping} / ${t.httpUrl})"
    else if t.ping != null then
      "${targetName} (${t.ping})"
    else
      "${targetName} (${t.httpUrl})";

  probeAll = pkgs.writeShellScript "${cfg.name}-probe-all" (
    "set -u\n"
    + lib.concatStringsSep "\n" (
      lib.mapAttrsToList (
        targetName: t:
        "${probeTarget} ${lib.escapeShellArg targetName} ${lib.escapeShellArg (defaultLabel targetName t)} ${
          lib.escapeShellArg (if t.ping != null then t.ping else "")
        } ${
          lib.escapeShellArg (if t.httpUrl != null then t.httpUrl else "")
        } ${lib.escapeShellArg "/var/lib/${cfg.name}/state-${targetName}"}"
      ) cfg.targets
    )
  );
in
{
  imports = [ ./freshness-checks.nix ];

  options.services.homelab-liveness-watch = {
    enable = lib.mkEnableOption "periodic liveness probe with Discord #infra alerting";

    name = lib.mkOption {
      type = lib.types.str;
      default = "liveness-watch";
      description = "Systemd unit, system user, StateDirectory, and alert prefix name.";
    };

    description = lib.mkOption {
      type = lib.types.str;
      default = "Liveness probe with Discord alerting";
      description = "Human description for the systemd service and timer.";
    };

    interval = lib.mkOption {
      type = lib.types.str;
      default = "2min";
      description = "Probe cadence (OnBootSec / OnUnitActiveSec).";
    };

    failThreshold = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3;
      description = "Consecutive failed probes required before sending an alert.";
    };

    realertIntervalSec = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1800;
      description = "Seconds between repeat alerts while a target remains unreachable.";
    };

    enableDrill = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Install <name>-drill@.{service,timer} units for probing arbitrary test IPs with isolated state.";
    };

    targets = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            ping = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "IP address or hostname to ICMP ping.";
            };
            httpUrl = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "HTTP(S) URL that must return 2xx/3xx via curl -fsS.";
            };
            label = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Optional display label for alerts and logs.";
            };
          };
        }
      );
      default = { };
      description = "Named targets to probe on each timer tick.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.targets != { };
        message = "homelab-liveness-watch: at least one target must be configured";
      }
      {
        assertion = lib.all (t: t.ping != null || t.httpUrl != null) (builtins.attrValues cfg.targets);
        message = "homelab-liveness-watch: every target must set ping, httpUrl, or both";
      }
    ];

    users.users.${cfg.name} = {
      isSystemUser = true;
      group = cfg.name;
      extraGroups = [ "users" ];
      useDefaultShell = true;
      description = cfg.description;
    };
    users.groups.${cfg.name} = { };

    systemd.services = {
      ${cfg.name} = {
        description = cfg.description;
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        onFailure = [ "alert-failure@${cfg.name}.service" ];

        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${probeAll}";
          User = cfg.name;
          Group = cfg.name;
          StateDirectory = cfg.name;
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
    }
    // lib.optionalAttrs cfg.enableDrill {
      "${cfg.name}-drill@" = {
        description = "${cfg.name} drill: probe %i with isolated state";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${probeTarget} drill %i %i '' /var/lib/${cfg.name}/drill";
          User = cfg.name;
          Group = cfg.name;
          StateDirectory = cfg.name;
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
    };

    systemd.timers = {
      ${cfg.name} = {
        description = "${cfg.description} (every ${cfg.interval})";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = cfg.interval;
          OnUnitActiveSec = cfg.interval;
          AccuracySec = "30s";
          Unit = "${cfg.name}.service";
        };
      };
    }
    // lib.optionalAttrs cfg.enableDrill {
      "${cfg.name}-drill@" = {
        description = "${cfg.name} drill cadence (every ${cfg.interval})";
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = cfg.interval;
          AccuracySec = "30s";
          Unit = "${cfg.name}-drill@%i.service";
        };
      };
    };
  };
}
