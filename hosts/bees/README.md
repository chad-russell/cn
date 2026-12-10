# bees — production server

Every shared, media, and internal service runs here, behind bees's own Caddy for the internal `*.internal.crussell.io` names. The root [AGENTS.md](../../AGENTS.md) holds the rules, the machine registry, and the change workflow; this runbook covers only this host.

## Host Details

- **LAN IP:** `192.168.20.41`
- **Nebula IP:** `10.10.0.6`
- **OS:** NixOS 26.05
- **Hardware:** AMD Ryzen AI MAX+ 395, 16C/32T, ~62 GB RAM, 2 TB NVMe, dual 10GbE
- **Role:** production server and **deploy origin** — every host is built and deployed from bees, and a deploy of `bees` is a direct local switch (no SSH-to-self)
- **SSH:** `ssh -o IdentitiesOnly=yes crussell@10.10.0.6` (deployed as crussell with sudo); LAN fallback `crussell@192.168.20.41`

## Source Files

All paths are relative to `hosts/bees/`; `configuration.nix` imports each module.

- `configuration.nix` — host config
- `disk-config.nix` — bees disk layout
- `caddy.nix` + `caddy/` — Caddy reverse proxy (system podman quadlet): `caddy/Caddyfile`, `caddy/caddy.container`, and the route snippets under `caddy/routes/`
- `media-services.nix` + `jellyfin.container`, `sonarr.container`, `radarr.container`, `prowlarr.container`, `qbittorrent.container` — Jellyfin, Sonarr, Radarr, Prowlarr, qBittorrent
- `services.nix` + `linkding.container`, `papra.container` — linkding, papra
- `immich-quadlet.nix` + `immich-server.container`, `immich-machine-learning.container` — Immich server + ML quadlets (wired at cutover)
- `immich-native.nix` — native postgres + redis-immich + nightly pg_dump + freshness check
- `kaneo.nix` + `kaneo.container` + `kaneo-postgres.container` + `kaneo.network` — Kaneo (kaneo.crussell.io, public via gateway; PM quadlet stack on `5173`; 2.49.0-pinned quadlets + containerized Postgres 16 + nightly pg_dump). Deep-dive: [docs/kaneo/](../../docs/kaneo/README.md)
- `chex-mix-timer.nix` + `chex-mix-timer-{frontend,backend,redis}.container` + `chex-mix-timer.network` — Chex Mix Timer (chex-mix-timer.crussell.io, public via gateway; holiday party-timer PWA, images built by the app repo's GitHub Actions to GHCR and rolled forward by `AutoUpdate=registry`; VAPID keys in `chex-mix-timer-env.age`; app repo `github.com/chad-russell/chex-mix-timer`)
- `ntfy.nix` — ntfy push notifications
- `datenight.nix` + `datenight/` — Date Night restaurant picker
- `beszel.nix` — Beszel monitoring hub (see [Beszel](#beszel-resource-monitoring))
- `openobserve.nix` + `openobserve.container` — central log search (single-node, parquet in RustFS on nas, fed by the fleet-wide Vector shipper; UI at `logs.internal.crussell.io`)
- `zot-registry.nix` + `zot.container` + `zot-config.json` — zot OCI registry at `10.10.0.6:5000` (Nebula-only) serving CI-built images for bee's quadlets (sweatshop, comfylab) and tastyquant; retention policies per repo in `zot-config.json`. It also hosted the thinkpad's Bluefin host image until 2026-12-09; the nightly build service that published it is gone, and the `cn/*` retention policy stays only to age those images out
- `comfyui.nix`, `llama-server.nix` — ComfyUI image/video generation and a llama.cpp inference server (Strix Halo)
- `nsfw-suite.nix` — private image suite (nsfw.internal.crussell.io, `127.0.0.1:8097`)
- `e610-watchdog.nix` — E610 NIC link watchdog
- `forgejo-runner.nix` — Forgejo Actions runner on bees (`nix-host` label) — runs this repo's CI and deploys
- `forgejo-backup-pull.nix` — pulls nightly Forgejo dumps from gateway into restic scope (see [docs/forgejo-backup/](../../docs/forgejo-backup/README.md))
- `podman-auto-update.nix` — nightly podman auto-update for system quadlets
- `backup.nix` — Restic backup to S3

## Live systemd services

- `nebula@homelab.service` — service identity `10.10.0.6`
- `caddy.service` — Podman Quadlet, container name `systemd-caddy`
- `ntfy-sh.service` — port `8090`
- `datenight.service` — port `7890`
- `chex-mix-timer-frontend.service` — podman quadlet, nginx, `8732` (→ gateway)
- `chex-mix-timer-backend.service` — podman quadlet, web-push scheduler, no published port
- `chex-mix-timer-redis.service` — podman quadlet, delayed push queue (AOF, restic-covered volume)
- `linkding.service` — publishes `30080 -> 9090`
- `papra.service` — publishes `30083 -> 1221`
- `openobserve.service` — podman quadlet, OpenObserve central log search on Nebula `10.10.0.6:5080` only → `https://logs.internal.crussell.io` (`openobserve.nix`; OTLP ingest from every host's Vector shipper, parquet in RustFS on nas; runbook = `logs` skill chad/skills)
- `vector.service` — journald→OpenObserve shipper (`modules/vector-log-shipper.nix`)
- `jellyfin.service` — `8096`
- `sonarr.service` — `8989`
- `radarr.service` — `7878`
- `prowlarr.service` — `9696`
- `qbittorrent.service` — Web UI `8080`, torrenting `51413`
- `immich-server.service` — podman quadlet, `2283` (host network)
- `immich-machine-learning.service` — podman quadlet, `127.0.0.1:3003`
- `postgresql.service` — Immich DB
- `redis-immich.service`
- `beszel.service` — Beszel monitoring hub, `127.0.0.1:8091` (8091 not its default 8090, which ntfy uses)

## Storage

- `/mnt/media` from `192.168.20.31:/pool/media`
- `/mnt/photos` from `192.168.20.31:/pool/photos`
- `/mnt/backups` automount from `192.168.20.31:/pool/backups`

## Useful Checks

```bash
ssh -o IdentitiesOnly=yes crussell@192.168.20.41
systemctl status caddy ntfy-sh datenight linkding papra jellyfin sonarr radarr prowlarr qbittorrent immich-server
podman ps
journalctl -u caddy -f
```

## Public Ingress

Public `*.crussell.io` traffic is handled by **Caddy on the gateway** (`hosts/gateway/caddy.nix`), which terminates TLS (Let's Encrypt HTTP-01) and reverse-proxies to each backend over Nebula. Bees is **no longer** on the public path — see [hosts/gateway/README.md](../gateway/README.md).

## Internal Caddy Routes

Bees's Caddy (`hosts/bees/caddy/Caddyfile`) handles **only** `*.internal.crussell.io`-style names, all with the Route53 DNS-challenge wildcard cert: internal hostnames resolve to a private (Nebula) IP, so HTTP-01 can't be used. Public DNS resolves `*.internal.crussell.io` → `10.10.0.6` (bees Nebula), so internal clients reach bees directly over the overlay, bypassing the gateway.

Site blocks in the Caddyfile:

- `*.internal.crussell.io` — every internal service; imports `routes/internal/*.caddy`
- `*.preview.internal.crussell.io` — sweatshop app previews, one subdomain per sandbox (`https://<slug>.preview.internal.crussell.io`, same upstream as sweatshop on bee `10.10.0.12:3330`, which reads the slug from the Host header); imports `routes/preview/*.caddy`
- `*.podploy.internal.crussell.io` — the podploy project, proxied to bees's own Nebula IP on port `7080`
- `dsh.internal.crussell.io:3443` — the dsh-relay management pages

Each deeper wildcard terminates its own cert (same Route53 DNS challenge — one wildcard can't span two label depths).

Route snippets under `hosts/bees/caddy/routes/` (hostnames as matched in each file):

| File | Hostnames |
| --- | --- |
| `internal/services.caddy` | dsh, files, linkding, nsfw, ntfy, papra, spankbank, trades, wankbank |
| `internal/media.caddy` | jellyfin, prowlarr, qbittorrent, radarr, sonarr (internal) |
| `internal/beszel.caddy` | beszel — `beszel.internal.crussell.io` → `127.0.0.1:8091`, incl. WebSocket |
| `internal/logs.caddy` | logs (OpenObserve) |
| `internal/artifacts.caddy` | artifacts (bee's artifact host) |
| `internal/comfylab.caddy` | comfylab (bee) |
| `internal/hindsight.caddy` | hindsight, hindsight-ui (bee) |
| `internal/sweatshop.caddy` | sweatshop (bee), plus `pp-(app\|svc)-*` per-worktree preview stacks → `127.0.0.1:13390` |
| `internal/bubblebox.caddy` | bubblebox |
| `preview/sweatshop-previews.caddy` | `<slug>.preview.internal.crussell.io` sandbox previews |
| `preview/port-previews.caddy` | port-preview hosts under `*.preview.internal` |

## Updating Caddy Routes

Edit repo source files, deploy `bees` to update `/etc/caddy`, then **restart the Caddy container** for changes to take effect. A bare `caddy reload` inside the container is NOT enough: the Caddyfile and routes are NixOS `etc` symlinks, and the podman container bind-mounts them at start — so a deploy repoints the symlink on the host, but the running container keeps the old store path until the container is recreated.

```bash
# from repo root
nix run .#deploy -- bees

ssh -o IdentitiesOnly=yes crussell@10.10.0.6 '
  sudo systemctl restart caddy.service &&
  sudo podman exec systemd-caddy caddy validate --config /etc/caddy/Caddyfile
'
```

The container is named `systemd-caddy` and managed by the `caddy.service` Quadlet.

Caddy's Route53 DNS challenge credentials are managed via agenix (`secrets/aws-env.age`), decrypted at runtime to `/run/agenix/aws-env`. **Bees uses this only for the internal `*.internal.crussell.io` wildcard cert**; the gateway's public ingress uses HTTP-01 and needs no credentials.

## Beszel (resource monitoring)

[Beszel](https://beszel.dev) provides historical + current CPU/memory/disk/network stats across hosts, with a web dashboard and a PocketBase REST API. No Prometheus/Grafana — just a single Go hub binary + SQLite and tiny agent binaries, all from the one nixpkgs `beszel` package.

- **Hub:** native `beszel.service` on bees, `127.0.0.1:8091`, fronted by `beszel.internal.crussell.io` (Caddy route `hosts/bees/caddy/routes/internal/beszel.caddy`). Config: `hosts/bees/beszel.nix`. PocketBase data in `/var/lib/beszel`. REST API at `https://beszel.internal.crussell.io/api/...` (auth required).
- **Agents:** `modules/beszel-agent.nix` is imported by `bees`, `bee`, `nas`, `gateway`. Each agent connects OUT to the hub over the Nebula overlay via WebSocket (`DISABLE_SSH=true` — **no inbound port on any host**), authenticating with a universal token. Runs as its own `beszel-agent` user.
- **Secret:** `secrets/beszel-agent-env.age` holds `KEY=<hub public key>` + `TOKEN=<universal token>` (one env file shared by all agents), created in the hub UI under Settings → Tokens. Owned by `beszel-agent` so the non-root service can read it.
- The NAS agent additionally reports `/pool` (`extraFilesystems`).

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6
systemctl status beszel beszel-agent        # hub + local agent
journalctl -u beszel-agent | grep WebSocket # confirm connection
# agents on other hosts: ssh crussell@10.10.0.12 / .3 ; root@178.156.171.212
```

To rotate the token: create a new one in the hub UI, re-encrypt `secrets/beszel-agent-env.age` (see [secrets/README.md](../../secrets/README.md)), and redeploy all hosts.
