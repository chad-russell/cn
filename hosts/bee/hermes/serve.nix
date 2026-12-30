{
  config,
  lib,
  pkgs,
  ...
}:
let
  fleet = import ../../../lib/fleet.nix;
in
{
  # ── hermes-serve: HTTP/JSON-RPC API for remote clients over Nebula ────
  # `hermes-agent.service` in ../hermes.nix runs `hermes gateway` — the messaging
  # platform adapters (Discord) that make OUTBOUND connections and accept
  # no inbound API. This is the complementary `hermes serve` backend: the
  # JSON-RPC/WebSocket surface the desktop app and mobile clients attach to.
  # Bound to the Nebula IP only (10.10.0.12:9119) → reachable from the
  # overlay but never on the LAN or public internet.
  #
  # The June 2026 Hermes hardening removed `--insecure`: a non-loopback bind
  # ALWAYS engages the auth gate. We configure the bundled `basic`
  # dashboard-auth plugin (plugins/dashboard_auth/basic in the Hermes venv)
  # by setting HERMES_DASHBOARD_BASIC_AUTH_{USERNAME,PASSWORD,SECRET} in
  # secrets/hermes-bee-env-glen.age. Sessions are HMAC-signed opaque tokens
  # the provider mints and verifies itself — no IDP, no database. The Android
  # client authenticates via POST /auth/password-login. The SECRET must be
  # stable across restarts or all sessions are invalidated on every redeploy.
  #
  # Since v1.0 this process does not run chat turns: it relays each client
  # WebSocket to the gateway (dashboard.sessions = "gateway", the default),
  # so chats started here run in `hermes-agent.service` and outlive this
  # unit. That relay reaches the gateway through HERMES_HOME's control
  # socket, which is why it needs the non-group-writable mode declared
  # in state.nix; while that was 2770, /api/status reported
  # `session_relay.state = "unavailable"` and every client socket was
  # closed with 4513. Check that field first when a remote client connects
  # over HTTP but drops on the WebSocket.
  systemd.services.hermes-serve = {
    description = "Hermes Serve API (Nebula ${fleet.hosts.bee.nebula}:9119)";
    wantedBy = [ "multi-user.target" ];
    # Widen the start-limit window so RestartSec=5 crash loops can reach
    # "failed" and trigger alert-failure@ (see hosts/bees/beszel.nix).
    startLimitIntervalSec = 60;
    onFailure = [ "alert-failure@hermes-serve.service" ];
    after = [
      "network-online.target"
      "hermes-agent.service"
    ];
    wants = [ "network-online.target" ];
    environment = {
      HERMES_HOME = "/var/lib/hermes/.hermes";
      HOME = "/home/crussell";
      # 2026-09-05: user-session env for systemd-run --user --scope — see
      # the identical fix on hermes-agent in ../hermes.nix (cron/background dispatch).
      XDG_RUNTIME_DIR = "/run/user/1000";
      DBUS_SESSION_BUS_ADDRESS = "unix:path=/run/user/1000/bus";
      # Hermes resolves its terminal-tool shell with `which bash`, falling
      # back to $SHELL (zsh here) when bash is absent from PATH. systemd's
      # default unit PATH has no bash (and NixOS has no /bin/bash), so every
      # desktop-session terminal command silently ran under zsh — off-spec
      # for Hermes' bash-engineered wrapper (zsh EQUALS-expansion turns
      # `echo ===` into "== not found" and aborts the rest of the command;
      # unmatched globs error instead of passing through). The upstream
      # hermes-agent module's gateway unit already carries bashInteractive
      # in PATH; this unit is hand-rolled and was missing it. mkForce because
      # NixOS's systemd module defines a default PATH for every unit.
      #
      # SHELL: hermes' PTY/background spawn path (_find_shell) prefers
      # $SHELL over bash by design, so without this, interactive PTY
      # commands would still run under zsh while foreground ones ran bash.
      # Pointing SHELL at the same bash makes both lanes bash-native —
      # this only affects hermes-serve's subprocesses, never a login shell.
      PATH = lib.mkForce "/run/wrappers/bin:${pkgs.bashInteractive}/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin";
      SHELL = "${pkgs.bashInteractive}/bin/bash";
    };
    serviceConfig = {
      Type = "simple";
      User = "crussell";
      # 2026-09-07: primary group = passwd group (users), hermes supplementary
      # — same rootless-podman/newuidmap fix as hermes-agent in ../hermes.nix (shadow
      # 4.19 rejects targets whose primary gid ≠ pw_gid; serve children hit
      # it identically). Sharing via setgid dirs + supplementary group.
      Group = "users";
      SupplementaryGroups = [ "hermes" ];
      ExecStart = "/run/current-system/sw/bin/hermes serve --host ${fleet.hosts.bee.nebula} --port 9119";
      EnvironmentFile = [ config.age.secrets.hermes-bee-env-glen.path ];
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
}
