# bees — production server

Production host and NixOS deploy origin running shared, media, observability, and internal services behind bees's internal Caddy (`*.internal.crussell.io`). See [AGENTS.md](../../AGENTS.md) for fleet rules and [docs/service-map.md](../../docs/service-map.md) for the complete public + internal route map.

## Host Details

| Field | Value |
| --- | --- |
| **Role** | Production server, internal TLS ingress (`*.internal.crussell.io`), **deploy origin** for the fleet |
| **LAN IP** | `192.168.20.41` (active NIC `enp196s0f1`, Intel E610 10GbE) |
| **Nebula IP** | `10.10.0.6` |
| **OS** | NixOS 26.11 (`linuxPackages_latest` for Intel E610 `ixgbe` support) |
| **Hardware** | AMD Ryzen AI MAX+ 395 (16C/32T, Radeon 8060S), ~62 GB OS RAM + 64 GB VRAM, 2 TB NVMe, dual 10GbE |
| **Runtime** | Podman (rootful system quadlets + rootless user podman API) |
| **SSH** | `ssh -o IdentitiesOnly=yes crussell@10.10.0.6` (LAN fallback `192.168.20.41`) |
| **Deploy** | `nix run .#deploy -- bees` (local switch on `bees`, no SSH-to-self) |

## Running Services & Ports

