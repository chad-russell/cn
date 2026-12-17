# ── Shared Server Coding-Agent Backup Rules ─────────────────────────
#
# Shared restic paths and excludes for coding-agent state on headless
# servers (bee, bees) whose backups target explicit paths rather than
# all of $HOME (think uses whole-home backup with
# hosts/think/backup/excludes instead).
#
# Covers:
#   - Paseo daemon (modules/paseo.nix) when services.paseo.enable

{
  config,
  lib,
  ...
}:

let
  crussellHome = config.users.users.crussell.home;
  paseoEnabled = config.services.paseo.enable or false;
in
{
  imports = [ ./restic-backup.nix ];

  config = lib.mkIf config.services.homelab-backup.enable {
    services.homelab-backup = {
      paths =
        # Paseo coding-agent daemon state (modules/paseo.nix): config.json,
        # daemon keypair, and durable session metadata. Ephemeral git worktrees,
        # rotating logs, PID/lock files, and local caches/models are excluded
        # below; modules/paseo.nix creates ~/.paseo via tmpfiles so restic never
        # fails with ENOENT before first start.
        lib.optionals paseoEnabled [
          "${crussellHome}/.paseo"
        ];

      exclude =
        # Paseo ephemeral git worktrees, rotating logs, runtime locks/PIDs, and
        # rebuildable caches/speech models under ~/.paseo.
        lib.optionals paseoEnabled [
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
