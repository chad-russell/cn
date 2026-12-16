# ── Immich (bees): native DB/Redis + Podman quadlets ─────────────────
#
# Runs Immich on bees as two rootful Podman quadlets (`immich-server` and
# `immich-machine-learning`, files in hosts/bees/immich/) paired with
# native PostgreSQL 17 (`pgvector` + `vectorchord`), `redis-immich`, a
# nightly logical DB dump, and a dump freshness check (architecture:
# docs/immich/README.md).
#
# Auth: the `immich` PG role has NO password (peer auth over the unix
# socket) and redis-immich listens on its unix socket only (no TCP). The
# containers auth as uid 991 peer + socket gid 992, so NO secret material
# exists: no env file, no agenix entry. If TCP auth is ever needed, add
# an agenix env file + EnvironmentFile then.
#
# Ids: immich = 991:993 and photos gid = 985 — pinned below;
# redis-immich = 992 stays module-held. The postgres ensure* options only
# create, never drop, so they are a no-op against the existing DB.
#
# Immich's built-in backup (Administration → Backup) stays disabled in
# the admin UI so the nightly dump here is the single source of dumps.

{
  config,
  lib,
  pkgs,
  ...
}:

let
  dumpDir = "/mnt/photos/backups";
  pg = config.services.postgresql.package;
in
{
  # ── Id reservations (immich 991:993, photos gid 985) ─────────────
  # The nixpkgs immich module declared the immich user/group with
  # auto-allocated ids (mutableUsers persisted them as 991/993 on bees).
  # With the module gone, pin them so nothing can re-allocate the ids:
  # the quadlets hardcode User=991:993 (PG peer auth is numeric).
  #
  # photos(985) is the media data group: /pool/photos on nas is owned
  # immich(991):photos(985) — dirs 2770 setgid, files 0640 (2026-09-23
  # redesign; before that it was crussell:users 1000:100, readable only
  # via an implicit `users` supplementary-group membership that the
  # 2026-09-06 quadlet cutover silently dropped → 17 days of broken
  # thumbnails). The gid IS the NFS contract (sec=sys is numeric): it is
  # pinned identically on nas (hosts/nas/configuration.nix), which also
  # puts nas's crussell (SMB force-user) in the group. The immich-server
  # quadlet carries the matching GroupAdd=985.
  users.users.immich = {
    uid = 991;
    isSystemUser = true;
    group = "immich";
  };
  users.groups.immich.gid = 993;
  users.groups.photos.gid = 985;

  # ── Podman quadlets (immich-server + immich-machine-learning) ────
  environment.etc."containers/systemd/immich-server.container" = {
    source = ./immich/immich-server.container;
    mode = "0644";
  };
  environment.etc."containers/systemd/immich-machine-learning.container" = {
    source = ./immich/immich-machine-learning.container;
    mode = "0644";
  };

  # DB-independent local state on NVMe: the ML model cache.
  # (Media, thumbnails, profile, encoded video all stay in /mnt/photos.)
  systemd.tmpfiles.rules = [
    "d /var/lib/immich-quadlet 0750 991 993 -"
    "d /var/lib/immich-quadlet/ml-cache 0750 991 993 -"
  ];

  # ── Postgres + Redis for the Immich quadlets ───────────────────────
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_17; # 26.05 default; pin explicitly
    ensureDatabases = [ "immich" ];
    ensureUsers = [
      {
        name = "immich";
        ensureDBOwnership = true;
        ensureClauses.login = true;
      }
    ];
    extensions = ps: [
      ps.pgvector
      ps.vectorchord
    ];
    settings = {
      shared_preload_libraries = [ "vchord.so" ];
      search_path = ''"$user", public, vectors'';
    };
    authentication = ''
      # same policy the module shipped (socket=peer, loopback=md5)
      local all all peer
      host  all all 127.0.0.1/32 md5
      host  all all ::1/128      md5
    '';
  };

  services.redis.servers.immich = {
    enable = true;
    logLevel = "warning";
    # unix socket default (/run/redis-immich/redis.sock); the quadlets mount
    # /run/redis-immich and the server container auths via REDIS_SOCKET.
  };

  systemd.services.immich-db-dump = {
    description = "Immich Postgres logical dump";
    path = [
      pkgs.util-linux # runuser
      pkgs.gzip
      pkgs.coreutils
    ];
    requires = [
      "postgresql.service"
      "mnt-photos.automount"
    ];
    after = [
      "postgresql.service"
      "mnt-photos.automount"
    ];
    onFailure = [ "alert-failure@immich-db-dump.service" ];

    serviceConfig = {
      Type = "oneshot";
      User = "root";
    };

    script = ''
      set -euo pipefail
      # Trigger the automount and fail early if the NFS share is unreachable.
      ls -d ${dumpDir} >/dev/null

      ts="$(date -u +%Y%m%dT%H%M%SZ)"
      out="${dumpDir}/immich-pgdump-$ts.sql.gz"
      trap 'rm -f "$out.tmp"' EXIT
      runuser -u postgres -- ${pg}/bin/pg_dump immich | ${pkgs.gzip}/bin/gzip -c > "$out.tmp"

      # Verify archive integrity and non-empty payload (>100 B, well above an
      # empty ~20 B gzip stream) before promoting so a truncated/corrupt dump
      # never replaces good dumps and triggers alert-failure@.
      ${pkgs.gzip}/bin/gzip -t "$out.tmp"
      size="$(stat -c%s "$out.tmp")"
      if [ "$size" -le 100 ]; then
        echo "dump suspiciously small: $out.tmp is ''${size} bytes" >&2
        exit 1
      fi

      chmod 600 "$out.tmp"
      mv "$out.tmp" "$out"

      # Keep the newest 14 dumps; drop anything older.
      ls -1t ${dumpDir}/immich-pgdump-*.sql.gz 2>/dev/null | tail -n +15 | xargs -r rm -f --

      echo "wrote $out"
    '';
  };

  systemd.timers.immich-db-dump = {
    description = "Daily Immich DB dump";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  # Output-layer monitoring: the dump must stay fresh.
  homelab.freshnessChecks.immich-db = {
    description = "Immich Postgres dump";
    path = dumpDir;
    glob = "immich-pgdump-*.sql.gz";
    maxAgeHours = 36;
  };
}