| Unit | Type | Bind / Port | Purpose & Operational Notes |
| --- | --- | --- | --- |
| `nebula@homelab.service` | system | `10.10.0.6` (UDP `4242`) | Nebula overlay client |
| `caddy.service` | quadlet (`systemd-caddy`) | `Network=host` (`:80`, `:443`, `:3443`; admin `127.0.0.1:2020`) | Internal Caddy with Route53 DNS-01 wildcard certs (`*.internal.crussell.io`, `*.preview.internal.crussell.io`, `dsh.internal.crussell.io:3443`); also serves `/var/lib/bubblebox-cache` |
| `ntfy-sh.service` | system | `0.0.0.0:8090` | Push notifications (`ntfy.internal.crussell.io`) |
| `beszel.service` | system | `127.0.0.1:8091` | Beszel monitoring hub (`beszel.internal.crussell.io`; uses `8091` because `ntfy-sh` holds `8090`) |
| `nsfw-suite.service` | system | `127.0.0.1:8097` | Private image suite (`nsfw.internal.crussell.io`; code at `~/nsfw-suite`) |
| `linkding.service` | quadlet | `30080 -> 9090` | Bookmark manager (`linkding.internal.crussell.io`; managed via `hosts/bees/system-bubblebox/`) |
| `papra.service` | quadlet | `30083 -> 1221` | Document manager (`papra.internal.crussell.io`) |
| `kaneo.service` + `kaneo-postgres.service` | quadlets | `:5173` (bridge `kaneo.network`) | Project management (public via gateway `kaneo.crussell.io`; daily `kaneo-db-dump.timer`; see [docs/kaneo/](../../docs/kaneo/README.md)) |
| `chex-mix-timer-{frontend,backend,redis}.service` | quadlets | `:8732` (frontend; bridge `chex-mix-timer.network`) | Holiday party-timer PWA (public via gateway `chex-mix-timer.crussell.io`; VAPID keys in `chex-mix-timer-env.age`; `chex-mix-timer-secret-sync` restarts backend on key rotation) |
| `openobserve.service` | quadlet | `10.10.0.6:5080` | Central log search + OTLP/JSON ingest (`logs.internal.crussell.io`; parquet stored in nas RustFS `10.10.0.3:9000`) |
| `harmonia.socket` + `harmonia.service` | system | `127.0.0.1:5001` | Signed Nix binary cache (`nix-cache.internal.crussell.io`; priority `30`; port `5001` because `zot` holds `5000`) |
| `zot.service` | quadlet | `10.10.0.6:5000` | Nebula-only OCI registry for CI-built images (`comfylab/app`, `tastyquant/app`) |
| `jellyfin.service` | quadlet | `:8096` | Media server (`jellyfin.crussell.io` via gateway + `jellyfin.internal.crussell.io`) |
| `sonarr.service` | quadlet | `:8989` | TV automation (`sonarr.internal.crussell.io`) |
| `radarr.service` | quadlet | `:7878` | Movie automation (`radarr.internal.crussell.io`) |
| `prowlarr.service` | quadlet | `:9696` | Indexer manager (`prowlarr.internal.crussell.io`) |
| `qbittorrent.service` | quadlet | `:8080` (UI), `:51413` (P2P) | Torrent client (`qbittorrent.internal.crussell.io`) |
| `immich-server.service` | quadlet | `Network=host` (`:2283`) | Photo server (public via gateway `photos.crussell.io`; UID/GID `991:993`, `GroupAdd=992,985`; see [docs/immich/](../../docs/immich/README.md)) |
| `immich-machine-learning.service` | quadlet | `127.0.0.1:3003` | Immich ML worker (loopback-only, no auth) |
| `postgresql.service` + `redis-immich.service` | system | Unix sockets | Native Postgres 17 + Redis for Immich; nightly `immich-db-dump.timer` → `/mnt/photos/backups` |
| `llama-server@<model>.service` | system (on-demand) | `:8888` (`10.10.0.6:8888`) | Strix Halo Vulkan RADV `llama.cpp` OpenAI API (`/var/lib/llama/models/<model>.gguf`; **do not run concurrently with ComfyUI**) |
| `comfyui.service` | system (on-demand) | `:8188` (`10.10.0.6:8188`) | Strix Halo ROCm ComfyUI (also remotely toggled by bee's ComfyLab via restricted SSH key; **do not run concurrently with `llama-server`**) |
| `t3code-nix.service` | user (`crussell`) | `127.0.0.1:3773` | Headless T3 Code server (`modules/ai-harnesses.nix`) |
| `sagent.service` | user (`crussell`) | `10.10.0.6:7474` | `sagent` HTTP/SSE API server and web UI (`sagent.internal.crussell.io`, `sagent-bees.internal.crussell.io`, `modules/sagent.nix`) |
| `paseo.service` | user (`crussell`) | `127.0.0.1:6767`, `10.10.0.6:6767` | Paseo coding-agent daemon and bundled web UI (`paseo.internal.crussell.io`, `paseo-bees.internal.crussell.io`, Nebula-only, relay off, no password, `modules/paseo.nix`) |
| `forgery.service` | user (`crussell`) | `10.10.0.6:7475` | `forgery` unified GitHub/Forgejo PR inbox and web UI (`forgery.internal.crussell.io`, `modules/forgery.nix`) |
| `quadview.service` | user (`crussell`) | `10.10.0.6:7476` | `quadview` unified multi-host Podman/Quadlet/systemd fleet hub and HTTP/SSE API (`quadview.internal.crussell.io`, aggregates `bee`, `modules/quadview.nix`) |
| `forgejo-runner-bees.service` | system | outbound (`git.crussell.io`) | Forgejo Actions runner (`nix-host:host`, runs as `crussell` for CI & deploys) |
| `server-bubblebox-apply.service` + `server-bubblebox-check.timer` | user (`crussell`) | on switch/boot + daily | Auto-applies deployed `hosts/server-bubblebox/` profile + lock and checks for drift/CI updates (`modules/bubblebox-host.nix`) |
| `bubblebox-mount.service` + `bubblebox-system-apply.service` + `bubblebox-system-check.timer` | system | boot + on switch + daily | Runs `bubblebox --system` (`hosts/bees/system-bubblebox/`, inheriting `hosts/system-bubblebox/`): kernel composefs mounts at `/run/bubblebox/<pkg>`, 0 ms direct-exec symlinks in `/usr/local/bin`, rootful `linkding.container` quadlet, and daily drift/update checks (`modules/bubblebox-host.nix`) |
| `e610-link-watchdog.timer` | system | timer every 2 min | Bounces `enp196s0f1` on 5 missed pings; single warm reboot per episode at 10 misses (Intel E610 firmware wedge mitigation) |
| `forgejo-backup-pull.timer` | system | nightly | Pulls gateway Forgejo dumps into bees restic scope ([docs/forgejo-backup/](../../docs/forgejo-backup/README.md)) |
| `beszel-agent.service` | system | outbound WebSocket | Local host metrics agent |
| `vector.service` | system | outbound (`10.10.0.6:5080`) | Journald → OpenObserve log shipper |
| `restic-backups-*.timer` | system | daily | Restic backups to NAS `/mnt/backups` + AWS S3 |
| `podman-auto-update.timer` | system | nightly | Updates system quadlets labeled `AutoUpdate=registry` |
| `caddy-image-refresh.timer` | system | monthly | Rebuilds `localhost/caddy-route53:latest` with `--pull=newer` and restarts `caddy.service` only if the image ID changed |

> **Public ingress:** All `*.crussell.io` public routes terminate on **gateway** (`hosts/gateway/caddy.nix`) — bees handles only `*.internal.crussell.io` (plus `*.preview.internal.crussell.io`).

## Operations & Traps

### Updating Caddy Routes

Edit `hosts/bees/caddy/Caddyfile` or snippets under `hosts/bees/caddy/routes/` and deploy `bees`. Backends are written as `@<host>.nebula@:<port>`; `caddy.nix` renders them from `lib/host-meta.nix` (see `lib/fleet.nix`). The `caddy-restart-on-config-change` activation script (`hosts/bees/caddy.nix`) tracks the resolved `/etc/caddy/routes` store path plus SHA-256 hashes of `/etc/caddy/Caddyfile` and `/etc/caddy/Dockerfile` in `/var/lib/caddy-config-generation`, so a deploy **automatically** rebuilds `localhost/caddy-route53:latest` (if the Dockerfile changed), runs `systemctl daemon-reload`, and runs `systemctl try-restart caddy.service`.

A bare `caddy reload` inside the container is **never enough** because the container bind-mounts `/etc/caddy` symlinks at start and retains the old store path until recreated. Manual restart/validation is still needed when:
- Only `hosts/bees/caddy/caddy.container` changed (not tracked by the generation marker — run `daemon-reload` + `restart`).
- `secrets/aws-env.age` rotated (Route53 DNS-01 credentials at `/run/agenix/aws-env`).
- `caddy.service` was stopped (`try-restart` skips stopped units), or you want to verify config syntax explicitly:

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6 '
  sudo systemctl daemon-reload &&
  sudo systemctl restart caddy.service &&
  sudo podman exec systemd-caddy caddy validate --config /etc/caddy/Caddyfile
'
```

### Storage

NFS mounts from `nas` (`192.168.20.31`, option policy in `lib/nfs-mount.nix`):
- `/mnt/media` ← `192.168.20.31:/pool/media`
- `/mnt/photos` ← `192.168.20.31:/pool/photos`
- `/mnt/backups` ← `192.168.20.31:/pool/backups` (automount)

### Beszel (resource monitoring)

- **Hub:** `beszel.service` on `127.0.0.1:8091` → `https://beszel.internal.crussell.io` (PocketBase SQLite in `/var/lib/beszel`).
- **Agents:** `modules/beszel-agent.nix` runs on `bees`, `bee`, `nas`, and `gateway`, connecting out over Nebula WebSocket (`DISABLE_SSH=true`, no inbound port) using `secrets/beszel-agent-env.age` (`KEY` + `TOKEN`).
- **Token rotation:** create a new token in Hub UI → Settings → Tokens, re-encrypt `secrets/beszel-agent-env.age` ([secrets/README.md](../../secrets/README.md)), and redeploy all four hosts.

### Other Traps & Quick Checks

- **Never override quadlet units with bare `systemd.services.<name>`:** NixOS writes a top-level stub that shadows `/run/systemd/generator/<name>.service` and breaks `systemctl restart`. Use `overrideStrategy = "asDropin"` (like `zot.service`) or put `[Unit]` lines in the `.container` file (like `immich-server` and `openobserve`).
- **GPU VRAM exclusivity:** `llama-server@*` and `comfyui` share the 64 GB BIOS VRAM reservation — stop one before starting the other.
- **Quick health check:**
  ```bash
  ssh -o IdentitiesOnly=yes crussell@10.10.0.6 '
    systemctl status caddy ntfy-sh beszel linkding papra jellyfin sonarr radarr prowlarr qbittorrent immich-server openobserve zot --no-pager -n 0
    sudo podman ps
  '
  ```

## Source Files

All paths are relative to `hosts/bees/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, E610 networking, cert freshness check, Caddy `OnFailure` drop-in
- `disk-config.nix` — NVMe disk layout
- `caddy.nix` + `caddy/` — internal Caddy quadlet, Dockerfile, Caddyfile, route snippets, auto-restart activation
- `media-services.nix` + `media/` — media stack quadlets (`jellyfin`, `sonarr`, `radarr`, `prowlarr`, `qbittorrent`)
- `services.nix` + `services/` — Papra quadlet
- `system-bubblebox/` — per-host system-scope bubblebox overlay (inherits `hosts/system-bubblebox/` direct-exec binaries, manages `linkding.container` rootful quadlet and `/var/lib/linkding/data`)
- `immich-native.nix`, `immich-quadlet.nix` + `immich/` — Immich stack + nightly `pg_dump`
- `kaneo.nix` + `kaneo/` — Kaneo PM stack + nightly `pg_dump`
- `chex-mix-timer.nix` + `chex-mix-timer/` — Chex Mix Timer PWA stack + secret-sync
- `ntfy.nix`, `nsfw-suite.nix`, `beszel.nix`, `harmonia.nix` — native host services
- `openobserve.nix` + `openobserve/` — central log search
- `zot-registry.nix` + `zot/` — Nebula-only OCI registry (`zot.container`, `zot-config.json`)
- `comfyui.nix`, `llama-server.nix` — on-demand Strix Halo GPU workloads
- `e610-watchdog.nix` — Intel E610 NIC link watchdog
- `forgejo-runner.nix` — `nix-host` Forgejo Actions runner
- `forgejo-backup-pull.nix` — nightly rsync pull of gateway Forgejo dumps
- `podman-auto-update.nix`, `backup.nix` — quadlet auto-updates and Restic backup
- **Shared modules (`modules/`):** `base-server.nix`, `ai-harnesses.nix`, `sagent.nix`, `paseo.nix`, `forgery.nix`, `quadview.nix`, `nebula-client.nix`, `beszel-agent.nix`, `vector-log-shipper.nix`, `wol-enable.nix`, `freshness-checks.nix`
