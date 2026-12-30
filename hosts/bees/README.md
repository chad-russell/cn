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
| `caddy.service` | system (native NixOS, `caddy.withPlugins`) | `:80`, `:443`; admin `127.0.0.1:2020` | Internal Caddy with Route53 DNS-01 wildcard certs (`*.internal.crussell.io`, `*.preview.internal.crussell.io`); also serves `/var/lib/bubblebox-cache`; state in `/var/lib/caddy` |
| `beszel.service` | system | `127.0.0.1:8091` | Beszel monitoring hub (`beszel.internal.crussell.io`) |
| `nsfw-suite.service` | system | `127.0.0.1:8097` | Private image suite (`nsfw.internal.crussell.io`; code at `~/nsfw-suite`) |
| `linkding.service` | quadlet | `127.0.0.1:30080 -> 9090` | Bookmark manager (`linkding.internal.crussell.io`; managed via `hosts/bees/system-bubblebox/`) |
| `papra.service` | quadlet | `127.0.0.1:30083 -> 1221` | Document manager (`papra.internal.crussell.io`; managed via `hosts/bees/system-bubblebox/`) |
| `excalidraw.service` | quadlet | `127.0.0.1:30090 -> 80` | Stock Excalidraw editor (`excalidraw.internal.crussell.io`; browser-local drawings, no server state; managed via `hosts/bees/system-bubblebox/`) |
| `excalidraw-canvas.service` | quadlet | `127.0.0.1:30091 -> 3000` | Agent-driven Excalidraw canvas ([mcp_excalidraw](https://github.com/yctimlin/mcp_excalidraw) canvas server: UI + REST + WebSocket; `excalidraw-canvas.internal.crussell.io`; state in `/var/lib/excalidraw-canvas`; no built-in auth, internal-only; see the `excalidraw` skill) |
| `sillytavern.service` | quadlet | `127.0.0.1:30092 -> 8000` | SillyTavern LLM frontend (`sillytavern.internal.crussell.io`; state in `/var/lib/sillytavern`; no built-in auth, internal-only; managed via `hosts/bees/system-bubblebox/`) |
| `kaneo.service` + `kaneo-postgres.service` | quadlets | `10.10.0.6:5173` (bridge `kaneo.network`) | Project management (public via gateway `kaneo.crussell.io`; daily `kaneo-db-dump.timer`; see [docs/kaneo/](../../docs/kaneo/README.md)) |
| `harmonia.socket` + `harmonia.service` | system | `127.0.0.1:5001` | Signed Nix binary cache (`nix-cache.internal.crussell.io`; priority `30`; port `5001` because `zot` holds `5000`) |
| `zot.service` | quadlet | `10.10.0.6:5000` | Nebula-only OCI registry for CI-built images (`comfylab/app`, `tastyquant/app`) |
| `jellyfin.service` | quadlet | `127.0.0.1:8096`, `10.10.0.6:8096` | Media server (`jellyfin.crussell.io` via gateway + `jellyfin.internal.crussell.io`) |
| `sonarr.service` | quadlet | `:8989` | TV automation (`sonarr.internal.crussell.io`) |
| `radarr.service` | quadlet | `:7878` | Movie automation (`radarr.internal.crussell.io`) |
| `prowlarr.service` | quadlet | `:9696` | Indexer manager (`prowlarr.internal.crussell.io`) |
| `qbittorrent.service` | quadlet | `:8080` (UI), `:51413` (P2P) | Torrent client (`qbittorrent.internal.crussell.io`) |
| `immich-server.service` | quadlet | `Network=host` (`:2283`) | Photo server (public via gateway `photos.crussell.io`; UID/GID `991:993`, `GroupAdd=992,985`; see [docs/immich/](../../docs/immich/README.md)) |
| `immich-machine-learning.service` | quadlet | `127.0.0.1:3003` | Immich ML worker (loopback-only, no auth) |
| `postgresql.service` + `redis-immich.service` | system | Unix sockets | Native Postgres 17 + Redis for Immich; nightly `immich-db-dump.timer` → `/mnt/photos/backups` |
| `llama-server@<model>.service` | system (on-demand) | `:8888` (`10.10.0.6:8888`) | Strix Halo Vulkan RADV `llama.cpp` OpenAI API (`/var/lib/llama/models/<model>.gguf`; **do not run concurrently with ComfyUI**) |
| `comfyui.service` | system (on-demand) | `:8188` (`10.10.0.6:8188`) | Strix Halo ROCm ComfyUI (also remotely toggled by bee's ComfyLab via restricted SSH key; **do not run concurrently with `llama-server`**) |
| `paseo.service` | user (`crussell`) | `127.0.0.1:6767`, `10.10.0.6:6767` | Paseo coding-agent daemon and bundled web UI (`paseo.internal.crussell.io`, `paseo-bees.internal.crussell.io`, Nebula-only, relay off, no password, `modules/paseo.nix`) |
| `wankbank.service` | user quadlet (`crussell`) | `127.0.0.1:3098 -> 3000` | Private video catalog (`wankbank.internal.crussell.io`, `spankbank.internal.crussell.io`; managed via `hosts/bees/bubblebox/profile.toml`) |
| `yewnork.service` | user quadlet (`crussell`) | `127.0.0.1:3099 -> 3001` | Yew Nork town simulation game (`yewnork.internal.crussell.io`; no auth, internal-only; push to `chad/yewnork` `main` deploys it; state in `~/.local/share/yewnork`; managed via `hosts/bees/bubblebox/profile.toml`) |
| `forgejo-runner-bees.service` | system | outbound (`git.crussell.io`) | Forgejo Actions runner (`nix-host:host`, runs as `crussell` for CI & deploys) |
| `server-bubblebox-apply.service` + `server-bubblebox-check.timer` | user (`crussell`) | on switch/boot + daily | Auto-applies deployed `hosts/bees/bubblebox/` overlay (inheriting `hosts/server-bubblebox/`) + lock and checks for drift/CI updates (`modules/bubblebox-host.nix`) |
| `bubblebox-mount.service` + `bubblebox-system-apply.service` + `bubblebox-system-check.timer` | system | boot + on switch + daily | Runs `bubblebox --system` (`hosts/bees/system-bubblebox/`, inheriting `hosts/system-bubblebox/`): kernel composefs mounts at `/run/bubblebox/<pkg>`, 0 ms direct-exec symlinks in `/usr/local/bin`, rootful quadlets (`linkding`, `papra`, `excalidraw`, media stack, `kaneo`, `zot`, `immich`), and daily drift/update checks (`modules/bubblebox-host.nix`) |
| `e610-link-watchdog.timer` | system | timer every 2 min | Bounces `enp196s0f1` on 5 missed pings; single warm reboot per episode at 10 misses (Intel E610 firmware wedge mitigation) |
| `gateway-watch.timer` | system | timer every 2 min | Reverse liveness probe for `gateway` (Nebula `10.10.0.2` + `https://git.crussell.io/api/v1/version`); alerts Discord `#infra` after 3 misses (~6 min) |
| `forgejo-dump-pull.timer` | system | nightly | Pulls gateway Forgejo dumps into bees restic scope ([docs/forgejo-backup/](../../docs/forgejo-backup/README.md)) |
| `beszel-agent.service` | system | outbound WebSocket | Local host metrics agent |
| `restic-backups-*.timer` | system | daily | Restic backups to NAS `/mnt/backups` + AWS S3 |
| `podman-auto-update.timer` | system | nightly | Updates system quadlets labeled `AutoUpdate=registry` |

> **Public ingress:** All `*.crussell.io` public routes terminate on **gateway** (`hosts/gateway/caddy.nix`) — bees handles only `*.internal.crussell.io` (plus `*.preview.internal.crussell.io`).

## Operations & Traps

### Updating Caddy Routes

Edit `hosts/bees/caddy/Caddyfile` or snippets under `hosts/bees/caddy/routes/` and deploy `bees`. Backends are written as `@<host>.nebula@:<port>`; `hosts/bees/caddy.nix` renders them into the Nix store (`services.caddy.configFile`), so deploying `bees` triggers an automatic zero-downtime `caddy reload` via `reloadTriggers`.

A full restart is only needed when `secrets/aws-env.age` (Route53 DNS-01 credentials at `/run/agenix/aws-env`) is rotated. To validate the rendered config explicitly on `bees`:

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6 '
  sudo systemctl status caddy.service --no-pager -n 10
  caddy validate --config /etc/caddy/caddy_config --adapter caddyfile
'
```

When `update-flake.yml` bumps nixpkgs's Caddy version, `pkgs.caddy.withPlugins` in `hosts/bees/caddy.nix` needs its `hash` updated (set `lib.fakeHash`, run `nix build .#nixosConfigurations.bees.config.services.caddy.package` on `bees`, paste the new hash).

### Storage

NFS mounts from `nas` (`192.168.20.31`, option policy in `lib/nfs-mount.nix`):
- `/mnt/media` ← `192.168.20.31:/pool/media`
- `/mnt/photos` ← `192.168.20.31:/pool/photos`
- `/mnt/backups` ← `192.168.20.31:/pool/backups` (automount)

### Reclaiming image space

CI pulls, version bumps and decommissions leave images behind that the weekly dangling prune never touches. Don't use `podman image prune -a`: it removes every image without a container, including on-demand ones that are idle (comfyui).

`scripts/podman-images.sh` splits the job in two. `plan` is read-only and writes a manifest with a reason for every image. `apply` deletes exactly the manifest's `remove` lines, after re-checking each image and refusing a manifest written for another host or storage.

```bash
sudo ./scripts/podman-images.sh plan > /tmp/images.plan                  # rootful
./scripts/podman-images.sh plan --rootless > /tmp/images-rootless.plan
```

`plan` proposes only what a rule can justify: untagged leftovers, and old tags of a repository that is still in use or declared. Everything else unused is listed as `review` and kept. That is where judgment belongs, so have an agent do that pass:

> Read `/tmp/images.plan`. For each `review` line, look in this repo (modules, `hosts/`, skills) and on the host for anything that needs the image: an on-demand service (`podman run --rm`), a CI workflow, a skill. Change the line to `remove` only when you can say why nothing needs it, and leave a short note after a `#`. Leave anything doubtful as `review`. Do not run `apply`.

Then read the manifest yourself and run:

```bash
sudo ./scripts/podman-images.sh apply /tmp/images.plan --dry-run
sudo ./scripts/podman-images.sh apply /tmp/images.plan
```

Images that nothing on the host shows an interest in but that are needed (comfyui) go in `scripts/podman-images.keep`. Space comes back over up to 30 days, because of the daily snapshots.

### SillyTavern

- **Backend whitelist:** `config.yaml` in the `/var/lib/sillytavern/config` volume (root-owned state, not repo-managed) must list the Nebula overlay under `privateAddressWhitelist.allowedRanges` (`'10.10.0.0/24'`). Without it the SSRF guard rejects the `llama-server` backend with `Blocked request to private IP address: 10.10.0.6`. Restart `sillytavern.service` after editing.
- **Backend:** the on-demand `llama-server@<model>` unit at `10.10.0.6:8888` (OpenAI-compatible `/v1` — never Ollama mode). Start the model before connecting from the UI.

### Beszel (resource monitoring)

- **Hub:** `beszel.service` on `127.0.0.1:8091` → `https://beszel.internal.crussell.io` (PocketBase SQLite in `/var/lib/beszel`).
- **Agents:** `modules/beszel-agent.nix` runs on `bees`, `bee`, `nas`, and `gateway`, connecting out over Nebula WebSocket (`DISABLE_SSH=true`, no inbound port) using `secrets/beszel-agent-env.age` (`KEY` + `TOKEN`).
- **Token rotation:** create a new token in Hub UI → Settings → Tokens, re-encrypt `secrets/beszel-agent-env.age` ([secrets/README.md](../../secrets/README.md)), and redeploy all four hosts.

### Other Traps & Quick Checks

- **Never override quadlet units with bare `systemd.services.<name>`:** NixOS writes a top-level stub that shadows `/run/systemd/generator/<name>.service` and breaks `systemctl restart`. Use `overrideStrategy = "asDropin"` (like `zot.service`) or put `[Unit]` lines in the `.container` file (like `immich-server`).
- **GPU VRAM exclusivity:** `llama-server@*` and `comfyui` share the 64 GB BIOS VRAM reservation — both units enforce mutual exclusion via `ExecStartPre` guards (refusing to start while the other — or another `llama-server@*` model — is active, which also guards ComfyLab's remote Start button). Stop the active unit before starting the other.
- **Quick health check:**
  ```bash
  ssh -o IdentitiesOnly=yes crussell@10.10.0.6 '
    systemctl status caddy beszel linkding papra jellyfin sonarr radarr prowlarr qbittorrent immich-server zot --no-pager -n 0
    sudo podman ps
  '
  ```

## Source Files

All paths are relative to `hosts/bees/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, E610 networking, cert freshness check
- `disk-config.nix` — NVMe disk layout
- `caddy.nix` + `caddy/` — native NixOS Caddy (`pkgs.caddy.withPlugins` + Route53 DNS-01), Caddyfile, route snippets, zero-downtime reloads
- `bubblebox/` — per-host user-scope bubblebox overlay (inherits `hosts/server-bubblebox/`, manages the `wankbank.container` and `yewnork.container` rootless quadlets and their state under `~/.local/share/`)
- `system-bubblebox/` — per-host system-scope bubblebox overlay (inherits `hosts/system-bubblebox/` direct-exec binaries, manages rootful quadlets for `linkding`, `papra`, `excalidraw`, `sillytavern`, media stack, `kaneo`, `zot`, and `immich`, `/etc/zot/config.json`, and durable state dirs)
- `immich.nix` — Immich host glue (UID/GID reservations, native Postgres/Redis, ML cache tmpfiles, nightly `pg_dump`, and freshness check; quadlets in `system-bubblebox/`)
- `kaneo.nix` — Kaneo agenix secret (`kaneo-env`), nightly `pg_dump`, and freshness check (quadlets in `system-bubblebox/`)
- `nsfw-suite.nix`, `beszel.nix`, `harmonia.nix` — native host services
- `comfyui.nix`, `llama-server.nix` — on-demand Strix Halo GPU workloads
- `e610-watchdog.nix` — Intel E610 NIC link watchdog
- `gateway-watch.nix` — reverse liveness watcher for `gateway` (Nebula + HTTPS → Discord `#infra`)
- `forgejo-runner.nix` — `nix-host` Forgejo Actions runner
- `forgejo-backup-pull.nix` — nightly rsync pull of gateway Forgejo dumps
- `backup.nix` — Restic backup to NAS + S3
- **Shared modules (`modules/`):** `base-server.nix`, `ai-harnesses.nix`, `preview.nix`, `paseo.nix`, `nebula-client.nix`, `podman-auto-update.nix`, `beszel-agent.nix`, `wol-enable.nix`, `freshness-checks.nix`, `liveness-watch.nix`
