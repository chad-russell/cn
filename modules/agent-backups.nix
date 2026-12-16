# ── Shared Server Coding-Agent Backup Rules ─────────────────────────
#
# Shared restic paths and excludes for coding-agent state on headless
# servers (bee, bees) whose backups target explicit paths rather than
# all of $HOME (think uses whole-home backup with
# hosts/think/backup/excludes instead).
#
# Covers:
#   - sagent (modules/sagent.nix) when services.sagent.enable
#   - Paseo daemon (modules/paseo.nix) when services.paseo.enable

{
  config,
  lib,
  ...
}:

let
  crussellHome = config.users.users.crussell.home;
  sagentEnabled = config.services.sagent.enable or false;
  paseoEnabled = config.services.paseo.enable or false;
in
{
  imports = [ ./restic-backup.nix ];

  config = lib.mkIf config.services.homelab-backup.enable {
    services.homelab-backup = {
      paths =
        # sagent (modules/sagent.nix): config.toml, SQLite ACP transcript DB
        # (transcripts.db + any -wal/-shm siblings), and shared harness auth
        # state. Ephemeral multi-GB sandbox workspaces (sessions/) are excluded
        # below; modules/sagent.nix creates both dirs via tmpfiles so restic
        # never fails with ENOENT before the first interactive sagent run.
        lib.optionals sagentEnabled [
          "${crussellHome}/.config/sagent"
          "${crussellHome}/.local/state/sagent"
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
        # sagent ephemeral sandbox workspaces (multi-GB git worktrees/build
        # artifacts under sessions/) and per-harness caches/logs; keeps
        # transcripts.db (+ WAL) and harness auth/config under harnesses/.
        lib.optionals sagentEnabled [
          "${crussellHome}/.local/state/sagent/sessions"
          "${crussellHome}/.local/state/sagent/harnesses/*/cache"
          "${crussellHome}/.local/state/sagent/harnesses/*/log"
          "${crussellHome}/.local/state/sagent/harnesses/*/shell-snapshots"
          "${crussellHome}/.local/state/sagent/harnesses/*/shell_snapshots"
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
  };
}
