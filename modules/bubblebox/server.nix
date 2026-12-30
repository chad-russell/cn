# User manager: link the deployed profile, apply it and check drift daily.
{
  lib,
  pkgs,
  bubblebox,
  shared,
  ...
}:
let
  inherit (shared)
    linkServerProfileSnippet
    serverProfileDir
    repointScript
    mkCheckScript
    ;

  serverApplyScript = pkgs.writeShellScript "server-bubblebox-apply" ''
    set -euo pipefail

    ${linkServerProfileSnippet}

    BB="${bubblebox}/bin/bubblebox"
    CACHE="https://bubblebox.internal.crussell.io"
    LOCK_SRC="${serverProfileDir}/profile.lock"
    LOCK_DST="$cfg_dir/profile.lock"

    read_lock_id() {
      [ -r "$1" ] || return 0
      python3 -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb")).get("id", ""))' "$1" 2>/dev/null || true
    }

    want_id="$(read_lock_id "$LOCK_SRC")"
    have_id="$(read_lock_id "$LOCK_DST")"

    if [ "$have_id" != "$want_id" ]; then
      # Wait briefly for the signed bees cache (e.g. if Caddy restarted during
      # the same NixOS switch).
      reachable=false
      for _ in 1 2 3 4 5; do
        if curl -fsS --max-time 10 -o /dev/null "''${CACHE}/index/rg"; then
          reachable=true
          break
        fi
        sleep 3
      done
      if [ "$reachable" != true ]; then
        echo "server-bubblebox-apply: cache ''${CACHE} unreachable; cannot realize generation ''${want_id:0:12}" >&2
        exit 1
      fi
    fi

    # Drop the legacy 0-byte ~/.zshrc placeholder left by the old
    # systemd-tmpfiles rule so bubblebox links ~/.zshrc cleanly without leaving
    # a 0-byte ~/.zshrc.bak.* clutter file (non-empty user files are preserved
    # and backed up by bubblebox apply as usual).
    if [ ! -L "$HOME/.zshrc" ] && [ -f "$HOME/.zshrc" ] && [ ! -s "$HOME/.zshrc" ]; then
      rm -f "$HOME/.zshrc"
    fi

    # Realize the committed profile + lock from the Nix store (bubblebox >= 0.5.0
    # reads the committed mirror lock directly, diffs removals against the local
    # lock, pulls missing digests from the signed bees cache, syncs [[files]]
    # and [[units]], and heals missing wrappers convergently).
    "$BB" apply

    # Also re-point any existing ~/.local/bin wrappers baked to an older
    # /nix/store/.../bubblebox engine path.
    "${repointScript}"
  '';

  serverCheckScript = mkCheckScript {
    name = "server-bubblebox-check";
    preSnippet = linkServerProfileSnippet;
    profilePath = "$profile_dst";
    stateDirDefault = "$HOME/.local/state/server-bubblebox-check";
    driftSource = "deployed hosts/server-bubblebox (profile.toml + lock)";
    driftFix = "systemctl --user start server-bubblebox-apply.service";
    upgradeHint = "bubblebox source update personal && bubblebox --profile ~/Code/cn/hosts/server-bubblebox/profile.toml apply --refresh, then commit hosts/server-bubblebox/profile.lock";
  };
in
{
  # Keep crussell's user manager alive so automatic apply and daily
  # drift/update timers run without an interactive SSH session.
  users.users.crussell.linger = true;

  # Realize the NixOS-bundled hosts/server-bubblebox/ profile + lock on
  # boot/login and immediately (non-blocking) after `nixos-rebuild switch`.
  # restartIfChanged = false prevents switch-to-configuration from
  # SIGTERMing the oneshot that the activation script just started (which
  # otherwise triggers a false-alarm alert-failure@ Discord ping before
  # the restarted run immediately succeeds).
  systemd.user.services.server-bubblebox-apply = {
    description = "Apply deployed hosts/server-bubblebox profile and lock";
    wantedBy = [ "default.target" ];
    after = [ "network-online.target" ];
    restartIfChanged = false;
    onFailure = [ "alert-failure@server-bubblebox-apply.service" ];
    unitConfig = {
      ConditionUser = "crussell";
      StartLimitBurst = 3;
      StartLimitIntervalSec = "5m";
    };
    environment.PATH = shared.applyPath [
      pkgs.jq
      pkgs.podman
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${serverApplyScript}";
      Restart = "on-failure";
      RestartSec = "30s";
    };
  };

  # Kick the user unit non-blockingly on every NixOS switch once /etc
  # (including /etc/systemd/user/server-bubblebox-apply.service) is live.
  # Non-blocking so switch-to-configuration never stalls if bees's Caddy
  # is restarting concurrently.
  system.activationScripts.server-bubblebox-apply = lib.stringAfter [ "users" "etc" ] ''
    if id -u crussell >/dev/null 2>&1; then
      uid="$(id -u crussell)"
      if [ -S "/run/user/$uid/bus" ]; then
        ${pkgs.util-linux}/bin/runuser -u crussell -- env \
          HOME=/home/crussell \
          XDG_RUNTIME_DIR="/run/user/$uid" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
          ${pkgs.systemd}/bin/systemctl --user daemon-reload || true
        ${pkgs.util-linux}/bin/runuser -u crussell -- env \
          HOME=/home/crussell \
          XDG_RUNTIME_DIR="/run/user/$uid" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
          ${pkgs.systemd}/bin/systemctl --user start --no-block server-bubblebox-apply.service || true
      fi
    fi
  '';

  systemd.user.services.server-bubblebox-check = {
    description = "server-bubblebox drift + update check (read-only plan) with Discord alert";
    after = [
      "network-online.target"
      "server-bubblebox-apply.service"
    ];
    # user-manager alert-failure@ template from modules/freshness-checks.nix
    onFailure = [ "alert-failure@server-bubblebox-check.service" ];
    unitConfig.ConditionUser = "crussell";
    environment.PATH = shared.checkPath;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${serverCheckScript}";
    };
  };

  systemd.user.timers.server-bubblebox-check = {
    description = "Daily server-bubblebox drift + update check";
    wantedBy = [ "timers.target" ];
    unitConfig.ConditionUser = "crussell";
    timerConfig = shared.dailyTimer;
  };
}
