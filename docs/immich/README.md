# Immich Quadlet Architecture (`bees`)

How Immich runs on `bees`: two Podman quadlets backed by native PostgreSQL and Redis, with media on `nas` over NFS.

## Current Architecture

Immich runs as two rootful Podman quadlets backed by native PostgreSQL and Redis on `bees`, with media stored on `nas` over NFS:

| Component | Unit / Runtime | Bind / Socket | Source Files |
| --- | --- | --- | --- |
| Immich Server | `immich-server.service` (quadlet, `Network=host`) | `:2283` (proxied by gateway `photos.crussell.io`) | `hosts/bees/immich.nix`, `hosts/bees/system-bubblebox/quadlets/immich-server.container` |
| Immich Machine Learning | `immich-machine-learning.service` (quadlet, `Network=host`) | `127.0.0.1:3003` (loopback-only, no auth) | `hosts/bees/immich.nix`, `hosts/bees/system-bubblebox/quadlets/immich-machine-learning.container` |
| PostgreSQL 17 (`pgvector`, `vectorchord`) | `postgresql.service` (native NixOS) | `/run/postgresql` (local peer auth) | `hosts/bees/immich.nix` |
| Redis | `redis-immich.service` (native NixOS) | `/run/redis-immich/redis.sock` | `hosts/bees/immich.nix` |
| Nightly DB Dump | `immich-db-dump.timer` + `immich-db` freshness check | `/mnt/photos/backups/immich-pgdump-*.sql.gz` (keep 14) | `hosts/bees/immich.nix` |

Key wiring notes:
- **Zero-secret Unix-socket auth:** Both Postgres (`DB_URL=postgresql://immich@/immich?host=/run/postgresql`) and Redis (`REDIS_SOCKET=/run/redis-immich/redis.sock`) authenticate over bind-mounted host Unix sockets (no DB password, no agenix secret).
- **ML hostname alias & cache:** `immich-server.container` sets `AddHost=immich-machine-learning:127.0.0.1` so Immich's default `http://immich-machine-learning:3003` works under `Network=host`. `immich-machine-learning.container` sets `HOME=/cache` and mounts `/var/lib/immich-quadlet/ml-cache:/cache` on local NVMe (the image's default `HOME=/usr/src` is root-owned and unwritable by UID `991`).
- **Media path parity:** `/mnt/photos` (`192.168.20.31:/pool/photos`) is bind-mounted at the identical path (`/mnt/photos:/mnt/photos:rslave`) so DB asset paths stay valid.

## UID / GID Contract (Load-Bearing)

NFS `sec=sys` and PostgreSQL peer auth match numeric IDs, so these IDs are pinned across `bees` and `nas`:

| Identity | Numeric ID | Role & Where Pinned |
| --- | --- | --- |
| `immich` user / group | `991:993` | Quadlet `User=991:993`, Postgres `peer` auth (`immich` role), `/var/lib/immich-quadlet` owner, `/pool/photos` owner (`hosts/bees/immich.nix`, `hosts/bees/system-bubblebox/quadlets/immich-*.container`) |
| `photos` group | `985` | Shared NFS/SMB media group (`GroupAdd=985` on `immich-server.container`; `/pool/photos` dirs `2770` setgid, files `0640`); pinned identically in `hosts/bees/immich.nix` and `hosts/nas/configuration.nix` |
| `redis-immich` group | `992` | Read/write access to `/run/redis-immich/redis.sock` (`0660`, `GroupAdd=992` on `immich-server.container`; managed by `services.redis.servers.immich`) |

## Recover photos and metadata

1. On `bees`, check [the NFS mount](../recovery.md#check-storage-first) before
   treating an empty library as data loss. If restoring, stop uploads and
   `immich-server.service`, `immich-machine-learning.service` and
   `immich-db-dump.timer`. Wait for any active dump to finish. Preserve the
   current database, originals and dumps separately.
2. [Stage a copy](../recovery.md#restore-into-a-private-directory) of the
   required `/mnt/photos` data and a matching `backups/immich-pgdump-*.sql.gz`
   from the `bees` repository. Check the **dump timestamp**. Files and database
   may be from different times; retain newer uploads for reconciliation. Check
   `upload/` for originals even when `library/` is empty. Restic excludes
   `thumbs/`, `encoded-video/` and the native PostgreSQL data directory.
3. Restore missing originals and directory markers at the same paths on the
   verified share. Preserve numeric ownership as above. For a database loss,
   first rehearse the import on an isolated PostgreSQL 17 instance with the
   same roles and extensions as `hosts/bees/immich.nix`. Use a fresh, empty
   database owned by `immich`. In a root Bash shell on the recovery machine:

   ```bash
   set -euo pipefail
   read -rp 'Staged Immich SQL gzip path: ' dump
   read -rp 'Name of verified empty recovery database: ' db
   gzip -t "$dump"
   gzip -dc "$dump" | runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 -d "$db"
   runuser -u postgres -- psql -X -d "$db" -c '\dt' -c '\dx'
   ```

4. Stop on any SQL error; preserve the previous state and retry with an empty
   database. After checking tables and extensions, repeat for a **fresh**
   `immich` database on the replacement host if needed. Confirm PostgreSQL,
   Redis and the share are ready before starting the pinned Immich units.
   Check albums and download several original photos, including recent ones.
   Resume the dump timer and verify the next dump before removing staged data.

## Verification

From the repo root on `bees`, run `sudo -E ./scripts/verify-immich.sh` from
a trusted shell. Private checks require `IMMICH_API_KEY` or `IMMICH_EMAIL`
and `IMMICH_PASSWORD`. Review skipped checks. Keep the default read-only mode
and preserve the old baseline until the counts and originals are verified.
