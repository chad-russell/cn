# ── bee: tastyquant (trades.internal.crussell.io) ───────────────────
#
# Single-container portfolio analytics, review queue & executor serving
# https://trades.internal.crussell.io via bees Caddy → 10.10.0.12:3320.
# The rootless Podman quadlet lives in hosts/bee/bubblebox/quadlets/tastyquant.container
# (managed declaratively by hosts/bee/bubblebox/profile.toml).
#
# State lives in ~/tastyquant-data (SQLite WAL: daily_snapshots, proposals,
# immutable audit_log, trade_journal, kill_switch).
#
# Credentials (agenix, never in the tastyquant repo):
#   secrets/tastyquant-env.age → read-only .env + trade-enabled .env.production
#   (MARKETDATA_APP_KEY stripped).
#   TQ_AGENT_TOKEN is generated once into ~/tastyquant-data/env/agent.env
#   and mirrored to ~/.config/tastyquant/cli.env (0600) for Paseo agents.

{
  config,
  pkgs,
  ...
}:

{
  age.secrets.tastyquant-env = {
    file = ../../secrets/tastyquant-env.age;
    mode = "0400";
    owner = "crussell";
    group = "users";
  };

  systemd.services.tastyquant-env-deploy = {
    description = "tastyquant env & agent token materialization";
    after = [ "age-secret-tastyquant-env.service" ];
    wants = [ "age-secret-tastyquant-env.service" ];
    wantedBy = [ "multi-user.target" ];
    onFailure = [ "alert-failure@tastyquant-env-deploy.service" ];
    path = [
      pkgs.gawk
      pkgs.openssl
      pkgs.systemd
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -eu
      awk_extract() { # $1=marker $2=dest
        awk -v m="$1" '
          $0 == "#--- " m " ---" { insec = 1; next }
          /^#--- / { insec = 0; next }
          insec && /^[A-Z]/ && $0 !~ /^MARKETDATA_APP_KEY=/ { print }
        ' ${config.age.secrets.tastyquant-env.path} > "$2.tmp"
        chown crussell:users "$2.tmp"
        chmod 0600 "$2.tmp"
        mv -f "$2.tmp" "$2"
      }

      data_dir=/home/crussell/tastyquant-data
      legacy_dir=/home/crussell/tastyquant-v3-data
      # One-time safe rename of ~/tastyquant-v3-data -> ~/tastyquant-data:
      # stop the container first so SQLite WAL closes cleanly before moving;
      # server-bubblebox-apply starts tastyquant.service on the new quadlet.
      if [ -d "$legacy_dir" ] && [ ! -e "$data_dir" ]; then
        systemctl --machine=crussell@.host --user stop tastyquant.service >/dev/null 2>&1 || true
        mv "$legacy_dir" "$data_dir"
      fi

      env_dir="$data_dir/env"
      mkdir -p "$env_dir"
      chown crussell:users "$data_dir" "$env_dir"
      chmod 0750 "$data_dir"
      chmod 0700 "$env_dir"

      awk_extract .env "$env_dir/.env"
      awk_extract .env.production "$env_dir/.env.production"

      # Persistent random agent bearer token (read + propose ONLY; never grants execution)
      agent_env="$env_dir/agent.env"
      if [ ! -s "$agent_env" ]; then
        tok="$(openssl rand -hex 32)"
        printf 'TQ_AGENT_TOKEN=%s\n' "$tok" > "$agent_env.tmp"
        chown crussell:users "$agent_env.tmp"
        chmod 0600 "$agent_env.tmp"
        mv -f "$agent_env.tmp" "$agent_env"
      fi

      # Sync ~/.config/tastyquant/cli.env so Paseo agents can call `trades` with zero secrets in prompts
      tok="$(sed -n 's/^TQ_AGENT_TOKEN=//p' "$agent_env")"
      cli_dir=/home/crussell/.config/tastyquant
      mkdir -p "$cli_dir"
      chown crussell:users "$cli_dir"
      chmod 0700 "$cli_dir"
      printf 'TRADES_API_URL=https://trades.internal.crussell.io\nTRADES_AGENT_TOKEN=%s\n' "$tok" > "$cli_dir/cli.env.tmp"
      chown crussell:users "$cli_dir/cli.env.tmp"
      chmod 0600 "$cli_dir/cli.env.tmp"
      mv -f "$cli_dir/cli.env.tmp" "$cli_dir/cli.env"
    '';
  };
}
