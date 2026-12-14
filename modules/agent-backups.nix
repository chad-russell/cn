# ── Shared Server Coding-Agent Backup Rules ─────────────────────────
#
# Shared restic paths, excludes, and tmpfiles for coding-agent state on
# headless servers (bee, bees) whose backups target explicit paths rather
# than all of $HOME (think uses whole-home backup with
# hosts/think/backup/excludes instead).
#
# Covers:
#   - T3 Code (modules/ai-harnesses.nix) when services.t3code-nix.enable
#   - sagent (modules/sagent.nix) when services.sagent.enable
#   - Orca remote daemon state (~/.orca)
#   - Paseo daemon (modules/paseo.nix) when services.paseo.enable

{
  config,
  lib,
  ...
}:

let
  crussellHome = config.users.users.crussell.home;
  crussellGroup = config.users.users.crussell.group;
  t3Enabled = config.services.t3code-nix.enable or false;
  sagentEnabled = config.services.sagent.enable or false;
  paseoEnabled = config.services.paseo.enable or false;
in
{
  imports = [ ./restic-backup.nix ];

  config = lib.mkIf config.services.homelab-backup.enable {
    services.homelab-backup = {
      paths =
        # T3 Code (modules/ai-harnesses.nix): durable user state only —
        # statev2.sqlite (+ -wal/-shm siblings), settings, keybindings,
        # attachments, signing secrets, and provider state. Multi-GB caches,
        # runtimes, tools, projects, and git worktrees under ~/.t3 are skipped
        # by targeting userdata directly; rotating logs and transient runtime
        # dirs inside userdata are excluded below.
        lib.optionals t3Enabled [
          "${crussellHome}/.t3/userdata"
        ]
        # sagent (modules/sagent.nix): config.toml, SQLite ACP transcript DB
        # (transcripts.db + any -wal/-shm siblings), and shared harness auth
        # state. Ephemeral multi-GB sandbox workspaces (sessions/) are excluded
        # below; modules/sagent.nix creates both dirs via tmpfiles so restic
        # never fails with ENOENT before the first interactive sagent run.
        ++ lib.optionals sagentEnabled [
          "${crussellHome}/.config/sagent"
          "${crussellHome}/.local/state/sagent"
        ]
        # Orca remote daemon state (~/.orca): session/orchestration/profile/bot
        # SQLite DBs (+ -wal/-shm siblings), custom bots/, mcp-servers/,
        # attachments, and E2EE/authority keys. Transient runtime dirs, caches,
        # live sockets, and rolling local DB copies are excluded below; the
        # managed runtime (~/.orca-remote) and git worktrees (~/orca/workspaces)
        # stay outside backup scope. Created via tmpfiles below so restic never
        # fails with ENOENT on a fresh install before first Orca connect.
        ++ [
          "${crussellHome}/.orca"
        ]
        # Paseo coding-agent daemon state (modules/paseo.nix): config.json,
        # daemon keypair, and durable session metadata. Ephemeral git worktrees,
        # rotating logs, PID/lock files, and local caches/models are excluded
        # below; modules/paseo.nix creates ~/.paseo via tmpfiles so restic never
        # fails with ENOENT before first start.
        ++ lib.optionals paseoEnabled [
          "${crussellHome}/.paseo"
        ];

      exclude =
        # T3 Code userdata transient/rebuildable dirs: rotating ~125 MiB
        # server.trace.ndjson logs, browser profile cache, ephemeral tmp/PID
        # state, cached usage scans, and provider cache/log/crash dirs.
        lib.optionals t3Enabled [
          "${crussellHome}/.t3/userdata/logs"
          "${crussellHome}/.t3/userdata/server-browser"
          "${crussellHome}/.t3/userdata/antigravity-tmp"
          "${crussellHome}/.t3/userdata/opencode-servers"
          "${crussellHome}/.t3/userdata/provider-processes"
          "${crussellHome}/.t3/userdata/relay-clients"
          "${crussellHome}/.t3/userdata/usage-*-cache-*.json"
          "${crussellHome}/.t3/userdata/providers/**/cache"
          "${crussellHome}/.t3/userdata/providers/**/log"
          "${crussellHome}/.t3/userdata/providers/**/crashes"
        ]
        # sagent ephemeral sandbox workspaces (multi-GB git worktrees/build
        # artifacts under sessions/) and per-harness caches/logs; keeps
        # transcripts.db (+ WAL) and harness auth/config under harnesses/.
        ++ lib.optionals sagentEnabled [
          "${crussellHome}/.local/state/sagent/sessions"
          "${crussellHome}/.local/state/sagent/harnesses/*/cache"
          "${crussellHome}/.local/state/sagent/harnesses/*/log"
          "${crussellHome}/.local/state/sagent/harnesses/*/shell-snapshots"
          "${crussellHome}/.local/state/sagent/harnesses/*/shell_snapshots"
        ]
        # Orca transient/rebuildable runtime dirs, refreshable caches, live
        # sockets/locks, and rolling local profile-state backups (live
        # profile-state.db + WAL are already captured above).
        ++ [
          "${crussellHome}/.orca/logs"
          "${crussellHome}/.orca/daemon"
          "${crussellHome}/.orca/provider-processes"
          "${crussellHome}/.orca/agent-session-runtimes"
          "${crussellHome}/.orca/acp-listing-sessions"
          "${crussellHome}/.orca/agy-discovery"
          "${crussellHome}/.orca/chat-scratch"
          "${crussellHome}/.orca/terminal-history"
          "${crussellHome}/.orca/rate-limit-pty-cwd"
          "${crussellHome}/.orca/.profile-state-access"
          "${crussellHome}/.orca/codex-runtime-home"
          "${crussellHome}/.orca/agent-model-catalog.db*"
          "${crussellHome}/.orca/profiles/*/orca-github-cache.db*"
          "${crussellHome}/.orca/profiles/*/profile-state.db.backup.*"
          "${crussellHome}/.orca/orcad.lock"
          "${crussellHome}/.orca/o-*.sock"
        ]
        # Paseo ephemeral git worktrees, rotating logs, runtime locks/PIDs, and
        # rebuildable caches/speech models under ~/.paseo.
        ++ lib.optionals paseoEnabled [
          "${crussellHome}/.paseo/worktrees"
          "${crussellHome}/.paseo/daemon.log*"
          "${crussellHome}/.paseo/*.pid"
          "${crussellHome}/.paseo/*.lock"
          "${crussellHome}/.paseo/*.sock"
          "${crussellHome}/.paseo/cache"
          "${crussellHome}/.paseo/logs"
          "${crussellHome}/.paseo/models"
        ];
    };

    systemd.tmpfiles.rules = [
      "d ${crussellHome}/.orca 0700 crussell ${crussellGroup} -"
    ];
  };
}
