# ── port-previews: per-worktree preview stacks ────────────────────────
#
# Runs the `port-previews` CLI (https://git.crussell.io/chad/port-previews)
# from a LOCAL CHECKOUT instead of a Nix package. The tool still changes a lot,
# and packaging it would mean an npmDepsHash bump plus a cn PR and deploy for
# every change. Package it properly once it settles; until then:
#
#   * `port-previews` on the system PATH is a thin wrapper that runs the
#     checkout's dist/cli.js with a pinned Node, and rebuilds first when the
#     source is newer than dist/ (so `git pull` or a branch switch just works).
#   * `port-previews-serve.service` runs the shared proxy (`serve`) for the
#     preview user. With a domain set it listens on 127.0.0.1:13390 only, for
#     the host's Caddy to reverse-proxy (see hosts/bees/caddy/routes/preview/).
#
# Keep the checkout on a stable branch (main) and do development in a
# `git worktree` of it, so a half-finished branch never breaks live previews.
#
# One-time setup, as the preview user:
#   git clone https://git.crussell.io/chad/port-previews ~/Code/port-previews
#   install -d -m 700 ~/.config/port-previews
#   # credentials for the HTTPS ingress's Basic auth (never commit these):
#   umask 077; printf 'PORT_PREVIEWS_AUTH_USER=preview\nPORT_PREVIEWS_AUTH_PASSWORD=%s\n' \
#     "$(openssl rand -hex 16)" > ~/.config/port-previews/env
#   sudo systemctl restart port-previews-serve
{ config, lib, pkgs, ... }:

let
  cfg = config.services.port-previews;
  node = pkgs.nodejs_22;

  port-previews = pkgs.writeShellScriptBin "port-previews" ''
    set -euo pipefail

    checkout=${lib.escapeShellArg cfg.checkout}
    cli="$checkout/dist/cli.js"
    env_file=${lib.escapeShellArg cfg.envFile}

    # Non-secret default for the ingress domain; an explicit value wins.
    export PORT_PREVIEWS_DOMAIN="''${PORT_PREVIEWS_DOMAIN:-${cfg.domain}}"

    # Ingress credentials (and any other PORT_PREVIEWS_* setting) live in a
    # 0600 file outside git, so the daemon and every shell that runs `up` agree
    # without each agent session having to export the password.
    if [ -r "$env_file" ]; then
      set -a
      # shellcheck disable=SC1090
      . "$env_file"
      set +a
    fi

    if [ ! -f "$checkout/package.json" ]; then
      echo "port-previews: no checkout at $checkout — see modules/port-previews.nix" >&2
      exit 1
    fi

    stale() {
      [ ! -f "$cli" ] || [ ! -d "$checkout/node_modules" ] ||
        [ -n "$(${pkgs.findutils}/bin/find "$checkout/src" "$checkout/package.json" \
          "$checkout/package-lock.json" -newer "$cli" -print -quit 2>/dev/null)" ]
    }

    if stale; then
      lock="''${XDG_STATE_HOME:-$HOME/.local/state}/port-previews-build.lock"
      mkdir -p "$(dirname "$lock")"
      (
        # One build at a time: several worktrees may run `up` together.
        ${pkgs.util-linux}/bin/flock 9
        if stale; then
          echo "port-previews: building $checkout ..." >&2
          cd "$checkout"
          # Node is on PATH for the build only. The CLI itself is run without
          # touching PATH, so preview dev servers keep the caller's toolchain.
          export PATH=${node}/bin:$PATH
          [ -d node_modules ] || npm ci --no-audit --no-fund >&2
          npm run build >&2
        fi
      ) 9>"$lock"
    fi

    exec ${node}/bin/node "$cli" "$@"
  '';
in {
  options.services.port-previews = {
    enable = lib.mkEnableOption "the port-previews CLI and its shared proxy";

    user = lib.mkOption {
      type = lib.types.str;
      default = "crussell";
      description =
        "User that owns the checkout and the preview state, and runs rootless podman.";
    };

    checkout = lib.mkOption {
      type = lib.types.str;
      default = "/home/crussell/Code/port-previews";
      description = "Local checkout of port-previews that the wrapper runs.";
    };

    domain = lib.mkOption {
      type = lib.types.str;
      example = "preview.internal.crussell.io";
      description = ''
        Suffix under which previews get HTTPS names (pp-app-*.<domain>). A
        wildcard cert for it must already exist on the TLS proxy in front.
      '';
    };

    envFile = lib.mkOption {
      type = lib.types.str;
      default = "/home/crussell/.config/port-previews/env";
      description =
        "Optional 0600 shell-style KEY=value file with the ingress credentials.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ port-previews ];

    systemd.services.port-previews-serve = {
      description = "port-previews shared preview proxy";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      onFailure = [ "ntfy-failure@port-previews-serve.service" ];
      # `serve` refuses to run with a domain but no credentials, so until the
      # checkout and the env file both exist (see the setup notes at the top)
      # stay inactive instead of crash-looping after a deploy.
      unitConfig.ConditionPathExists =
        [ "${cfg.checkout}/package.json" cfg.envFile ];
      serviceConfig = {
        User = cfg.user;
        ExecStart = "${port-previews}/bin/port-previews serve";
        Restart = "on-failure";
        RestartSec = 5;
        # A first start may need `npm ci` and a build before it listens.
        TimeoutStartSec = "10min";
      };
    };
  };
}
