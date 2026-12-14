# ── bees: Backup Configuration ─────────────────────────────────────
#
# Backs up application state and the Immich photo library.
# Immich photos live on the NAS at /mnt/photos (NFS mount).

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ../../modules/restic-backup.nix
    ../../modules/btrfs-snapshots.nix
  ];

  # ── Restic backups (NAS + S3) ──────────────────────────────────
  services.homelab-backup = {
    enable = true;

    paths = [
      # Application state
      "/var/lib/jellyfin"
      "/var/lib/postgresql"
      "/var/lib/sonarr"
      "/var/lib/radarr"
      "/var/lib/prowlarr"
      "/var/lib/qBittorrent"
      "/var/lib/ntfy-sh"
      "/var/lib/redis-immich"
      # Beszel hub (SQLite: users, tokens, alert config, history) —
      # without this a bees rebuild loses the whole monitoring setup.
      "/var/lib/beszel"

      # Container volumes (Caddy certs, etc.)
      "/var/lib/containers/storage/volumes"

      # Caddy configuration (installed by nix but includes TLS certs)
      "/etc/caddy"

      # Web services (data + papra auth secret)
      "/var/lib/papra"
      "/var/lib/linkding"

      # Kaneo (kaneo.crussell.io): db dumps + config; postgres lives in
      # a named podman volume, covered via /var/lib/containers/storage/volumes above.
      "/var/lib/kaneo"

      # Wankbank (wankbank.internal.crussell.io): sqlite reviews DB under the
      # user quadlet's bind-mount dir. db + -wal are backed up together —
      # SQLite recovers the pair cleanly; a bare .db without its WAL loses
      # committed transactions (that exact mistake wiped reviews 2026-09-08).
      "/home/crussell/.local/share/wankbank"

      # nsfw-suite (nsfw.internal.crussell.io): sqlite catalog + images
      # under ~/nsfw-suite-data (app source in ~/nsfw-suite is small and
      # lives outside the repo; the data is what matters). Directory
      # include covers db + -wal/-shm siblings together, per the
      # wankbank lesson above.
      "/home/crussell/nsfw-suite-data"

      # Forgejo (git.crussell.io) on gateway: nightly `forgejo dump` zips
      # pulled from the VPS by forgejo-dump-pull.timer — the gateway itself
      # has no restic/S3 credentials (secret-free by design).
      "/var/lib/forgejo-dumps"

      # T3 Code (modules/ai-harnesses.nix): durable user state only —
      # statev2.sqlite (+ -wal/-shm siblings), settings, keybindings,
      # attachments, signing secrets, and provider state. Multi-GB caches,
      # runtimes, tools, projects, and git worktrees under ~/.t3 are skipped
      # by targeting userdata directly; rotating logs and transient runtime
      # dirs inside userdata are excluded below.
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

      # Immich photo library (on NAS via NFS)
      "/mnt/photos"
    ];

    exclude = [
      # Don't back up container image layers (pullable from registries)
      "/var/lib/containers/storage/overlay"
      "/var/lib/containers/storage/overlay-images"
      "/var/lib/containers/storage/overlay-layers"
      "/var/lib/containers/storage/imagemanifest"
      "/var/lib/containers/storage/rocm"

      # Jellyfin transcodes and cache
      "/var/lib/jellyfin/transcodes"
      "/var/lib/jellyfin/data/transcodes"
      "/var/lib/jellyfin/log"

      # Immich regeneratable from originals (thumbnails + transcoded videos).
      # Saves ~10 GiB in S3 and speeds restores; Immich rebuilds these on demand.
      "/mnt/photos/thumbs"
      "/mnt/photos/encoded-video"

      # qBittorrent incomplete downloads
      "*.!qB"

      # General caches
      "*.log"
      "*.tmp"
      "*.cache"

      # T3 Code userdata transient/rebuildable dirs: rotating ~125 MiB
      # server.trace.ndjson logs, browser profile cache, ephemeral tmp/PID
      # state, cached usage scans, and provider cache/log/crash dirs.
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
      "@var"
      "@srv"
    ];
  };
}
