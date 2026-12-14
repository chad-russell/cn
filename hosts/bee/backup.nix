# ── bee: Backup Configuration ──────────────────────────────────────
#
# Backs up the Gloo dev stack data and the Hermes Agent state
# (sessions, MEMORY.md, skills, cron).

{ ... }:

{
  imports = [
    ../../modules/restic-backup.nix
    ../../modules/btrfs-snapshots.nix
  ];

  # ── Restic backups (NAS + S3) ──────────────────────────────────
  services.homelab-backup = {
    enable = true;

    paths = [
      "/home/crussell/Gloo"

      # Hermes Agent state: sessions, MEMORY.md,
      # skills, plugins, cron jobs. This is the agent's entire memory
      # and config — irreplaceable if the host is lost.
      "/var/lib/hermes"

      # Glen's personal brain: timestamped event log + inbox drops
      # (~/brain, 2026-09-05). Git-tracked locally; this adds a second
      # copy beyond the checkout.
      "/home/crussell/brain"

      # glen agent state (dsh): memory log, session logs, skills,
      # presets + profiles incl. the hand-maintained @glen plugin sources,
      # vendored dsh-relay, the acp-* agent profiles — edited directly in place.
      # /var/lib/dsh is also a local git repo for the hand-maintained
      # subset (no remote); THIS backup remains its off-machine copy.
      "/var/lib/dsh"

      # Published artifacts (keep-forever, served by artifacts-server).
      # Added 2026-09-19 (D-015) — cn AGENTS.md had claimed this for a
      # while, but the path was never actually listed until now.
      "/home/crussell/artifacts"

      "/home/crussell/.local/share/containers"

      # tastyquant (hosts/bee/tastyquant.nix): v2 portfolio db + WAL, the
      # executor audit chain (order safety record — irreplaceable), kill
      # switch, scan/capture logs, backtests. Moved out of the checkout
      # 2026-10-24 (image-deploy pilot).
      "/home/crussell/tastyquant-data"

      # Sweatshop retired 2026-12-12 (superseded by Orca + sagent);
      # historical ~/sweatshop-data snapshots remain in NAS + S3 restic repos.

      # comfylab (hosts/bee/bubblebox/profile.toml): sqlite gallery + cached images,
      # env/overrides.env, ssh/ key for the ComfyUI power button. Images are
      # copies of what ComfyUI still holds on bees, but the gallery metadata
      # and the ssh key are not recoverable from anywhere else.
      "/home/crussell/comfylab-data"

      # T3 Code (modules/ai-harnesses.nix): durable user state only —
      # statev2.sqlite (+ -wal/-shm siblings), settings, keybindings,
      # attachments, signing secrets, and provider state. Multi-GB caches,
      # runtimes, tools, and git worktrees under ~/.t3/{caches,runtime,tools,
      # projects,worktrees} are excluded by targeting userdata directly;
      # rotating logs and transient runtime dirs inside userdata are excluded
      # below.
      "/home/crussell/.t3/userdata"

      # sagent (modules/sagent.nix): config.toml, SQLite ACP transcript DB
      # (transcripts.db + any -wal/-shm siblings), and shared harness auth
      # state. Ephemeral multi-GB sandbox workspaces (sessions/) are excluded
      # below; modules/sagent.nix creates both dirs via tmpfiles so restic
      # never fails with ENOENT before the first interactive sagent run.
      "/home/crussell/.config/sagent"
      "/home/crussell/.local/state/sagent"

      # Orca remote daemon state (~/.orca): session/orchestration/profile/bot
      # SQLite DBs (+ -wal/-shm siblings), custom bots/, mcp-servers/,
      # attachments, and E2EE/authority keys. Transient runtime dirs, caches,
      # live sockets, and rolling local DB copies are excluded below; the
      # managed runtime (~/.orca-remote) and git worktrees (~/orca/workspaces)
      # stay outside backup scope. Created via tmpfiles below so restic never
      # fails with ENOENT on a fresh install before first Orca connect.
      "/home/crussell/.orca"

      # Paseo coding-agent daemon state (modules/paseo.nix): config.json,
      # daemon keypair, and durable session metadata. Ephemeral git worktrees,
      # rotating logs, PID/lock files, and local caches/models are excluded
      # below; modules/paseo.nix creates ~/.paseo via tmpfiles so restic never
      # fails with ENOENT before first start.
      "/home/crussell/.paseo"
    ];

    exclude = [
      # Podman IMAGE layers under the rootless storage root — re-pullable,
      # and the hindsight full image alone is ~9 GB (would re-upload into
      # every nightly NAS+S3 snapshot on each image update). Named VOLUMES
      # (.../storage/volumes, incl. hindsight's pg0 data) do NOT match this
      # pattern and stay backed up.
      "/home/crussell/.local/share/containers/storage/overlay*"

      # Home-dir node modules (rebuildable). Deliberately NOT a blanket
      # pattern: /var/lib/dsh/profiles/glen/node_modules holds the only
      # copies of the @glen plugin sources + vendored dsh-relay — those
      # must be backed up.
      "/home/crussell/**/node_modules"
      ".npm"
      "*.log"
      "*.tmp"

      # HML-4: Hermes checkpoint store + quick state snapshots.
      # Upstream's own backup code excludes these exact dirs from
      # `hermes backup` (hermes_cli/backup.py _EXCLUDED_DIRS):
      # checkpoints are turn-scoped rollback caches ("regenerated,
      # don't port"), and every state-snapshot carries a full copy of
      # state.db whose LIVE file this backup already captures directly.
      # Measured in NAS snapshot 0511a260 (2026-09-08): checkpoints
      # 653 MiB + state-snapshots 499 MiB = ~1.13 GiB re-uploaded into
      # every nightly snapshot on both repos (NAS keep-daily 30, S3
      # 30 daily + 12 monthly). Retention (ae09257) bounds on-disk
      # growth; this stops the redundant offsite copies.
      "/var/lib/hermes/.hermes/checkpoints"
      "/var/lib/hermes/.hermes/state-snapshots"

      # T3 Code userdata transient/rebuildable dirs: rotating ~120 MiB
      # server.trace.ndjson logs, browser profile cache, ephemeral tmp/PID
      # state, and antigravity's rebuildable cache/log/crash dirs.
      "/home/crussell/.t3/userdata/logs"
      "/home/crussell/.t3/userdata/server-browser"
      "/home/crussell/.t3/userdata/antigravity-tmp"
      "/home/crussell/.t3/userdata/opencode-servers"
      "/home/crussell/.t3/userdata/provider-processes"
      "/home/crussell/.t3/userdata/relay-clients"
      "/home/crussell/.t3/userdata/usage-*-cache-*.json"
      "/home/crussell/.t3/userdata/providers/**/cache"
      "/home/crussell/.t3/userdata/providers/**/log"
      "/home/crussell/.t3/userdata/providers/**/crashes"

      # sagent ephemeral sandbox workspaces (multi-GB git worktrees/build
      # artifacts under sessions/) and per-harness caches/logs; keeps
      # transcripts.db (+ WAL) and harness auth/config under harnesses/.
      "/home/crussell/.local/state/sagent/sessions"
      "/home/crussell/.local/state/sagent/harnesses/*/cache"
      "/home/crussell/.local/state/sagent/harnesses/*/log"
      "/home/crussell/.local/state/sagent/harnesses/*/shell-snapshots"
      "/home/crussell/.local/state/sagent/harnesses/*/shell_snapshots"

      # Orca transient/rebuildable runtime dirs, refreshable caches, live
      # sockets/locks, and rolling local profile-state backups (live
      # profile-state.db + WAL are already captured above).
      "/home/crussell/.orca/logs"
      "/home/crussell/.orca/daemon"
      "/home/crussell/.orca/provider-processes"
      "/home/crussell/.orca/agent-session-runtimes"
      "/home/crussell/.orca/acp-listing-sessions"
      "/home/crussell/.orca/agy-discovery"
      "/home/crussell/.orca/chat-scratch"
      "/home/crussell/.orca/terminal-history"
      "/home/crussell/.orca/rate-limit-pty-cwd"
      "/home/crussell/.orca/.profile-state-access"
      "/home/crussell/.orca/codex-runtime-home"
      "/home/crussell/.orca/agent-model-catalog.db*"
      "/home/crussell/.orca/profiles/*/orca-github-cache.db*"
      "/home/crussell/.orca/profiles/*/profile-state.db.backup.*"
      "/home/crussell/.orca/orcad.lock"
      "/home/crussell/.orca/o-*.sock"

      # Paseo ephemeral git worktrees, rotating logs, runtime locks/PIDs, and
      # rebuildable caches/speech models under ~/.paseo.
      "/home/crussell/.paseo/worktrees"
      "/home/crussell/.paseo/daemon.log*"
      "/home/crussell/.paseo/*.pid"
      "/home/crussell/.paseo/*.lock"
      "/home/crussell/.paseo/*.sock"
      "/home/crussell/.paseo/cache"
      "/home/crussell/.paseo/logs"
      "/home/crussell/.paseo/models"
    ];
  };

  systemd.tmpfiles.rules = [
    "d /home/crussell/.orca 0700 crussell users -"
  ];

  # ── Btrfs snapshots ────────────────────────────────────────────
  services.btrfs-snapshots = {
    enable = true;
    subvolumes = [
      "@"
      "@home"
      "@srv"
    ];
  };
}
