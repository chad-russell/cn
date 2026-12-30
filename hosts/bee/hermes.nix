# ── Hermes Agent (gateway + serve API on bee) ───────────────────────
#
# Pinned to v1.0.0 ("The Olympus Release") in flake.nix.
# Delivery platform: Discord (#general + DMs) via `hermes-agent.service`.
# Remote client API: `hermes-serve.service` on Nebula 10.10.0.12:9119.
# Shared state dir: /var/lib/hermes/.hermes (2750 crussell:hermes — never
# group-writable; see hermes/state.nix).

{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./hermes/state.nix
    ./hermes/maintenance.nix
    ./hermes/serve.nix
  ];

  # crussell needs membership in the `hermes` group to read/write the
  # gateway's state dir (/var/lib/hermes/.hermes, 2750 crussell:hermes)
  # from the desktop app's SSH connection, which attaches to the gateway
  # there (v1.0: `hermes gateway attach`; it used to spawn `hermes serve`,
  # which crashed on startup with PermissionError on .env without this).
  # NixOS merges extraGroups lists across modules, so this appends to
  # base-server's [wheel].
  #
  # The `hermes` group is declared here (not by the hermes-agent module)
  # because we set services.hermes-agent.createUser = false to avoid the
  # module redefining crussell. The group survives so the setgid state dir
  # keeps working for both the gateway (crussell:hermes) and `hermes serve`.
  users.groups.hermes = { };
  users.users.crussell.extraGroups = [ "hermes" ];

  # Keep these list entries here to preserve ordering in 00-nixos.conf.
  systemd.tmpfiles.rules = [
    # Restore the parent at boot even after a state wipe. The gateway needs
    # it before activation; hermes/state.nix enforces 2750 on .hermes itself.
    "d /var/lib/hermes 2770 crussell hermes -"
    # Hermes probes `systemd-run --user --scope -- /bin/true` before cron
    # jobs. Without this compatibility link the probe fails on NixOS.
    "L+ /bin/true - - - - ${pkgs.coreutils}/bin/true"
  ];

  # ── Age secrets ─────────────────────────────────────────────────
  # Single brain since 2026-09-06: the default glen gateway
  # (hermes-agent.service) runs the hermes-glen bot for BOTH personal and
  # work lanes (Gloo Discord category); the gloo work gateway unit is gone.
  # hermes-bee-env-glen.age carries the hermes-glen bot token + GLOO_API_KEY
  # (folded in from the retired hermes-gloo-env.age at the collapse).
  age.secrets.hermes-bee-env-glen.file = ../../secrets/hermes-bee-env-glen.age;

  # Proton Pass agent token + env-key-provider key, sourced directly by
  # /var/lib/hermes/.hermes/scripts/pp-*.sh (NOT injected into any unit env —
  # keeps the token out of the gateway process). Group-readable so agent
  # shells running as crussell (member of hermes group) can read it.
  age.secrets.proton-pass-env = {
    file = ../../secrets/proton-pass-env.age;
    mode = "0440";
    group = "hermes";
  };

  # ── Hermes Agent gateway ────────────────────────────────────────
  # Discord is the delivery platform (lane model — see the platform
  # block below). Legacy Buzz relay/harness removed 2026-08-20; Telegram
  # decommissioned 2026-08-31.
  #
  # Package: uses the upstream v1.0.0 default package directly (which ships
  # the `full` dependency group set out of the box — messaging, voice,
  # matrix, etc. — no custom extraDependencyGroups override needed).
  #
  # Backend: `backend.mode` intentionally left at upstream default `"none"`
  # so our custom `hermes-serve.service` unit in hermes/serve.nix remains authoritative.
  services.hermes-agent = {
    enable = true;

    # Run the gateway as the real user (crussell), not a sandboxed `hermes`
    # system user, so the agent has full filesystem/project access matching
    # the direct "Connect via SSH" mode. crussell is already in the `hermes`
    # group (extraGroups above) for read/write access to the shared state dir
    # (/var/lib/hermes, group hermes, setgid). The sandboxing overrides that
    # remove ProtectSystem/ReadWritePaths are further below.
    user = "crussell";
    group = "hermes";
    createUser = false;
    workingDirectory = "/home/crussell";

    # Expose the `hermes` CLI system-wide (and export HERMES_HOME pointing at
    # the service's state dir) so it's on PATH for SSH login shells. Hermes
    # Desktop's SSH connection drives bee's agent from the laptop by
    # attaching to this gateway over Nebula SSH: v1.0 runs `hermes gateway
    # attach` here (it used to spawn `hermes serve --isolated --host
    # 127.0.0.1 --port 0` and tunnel it back). Loopback bind → no auth
    # provider needed; the SSH key is the gate. Either way the spawned work
    # shares /var/lib/hermes/.hermes with the long-running gateway service,
    # and the attach depends on "HERMES_HOME must not be group-writable".
    addToSystemPackages = true;

    settings = (import ./hermes/models.nix { inherit lib; }) // {
      # Show token cost in session output
      display.show_cost = true;
      # Enable session checkpoints (rollback snapshots for long sessions)
      checkpoints.enabled = true;
      # Retention (HML-4, 2026-09-07): pin upstream v0.21.0 defaults
      # declaratively. The gateway's startup sweep (idempotent via
      # checkpoints/.last_prune, >=24h apart) drops projects untouched
      # for 7d, GCs the shared git store, and
      # round-robin drops oldest commits until the store fits the size cap.
      # NOTE: the cap cannot go below one commit per LIVE project — the agent
      # checkpoints ~60 workdirs (skill dirs, Code/*, /tmp scratch), so
      # ~600MB is the expected steady state, not a leak. Orphans (PrivateTmp
      # /tmp dirs, retired gloo profile paths) are kept until the 7d stale
      # rule ages them out — the identity check refuses mount-namespace
      # mismatches by design; don't force-delete.
      checkpoints.auto_prune = true;
      checkpoints.retention_days = 7;
      checkpoints.max_total_size_mb = 500;
      checkpoints.max_snapshots = 20;
      checkpoints.min_interval_hours = 24;
      # MCP servers — GitHub tools (26 tools: PRs, issues, code search, etc.)
      # use gh CLI's OAuth token (gh is authed as crussell).
      # Note: SQLite was considered but removed — sqlite3 via terminal is
      # more capable than an MCP wrapper, with no persistent subprocess.
      # 2026-09-16: linear + vercel MCP servers REMOVED (hygiene audit).
      # Zero mcp__linear/mcp__vercel tool calls in agent.log history and
      # no OAuth tokens in auth.json (never completed `hermes mcp login`).
      # Work tooling lives in the gloo lane/codex CLI per the 09-06
      # single-brain doctrine; if Linear access is ever needed again,
      # re-add here + `hermes mcp login linear` in a PTY.
      mcp_servers = {
        github = {
          command = "${pkgs.writeShellScript "mcp-github" ''
            export GITHUB_PERSONAL_ACCESS_TOKEN="$(${pkgs.gh}/bin/gh auth token)"
            exec ${pkgs.nodejs_22}/bin/npx -y @modelcontextprotocol/server-github
          ''}";
        };
        # Legacy monarch stdio MCP retired 2026-12-17: superseded by the
        # fleet-wide read-only `monarch` CLI (modules/monarch.nix +
        # secrets/monarch-session.age + `monarch` skill).
      };
      # Web search backend: UNPINNED (retired searxng 2026-09-03). With no
      # web.search_backend configured and no keyed provider, Hermes resolves
      # web_search through the built-in keyless free-tier ring — round-robin
      # across exa → parallel → firecrawl → keenable public MCP endpoints
      # with automatic failover on rate limits (verified working from this
      # IP 2026-09-03; searxng was Bing-only after every other upstream
      # engine flagged the IP — see import block note above).
      # web_extract already resolves through the same ring (searxng was
      # search-only), so both capabilities now share one healthy path.
      # Protected agent-instruction files (AGENTS.md / CLAUDE.md / SOUL.md /
      # .cursorrules): upstream default is an always-ask approval gate that
      # fails closed for headless workers (their AGENTS.md edits block
      # until an approval times out). Chad opted out 2026-09-06: these repos
      # are his own, watched via code review, and the workers' whole job is
      # editing them. Gate OFF — agents may write instruction files directly.
      security.protected_instruction_files = false;
      # Allow the browser toolset to navigate to localhost/private IPs.
      # bee is a dev server — local QA testing of dev stacks (polymer,
      # gpl, buildspace) is a primary use case. The browser.* tools block
      # private URLs by default (SSRF guard); this lifts it for localhost.
      browser.allow_private_urls = true;
      # Pin NixOS Chromium explicitly: v1.0.0 ignores AGENT_BROWSER_EXECUTABLE_PATH
      # in env and reads browser.executable_path from config.yaml instead. NixOS
      # chromium bundles all shared libs; upstream's packaged download fails on
      # NixOS (missing libglib etc.).
      browser.executable_path = "${pkgs.chromium}/bin/chromium";
      # Approval prompts OFF (Chad 2026-09-08): every prompt he's ever
      # gotten he blindly approved, and prompt timeouts degraded more work
      # than the gate ever caught — so skip the ask entirely. NOT naked
      # yolo: tools/approval.py runs an unconditional floor BEFORE the
      # mode=off bypass, which no setting can turn off — hardline
      # catastrophic commands (rm -rf /, fork bombs, dd to devices), the
      # sudo-stdin password guard, and any future approvals.deny rules
      # stay enforced. timeout stays as the fallback window if mode is
      # ever flipped back to smart/manual (single knob: CLI, gateway, and
      # desktop approval cards all read it from the shared config.yaml;
      # raised to 900s 2026-08-19 after 300s defaults kept expiring).
      approvals.mode = "off";
      approvals.timeout = 900;
      # Discord — minimal surface (2026-11-06 fresh-start trim): the bot
      # responds ONLY in #general (the allowlist gate — extra.allowed_channels
      # seeds DISCORD_ALLOWED_CHANNELS; DMs still work via the user allowlist)
      # plus DMs. The lane-per-channel model (#gloo-general, #infra, #rmt,
      # #fantasy-football, #trading, #inbox prompts/overrides/bindings) was
      # retired the same day — wrong abstraction to pre-wire; channels gain
      # doctrine when a real workflow emerges (IDs recoverable from git
      # history, this commit's parent). require_mention=false stays: in the
      # one allowed channel the bot free-responds, no @mention ceremony.
      gateway.platforms.discord = {
        enabled = true;
        extra.require_mention = false;
        # #general (guild "Glen") — the only responding channel.
        extra.allowed_channels = "1544084776363888723";
        # Home channel — fallback delivery target for cron deliveries
        # (daily-hermes-state-backup) and cross-platform messages.
        home_channel = {
          platform = "discord";
          chat_id = "1544084776363888723";
          name = "general";
        };
      };
    };

    environment = {
      ZAI_BASE_URL = "https://api.z.ai/api/coding/paas/v4";
      # ZAI_BASE_URL only — SEARXNG_URL retired 2026-09-03 with the SearXNG
      # service; leaving it set would keep the searxng provider "available"
      # and re-shadow the keyless ring even with the backend pin removed.
      # Browser binary is configured via settings.browser.executable_path above
      # (v1.0.0 no longer reads AGENT_BROWSER_EXECUTABLE_PATH from env).
      # ZAI_CODING_KEY, OPENROUTER_API_KEY, DISCORD_BOT_TOKEN (hermes-glen
      # bot) and GLOO_API_KEY (work provider — folded in 2026-09-06 when the
      # gloo gateway was retired; the single brain serves work too) are in
      # hermes-bee-env-glen.age.
      # (Telegram env vars were removed with the platform 2026-08-31.)
      # Allow Chad's Discord account (user ID) on the lane server.
      DISCORD_ALLOWED_USERS = "588760941076676676";
    };

    environmentFiles = [ config.age.secrets.hermes-bee-env-glen.path ];
  };

  # ── Hermes gateway unit overrides ───────────────────────────────
  # 1. Inject secrets directly into the systemd service environment so the
  #    Hermes runtime provider resolver sees keys before python-dotenv
  #    loads .env.
  # 2. 2026-09-07 rootless-podman fix (26.05 hop brought shadow 4.19): the
  #    setuid newuidmap/newgidmap now reject target processes whose PRIMARY
  #    gid differs from the passwd entry's pw_gid ("Target process is owned
  #    by a different user"). The module's Group = "hermes" gave gateway
  #    children primary gid 990 while crussell's passwd gid is 100 (users)
  #    — so every rootless-podman spawn from gateway children died at
  #    newuidmap with exit 125. Primary group MUST be users; hermes stays
  #    supplementary so the setgid /var/lib/hermes sharing is unchanged.
  # 3. Run as crussell with NO filesystem sandbox: the upstream NixOS module
  #    hardcodes ProtectSystem=strict, ReadWritePaths=[stateDir workingDir],
  #    and HOME=stateDir. Strip those so the agent has the same filesystem
  #    access as a login shell, and point HOME at /home/crussell so git/ssh
  #    find their configs (HERMES_HOME stays /var/lib/hermes/.hermes).
  systemd.services.hermes-agent = {
    startLimitIntervalSec = 60;
    onFailure = [ "alert-failure@hermes-agent.service" ];
    serviceConfig = {
      EnvironmentFile = [ config.age.secrets.hermes-bee-env-glen.path ];
      Group = lib.mkForce "users";
      SupplementaryGroups = [ "hermes" ];
      ProtectSystem = lib.mkForce false;
      ReadWritePaths = lib.mkForce [ ];
      # The upstream module's ExecStart is `hermes gateway` (foreground). On a
      # deploy/restart, a stale lock-holder can block it: if an in-chat restart
      # or the desktop app spawns a detached `hermes gateway restart` supervisor
      # (reparented to PID 1, surviving systemd's stop/start cycle), it holds
      # the gateway lock and every systemd restart exits "Gateway already
      # running" → crash loop, and the orphan (which may have come up without
      # all platform adapters loaded) is the only thing "running". Two flags:
      #   --replace              kill any existing gateway instance holding the
      #                          lock so systemd's instance always wins at start
      #   --external-supervisor  declare systemd owns this gateway; in-chat
      #                          restarts/updates exit back to systemd instead
      #                          of spawning a detached replacement that escapes
      #                          supervision — prevents the orphan in the first
      #                          place. (Both flags are documented as systemd-
      #                          intended in `hermes gateway run --help`.)
      ExecStart = lib.mkForce "/run/current-system/sw/bin/hermes gateway run --replace --external-supervisor";
    };
    environment = {
      HOME = lib.mkForce "/home/crussell";
      # 2026-09-05: hermes ≥0.21 dispatches cron jobs and background children
      # through `systemd-run --user --scope` (restart-safe scopes). System
      # services get NO user-session env, so without these the dispatch dies
      # with "systemd-run --user --scope is unavailable" and every cron job
      # fails (observed after the 0.21.0 bump: htb-watchdog streak 47,
      # homelab-health streak 24, tasty capture lost). crussell = uid 1000,
      # user manager runs persistent (linger). Verified: with XDG_RUNTIME_DIR
      # set, systemd-run --user --scope succeeds from the unit context.
      XDG_RUNTIME_DIR = "/run/user/1000";
      DBUS_SESSION_BUS_ADDRESS = "unix:path=/run/user/1000/bus";
    };
  };
}
