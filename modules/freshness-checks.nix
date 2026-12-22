# ── Freshness checks + Discord alerting ─────────────────────────────
#
# Catches the failure mode that "did the job exit 0?" alerts miss: an
# artifact that silently stopped being refreshed (e.g. an app's in-built
# backup feature quietly turning off, or a timer getting disabled). The
# restic backup kept "succeeding" every night while backing up a stale
# Immich DB dump for ~5 weeks — because nothing checked the artifact's age.
#
# Two complementary layers:
#   - process: any service can `onFailure = [ "alert-failure@<name>.service" ]`
#   - output:   homelab.freshnessChecks.<name> watches the produced artifact
#
# Each freshness check is one of:
#   - file mode:    newest file matching `glob` under `path` must be < maxAgeHours old
#   - command mode: `checkCommand` exits 0 if fresh, non-zero if stale
# Stale (or a crashed job) → Discord #infra webhook via `homelab-notify`.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.homelab.freshnessChecks;
  hostname = config.networking.hostName;
  webhookEnvPath = config.age.secrets.discord-infra-webhook.path;

  # Shared Discord #infra webhook notifier. Installed on PATH as
  # `homelab-notify` and exposed by store path via `config.homelab.notifyBin`
  # so systemd units do not depend on PATH.
  #
  # Usage:
  #   homelab-notify [--severity error|warn|info] [--env-file <path>] <title> [body]
  homelabNotify = pkgs.writeShellScriptBin "homelab-notify" ''
    set -euo pipefail

    severity="error"
    env_file="${webhookEnvPath}"

    while [ "$#" -gt 0 ]; do
      case "$1" in
        -s|--severity)
          severity="$2"
          shift 2
          ;;
        -e|--env-file)
          env_file="$2"
          shift 2
          ;;
        --)
          shift
          break
          ;;
        -*)
          echo "homelab-notify: unknown option: $1" >&2
          exit 2
          ;;
        *)
          break
          ;;
      esac
    done

    if [ "$#" -lt 1 ]; then
      echo "usage: homelab-notify [--severity error|warn|info] [--env-file <path>] <title> [body]" >&2
      exit 2
    fi

    title="$1"
    shift
    body="''${*:-}"

    if [ -z "''${DISCORD_WEBHOOK_URL:-}" ] && [ -r "$env_file" ]; then
      set -a
      # shellcheck disable=SC1090
      . "$env_file"
      set +a
    fi

    if [ -z "''${DISCORD_WEBHOOK_URL:-}" ]; then
      echo "homelab-notify: DISCORD_WEBHOOK_URL not set (checked $env_file)" >&2
      exit 1
    fi

    case "$severity" in
      error)
        prefix="🚨 "
        color=15158332
        ;;
      warn)
        prefix="⚠️ "
        color=15844367
        ;;
      info)
        prefix="ℹ️ "
        color=3447003
        ;;
      *)
        prefix=""
        color=9807270
        ;;
    esac

    payload="$(${pkgs.jq}/bin/jq -cn \
      --arg title "''${prefix}''${title}" \
      --arg body "$body" \
      --argjson color "$color" \
      '($title | if length > 250 then .[0:247] + "..." else . end) as $t
       | ($body | if length > 3900 then .[0:3897] + "..." else . end) as $b
       | {
           embeds: [
             ({ title: $t, color: $color }
              + (if ($b | length) > 0 then { description: $b } else {} end))
           ]
         }')"

    ${pkgs.curl}/bin/curl -fsS --max-time 15 -X POST \
      -H 'Content-Type: application/json' \
      --data-binary "$payload" \
      "$DISCORD_WEBHOOK_URL" >/dev/null
  '';

  # Enabled Nebula networks on this host with a configured cert path.
  # Auto-registers `homelab.freshnessChecks.nebula-certs` so every host
  # running Nebula (clients, lighthouses, multi-instance hosts like bee)
  # gets daily expiry alerting without per-host boilerplate.
  enabledNebulaNetworks = lib.filterAttrs (
    _: net: net.enable && net.cert != null && toString net.cert != ""
  ) config.services.nebula.networks;

  nebulaCertCheckEntries = lib.concatStringsSep "\n" (
    lib.mapAttrsToList (
      netName: net:
      ''
        check_cert ${lib.escapeShellArg "${netName} host"} ${lib.escapeShellArg (toString net.cert)} 45 min
      ''
      + lib.optionalString (net.ca != null && toString net.ca != "") ''
        check_cert ${lib.escapeShellArg "${netName} ca"} ${lib.escapeShellArg (toString net.ca)} 90 max
      ''
    ) enabledNebulaNetworks
  );

  nebulaCertCheckScript = pkgs.writeShellScript "check-nebula-certs" ''
    set -uo pipefail

    NEBULA_CERT="${pkgs.nebula}/bin/nebula-cert"
    JQ="${pkgs.jq}/bin/jq"
    DATE="${pkgs.coreutils}/bin/date"

    now=$("$DATE" +%s)
    fail=0
    out=""

    append_line() {
      if [ -n "$out" ]; then
        out="$out; $1"
      else
        out="$1"
      fi
    }

    check_cert() {
      local label="$1" path="$2" warn_days="$3" mode="$4"
      if [ ! -r "$path" ]; then
        append_line "ERROR $label ($path): unreadable or missing"
        fail=1
        return
      fi

      local json rows
      if ! json=$("$NEBULA_CERT" print -json -path "$path" 2>/dev/null); then
        append_line "ERROR $label ($path): nebula-cert print failed"
        fail=1
        return
      fi

      if ! rows=$(printf '%s\n' "$json" | "$JQ" -r '(if type == "array" then . else [.] end)[] | [(.details.name // "unknown"), (.details.notAfter // "")] | @tsv' 2>/dev/null); then
        append_line "ERROR $label ($path): failed to parse cert JSON"
        fail=1
        return
      fi

      if [ -z "$rows" ]; then
        append_line "ERROR $label ($path): no certificate entries found"
        fail=1
        return
      fi

      local chosen_name="" chosen_exp="" name not_after exp
      while IFS=$'\t' read -r name not_after; do
        [ -n "$not_after" ] || continue
        if ! exp=$("$DATE" -d "$not_after" +%s 2>/dev/null); then
          append_line "ERROR $label ($path): invalid notAfter '$not_after'"
          fail=1
          return
        fi
        if [ -z "$chosen_exp" ]; then
          chosen_exp="$exp"
          chosen_name="$name"
        elif [ "$mode" = "max" ] && [ "$exp" -gt "$chosen_exp" ]; then
          chosen_exp="$exp"
          chosen_name="$name"
        elif [ "$mode" != "max" ] && [ "$exp" -lt "$chosen_exp" ]; then
          chosen_exp="$exp"
          chosen_name="$name"
        fi
      done <<< "$rows"

      if [ -z "$chosen_exp" ]; then
        append_line "ERROR $label ($path): missing notAfter timestamp"
        fail=1
        return
      fi

      local days exp_date
      days=$(( (chosen_exp - now) / 86400 ))
      exp_date=$("$DATE" -d "@$chosen_exp" +%Y-%m-%d)
      if [ "$chosen_exp" -le "$now" ]; then
        append_line "EXPIRED $label ($chosen_name): expired $exp_date (''${days}d)"
        fail=1
      elif [ "$days" -lt "$warn_days" ]; then
        append_line "EXPIRING $label ($chosen_name): ''${days}d left (expires $exp_date, threshold ''${warn_days}d)"
        fail=1
      else
        append_line "$label ($chosen_name): ''${days}d left (expires $exp_date)"
      fi
    }

    ${nebulaCertCheckEntries}
    printf '%s\n' "$out"
    exit "$fail"
  '';

  # Build the per-check script. Generating one script per check (rather than
  # a shared helper + env vars) avoids systemd Environment= newline issues
  # and lets `checkCommand` be arbitrary multi-line bash.
  mkCheckScript =
    name: c:
    pkgs.writeShellScript "freshness-${name}" ''
      set -o pipefail
      STATUS=OK
      MSG=""
      ${
        if c.checkCommand != null then
          ''
            # command mode: exit 0 = fresh, non-zero = stale.
            #
            # `exec 2>&1` goes first and nothing follows the body. The old
            # form MSG=$(<body> 2>&1) put that 2>&1 on its own line whenever
            # the body ended in a newline (every inline multi-line
            # checkCommand does), and bash read it as a separate null
            # command: the substitution's status was always 0, so stale
            # checks reported OK (root-space printed "OK — / 96% full" on
            # 2026-12-21). checks.<system>.freshness-command-mode-status is
            # the regression test.
            if MSG=$(
              exec 2>&1
              ${c.checkCommand}
            ); then :; else STATUS=STALE; fi
          ''
        else
          ''
            # file mode: age of newest matching file
            newest="$(find '${toString c.path}' -name '${c.glob}' -type f -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1)"
            if [ -z "$newest" ]; then
              MSG="no file matching '${c.glob}' in ${toString c.path}"
              STATUS=STALE
            else
              ts="''${newest%% *}"
              file="''${newest#* }"
              now=$(date +%s)
              ageh=$(( (now - ''${ts%.*}) / 3600 ))
              MSG="newest is ''${ageh}h old: $file"
              [ "''${ageh}" -lt ${toString c.maxAgeHours} ] || STATUS=STALE
            fi
          ''
      }
      echo "${c.description}: $STATUS — $MSG"
      if [ "$STATUS" != "OK" ]; then
        ${homelabNotify}/bin/homelab-notify --severity error \
          "$STATUS — ${name} on ${hostname}" \
          "${c.description}: $MSG" >/dev/null 2>&1 || true
        exit 1
      fi
    '';

  # Grace for the reboot-required check, in days of uptime. A kernel
  # mismatch on its own is not actionable (any weekly nixpkgs bump can
  # change the kernel), and "time since the kernel changed" resets at
  # every bump, so a host that is never rebooted would never alert —
  # gateway ran a September kernel until December 2026. Uptime is the
  # clock: alert once a host has been up this long and is still on a
  # kernel that is no longer the configured one.
  rebootWarnDays = 30;
