# ── bee: tastyquant v3 (trades.internal.crussell.io) ────────────────
#
# Replaces the 4-container tastyquant v2 stack (tq-desk, tq-site, tq-market,
# tq-gateway) and its 3 weekday timers (scan/capture/sweep) with a single
# rootless Podman quadlet serving both the Warm Charcoal & Bone Web UI and
# the Agent read/propose API on 10.10.0.12:3320 → https://trades.internal.crussell.io.
#
# State lives in ~/tastyquant-v3-data (SQLite WAL: daily_snapshots, proposals,
# immutable audit_log, trade_journal, kill_switch). Historical v2 data remains
# archived read-only in ~/tastyquant-data.
#
# Credentials (agenix, never in the tastyquant repo):
#   secrets/tastyquant-env.age → read-only .env + trade-enabled .env.production
#   (MARKETDATA_APP_KEY stripped; .env.desk / Z.AI chat key retired).
#   TQ_AGENT_TOKEN is generated once into ~/tastyquant-v3-data/env/agent.env
#   and mirrored to ~/.config/tastyquant/cli.env (0600) for Paseo agents.

{
  config,
  lib,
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
    description = "tastyquant v3 env & agent token materialization";
    after = [ "age-secret-tastyquant-env.service" ];
    wants = [ "age-secret-tastyquant-env.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [
      pkgs.gawk
      pkgs.openssl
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

      env_dir=/home/crussell/tastyquant-v3-data/env
      mkdir -p "$env_dir"
      chown crussell:users /home/crussell/tastyquant-v3-data "$env_dir"
      chmod 0750 /home/crussell/tastyquant-v3-data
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

  environment.etc."tastyquant-quadlets/tastyquant.container" = {
    source = ./tastyquant-quadlets/tastyquant.container;
    mode = "0644";
  };

  system.activationScripts.tastyquant-quadlets = lib.stringAfter [ "users" ] ''
    dest=/home/crussell/.config/containers/systemd
    mkdir -p "$dest"
    ln -sfn /etc/tastyquant-quadlets/tastyquant.container "$dest/tastyquant.container"
    chown -h crussell:users "$dest/tastyquant.container"

    # Retire the 4 v2 quadlet symlinks & containers cleanly
    rm -f "$dest"/tastyquant-{desk,market,gateway,site}.container
    runuser -l crussell -- env XDG_RUNTIME_DIR=/run/user/1000 podman rm -f \
      tq-desk tq-market tq-gateway tq-site >/dev/null 2>&1 || true

    # Ensure env files exist before starting the v3 container
    ${pkgs.systemd}/bin/systemctl start tastyquant-env-deploy.service >/dev/null 2>&1 || true

    ${pkgs.systemd}/bin/systemctl --machine=crussell@.host --user stop \
      tastyquant-desk.service tastyquant-market.service \
      tastyquant-gateway.service tastyquant-site.service \
      tastyquant-scan.timer tastyquant-capture.timer tastyquant-sweep.timer >/dev/null 2>&1 || true

    ${pkgs.systemd}/bin/systemctl --machine=crussell@.host --user daemon-reload || true
    ${pkgs.systemd}/bin/systemctl --machine=crussell@.host --user restart tastyquant.service >/dev/null 2>&1 || true
  '';
}
