# ── bees: Backup Configuration ─────────────────────────────────────
#
# Backs up application state and the Immich photo library.
# Immich photos live on the NAS at /mnt/photos (NFS mount).

{ ... }:

{
  imports = [
    ../../modules/restic-backup.nix
    ../../modules/agent-backups.nix
    ../../modules/btrfs-snapshots.nix
  ];

  # ── Restic backups (NAS + S3) ──────────────────────────────────
  services.homelab-backup = {
    enable = true;
    btrfsSnapshot.enable = true;

    paths = [
      # Application state.
      # Native Postgres (/var/lib/postgresql, Immich only) is deliberately
      # omitted: Immich is backed up via nightly `pg_dump` into
      # /mnt/photos/backups (covered by /mnt/photos below, guarded by
      # freshness-immich-db), so raw live PG files are crash-inconsistent and
      # redundant churn.
      "/var/lib/jellyfin"
      "/var/lib/sonarr"
      "/var/lib/radarr"
      "/var/lib/prowlarr"
      "/var/lib/qBittorrent"
      "/var/lib/redis-immich"
      # Beszel hub (SQLite: users, tokens, alert config, history) —
      # without this a bees rebuild loses the whole monitoring setup.
      "/var/lib/beszel"

      # Container volumes (Caddy certs, etc.; live Kaneo Postgres excluded below)
      "/var/lib/containers/storage/volumes"

      # Native Caddy ACME account & internal wildcard TLS certificates
      "/var/lib/caddy"

      # Web services (data + papra auth secret)
      "/var/lib/papra"
      "/var/lib/linkding"

      # Excalidraw agent canvas (canvas-state-v1.json + blobs/).
      "/var/lib/excalidraw-canvas"

      # SillyTavern (sillytavern.internal.crussell.io): config, chats,
      # characters, presets, plugins, and extensions.
      "/var/lib/sillytavern"

      # Kaneo (kaneo.crussell.io): nightly `pg_dump` archives under
      # /var/lib/kaneo/db-dumps (guarded by freshness-kaneo-db) + local config;
      # the live kaneo_postgres_data podman volume is excluded below.
      "/var/lib/kaneo"

      # Wankbank (wankbank.internal.crussell.io): sqlite reviews DB under the
      # user quadlet's bind-mount dir. db + -wal are backed up together —
      # SQLite recovers the pair cleanly; a bare .db without its WAL loses
      # committed transactions (that exact mistake wiped reviews 2026-09-08).
      "/home/crussell/.local/share/wankbank"

      # Yew Nork (yewnork.internal.crussell.io): the saved town, one JSON
      # file replaced whole on each save, and the copies made before deploys.
      "/home/crussell/.local/share/yewnork"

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

      # Kaneo live Postgres volume: backed up via nightly logical `pg_dump`
      # in /var/lib/kaneo/db-dumps (guarded by freshness-kaneo-db), so raw
      # live PG files are crash-inconsistent and redundant churn.
      "/var/lib/containers/storage/volumes/kaneo_postgres_data"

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
    ];
  };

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