in
{
  options.homelab = {
    notifyBin = lib.mkOption {
      type = lib.types.str;
      default = "${homelabNotify}/bin/homelab-notify";
      readOnly = true;
      description = "Store path to the homelab-notify Discord webhook helper.";
    };

    freshnessChecks = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            description = lib.mkOption {
              type = lib.types.str;
              description = "Human label used in the Discord alert message.";
            };
            # file mode
            path = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
              description = "Directory to search for the artifact (file mode).";
            };
            glob = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Filename pattern, find -name (file mode).";
            };
            maxAgeHours = lib.mkOption {
              type = lib.types.ints.positive;
              default = 36;
              description = "Max acceptable age of the newest matching file (file mode).";
            };
            # command mode
            checkCommand = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = ''
                Custom check: exit 0 = fresh, non-zero = stale; stdout is used
                as the message (command mode). NOTE: escape bash `''${var}` in
                your Nix string.'';
            };
            environmentFile = lib.mkOption {
              type = lib.types.nullOr lib.types.path;
              default = null;
              description = "Env file for the check command (command mode).";
            };
            extraPath = lib.mkOption {
              type = lib.types.listOf lib.types.package;
              default = [ ];
              description = "Extra packages on PATH for the check command (command mode).";
            };
            # common
            onCalendar = lib.mkOption {
              type = lib.types.str;
              default = "daily";
              description = "systemd OnCalendar for the check.";
            };
          };
        }
      );
      default = { };
      description = "Artifact freshness checks — alert via Discord #infra if stale.";
    };
  };

  config = {
    # Shared Discord #infra webhook secret — readable by root, crussell
    # user services, Forgejo runner jobs on bees, and any system service
    # in the `users` group (e.g. fleet-watch on gateway, gateway-watch on bees).
    age.secrets.discord-infra-webhook = {
      file = ../secrets/discord-infra-webhook.age;
      owner = "crussell";
      group = "users";
      mode = "0440";
    };

    environment.systemPackages = [ homelabNotify ];

    # Auto-register default fleet checks:
    #   - root-space: alert if the root filesystem reaches >=90% usage (catches
    #     runaway logs/caches/builds on gateway's 75 GB VPS, bee, bees, nas, think)
    #   - reboot-required: alert once a host has been up >= rebootWarnDays days
    #     on a kernel that is no longer the configured one
    #   - nebula-certs: alert if any host cert has <45 days remaining, any CA
    #     cert has <90 days remaining, or any configured cert is missing/unreadable
    homelab.freshnessChecks = lib.mkMerge [
      {
        root-space = lib.mkDefault {
          description = "root filesystem free space";
          checkCommand = ''
            p=$(df -P / 2>/dev/null | awk 'NR==2{print $5+0}')
            [ -n "$p" ] || { echo "df / failed"; exit 1; }
            echo "/ ''${p}% full"
            [ "$p" -lt 90 ]
          '';
        };
      }
      {
        reboot-required = lib.mkDefault {
          description = "reboot to activate a pending kernel";
          checkCommand = ''
            # /run/booted-system is the generation the kernel booted from;
            # /run/current-system/kernel is what the next boot would run.
            kver() { basename "$(dirname "$(readlink -f "$1")")"; }
            running="$(kver /run/booted-system/kernel)"
            configured="$(kver /run/current-system/kernel)"
            [ -n "$running" ] && [ -n "$configured" ] || {
              echo "cannot resolve booted/configured kernel symlinks"
              exit 1
            }
            [ "$running" != "$configured" ] || {
              echo "running kernel is the configured one ($(uname -r))"
              exit 0
            }
            # Store dir names look like <hash>-linux-6.18.69: drop the hash
            # and the package prefix for the message.
            configured="''${configured#*-}"
            configured="''${configured#linux-}"
            up_days=$(( ( $(date +%s) - $(awk '/btime/{print $2}' /proc/stat) ) / 86400 ))
            echo "running $(uname -r), configured $configured, up ''${up_days}d (threshold ${toString rebootWarnDays}d)"
            [ "$up_days" -lt ${toString rebootWarnDays} ]
          '';
        };
      }
      (lib.mkIf (enabledNebulaNetworks != { }) {
        nebula-certs = lib.mkDefault {
          description = "Nebula certificate expiry";
          checkCommand = "${nebulaCertCheckScript}";
        };
      })
    ];

    assertions = [
      {
        assertion = lib.all (c: (c.path != null && c.glob != null) != (c.checkCommand != null)) (
          builtins.attrValues cfg
        );
        message = "freshnessChecks: each check must set EITHER {path,glob} (file mode) OR checkCommand (command mode) — not both, not neither.";
      }
    ];

    # ── Reusable failure notifier + freshness check services ───────
    # The alert-failure@ template lets any service do:
    #   onFailure = [ "alert-failure@<name>.service" ];
    systemd.services = {
      "alert-failure@" = {
        description = "Discord alert on service failure (%i)";
        serviceConfig.Type = "oneshot";
        scriptArgs = "%i";
        script = ''
          ${homelabNotify}/bin/homelab-notify --severity error \
            "FAILED — $1 on ${hostname}" \
            "Service '$1' failed on ${hostname}. Inspect: journalctl -u $1" \
            >/dev/null 2>&1 || true
        '';
      };
    }
    // lib.mapAttrs' (
      name: c:
      lib.nameValuePair "freshness-${name}" {
        description = "Freshness check: ${c.description}";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${mkCheckScript name c}";
        }
        // (lib.optionalAttrs (c.environmentFile != null) {
          EnvironmentFile = c.environmentFile;
        });
        path = [
          pkgs.coreutils
          pkgs.findutils
          pkgs.gawk
          pkgs.curl
        ]
        ++ c.extraPath;
      }
    ) cfg;

    systemd.timers = lib.mapAttrs' (
      name: c:
      lib.nameValuePair "freshness-${name}" {
        description = "Freshness check: ${c.description}";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = c.onCalendar;
          Persistent = true;
          RandomizedDelaySec = "30m";
        };
      }
    ) cfg;

    # User-manager mirror of alert-failure@: a user unit's OnFailure=
    # resolves inside the user manager rather than the system manager, so
    # rootless quadlets and user timers use this template.
    systemd.user.services."alert-failure@" = {
      description = "Discord alert on user-service failure (%i)";
      serviceConfig.Type = "oneshot";
      scriptArgs = "%i";
      script = ''
        ${homelabNotify}/bin/homelab-notify --severity error \
          "FAILED — $1 on ${hostname}" \
          "User service '$1' failed on ${hostname}. Inspect: journalctl --user -u $1" \
          >/dev/null 2>&1 || true
      '';
    };
  };
}
