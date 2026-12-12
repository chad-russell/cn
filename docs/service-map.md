# Homelab Service Map

Single lookup table for every public route, internal route, and non-HTTP overlay infrastructure service across the fleet. Derived from live Nix and Caddy configuration; where this page and code disagree, the config files win.

- **Public ingress (`*.crussell.io`):** DNS resolves to `gateway` (`178.156.171.212`), where native NixOS Caddy terminates TLS via Let's Encrypt HTTP-01 and proxies to backends over Nebula.
- **Internal ingress (`*.internal.crussell.io` + deeper wildcards):** DNS resolves to `bees` (`10.10.0.6`), where the Caddy quadlet terminates TLS via Route53 DNS-01 wildcard certs and proxies to local or Nebula backends (bypassing `gateway`).

## 1. Public Routes (`*.crussell.io`)

| Hostname | Backend Host & Port | Unit | Config File | Notes |
| --- | --- | --- | --- | --- |
| `homeassistant.crussell.io` | `homeassistant` (`10.10.0.51:8123`) | HAOS core | `hosts/gateway/caddy.nix` | Direct over Nebula (`10.10.0.2` in HA `trusted_proxies`) |
| `jellyfin.crussell.io` | `bees` (`10.10.0.6:8096`) | `jellyfin.service` (quadlet) | `hosts/gateway/caddy.nix`, `hosts/bees/media-services.nix` | Media server |
| `photos.crussell.io` | `bees` (`10.10.0.6:2283`) | `immich-server.service` (quadlet) | `hosts/gateway/caddy.nix`, `hosts/bees/immich-quadlet.nix` | Immich photo server |
| `datenight.crussell.io` | `bees` (`10.10.0.6:7890`) | `datenight.service` | `hosts/gateway/caddy.nix`, `hosts/bees/datenight.nix` | Date Night restaurant picker |
| `chex-mix-timer.crussell.io` | `bees` (`10.10.0.6:8732`) | `chex-mix-timer-frontend.service` (quadlet) | `hosts/gateway/caddy.nix`, `hosts/bees/chex-mix-timer.nix` | Holiday party-timer PWA (Web Push via backend + Redis) |
| `kaneo.crussell.io` | `bees` (`10.10.0.6:5173`) | `kaneo.service` (quadlet) | `hosts/gateway/caddy.nix`, `hosts/bees/kaneo.nix` | Kaneo PM (app auth, WebSockets) |
| `glen.crussell.io` | `gateway` (static `/srv/glen-site`) | `caddy.service` | `hosts/gateway/caddy.nix` | Static Google OAuth branding + privacy policy |
| `noms.crussell.io` | `bees` (`10.10.0.6:3097`); `/design/*` static `/srv/noms` on `gateway` | app on `bees` (non-Nix) + `caddy.service` | `hosts/gateway/caddy.nix` | Noms food planner (app auth); `/design/*` static on `gateway` |
| `purlinens-preview.crussell.io` | `bee` (`10.10.0.12:3002`) | `purlinens.service` (user unit, non-Nix) | `hosts/gateway/caddy.nix` | Pürlin site rebuild preview (`~/purlinens`) |
| `git.crussell.io` | `gateway` (`127.0.0.1:3000`) | `forgejo.service` | `hosts/gateway/caddy.nix`, `hosts/gateway/forgejo.nix` | Forgejo Git forge (Git SSH on `:2222`) |

## 2. Internal Routes (`*.internal.crussell.io` & Sub-Wildcards)

| Hostname | Backend Host & Port | Unit | Config File |
| --- | --- | --- | --- |
| `artifacts.internal.crussell.io` | `bee` (`10.10.0.12:8910`) | `artifacts-server.service` | `hosts/bees/caddy/routes/internal/artifacts.caddy`, `hosts/bee/artifacts.nix` |
| `beszel.internal.crussell.io` | `bees` (`127.0.0.1:8091`) | `beszel.service` | `hosts/bees/caddy/routes/internal/beszel.caddy`, `hosts/bees/beszel.nix` |
| `bubblebox.internal.crussell.io` | `bees` (static `/var/lib/bubblebox-cache`) | `caddy.service` | `hosts/bees/caddy/routes/internal/bubblebox.caddy`, `hosts/bees/caddy.nix` |
| `comfylab.internal.crussell.io` | `bee` (`10.10.0.12:3350`) | `comfylab.service` (user quadlet) | `hosts/bees/caddy/routes/internal/comfylab.caddy`, `hosts/bee/bubblebox/profile.toml` |
| `dsh.internal.crussell.io` | `bee` (`10.10.0.12:3080`) | `dsh-web.service` + `dsh-web-proxy.socket` | `hosts/bees/caddy/routes/internal/services.caddy`, `modules/dsh.nix` |
| `dsh.internal.crussell.io:3443` | `bee` (`https://10.10.0.12:3443`) | `dsh-web.service` (dsh-relay) | `hosts/bees/caddy/Caddyfile`, `modules/dsh.nix` |
| `files.internal.crussell.io` | `bee` (`10.10.0.12:8093`) | `filebrowser.service` (user quadlet) | `hosts/bees/caddy/routes/internal/services.caddy`, `hosts/bee/bubblebox/profile.toml` |
| `forgery.internal.crussell.io` | `bees` (`10.10.0.6:7475`) | `forgery.service` (user) | `hosts/bees/caddy/routes/internal/forgery.caddy`, `modules/forgery.nix` |
| `hindsight.internal.crussell.io` | `bee` (`10.10.0.12:8888`) | `hindsight.service` (user quadlet) | `hosts/bees/caddy/routes/internal/hindsight.caddy`, `hosts/bee/bubblebox/profile.toml` |
| `hindsight-ui.internal.crussell.io` | `bee` (`10.10.0.12:9999`) | `hindsight.service` (user quadlet) | `hosts/bees/caddy/routes/internal/hindsight.caddy`, `hosts/bee/bubblebox/profile.toml` |
| `jellyfin.internal.crussell.io` | `bees` (`127.0.0.1:8096`) | `jellyfin.service` (quadlet) | `hosts/bees/caddy/routes/internal/media.caddy`, `hosts/bees/media-services.nix` |
| `linkding.internal.crussell.io` | `bees` (`127.0.0.1:30080`) | `linkding.service` (quadlet) | `hosts/bees/caddy/routes/internal/services.caddy`, `hosts/bees/services.nix` |
| `logs.internal.crussell.io` | `bees` (`10.10.0.6:5080`) | `openobserve.service` (quadlet) | `hosts/bees/caddy/routes/internal/logs.caddy`, `hosts/bees/openobserve.nix` |
| `nix-cache.internal.crussell.io` | `bees` (`127.0.0.1:5001`) | `harmonia.socket` + `harmonia.service` | `hosts/bees/caddy/routes/internal/nix-cache.caddy`, `hosts/bees/harmonia.nix` |
| `nsfw.internal.crussell.io` | `bees` (`127.0.0.1:8097`) | `nsfw-suite.service` | `hosts/bees/caddy/routes/internal/services.caddy`, `hosts/bees/nsfw-suite.nix` |
| `ntfy.internal.crussell.io` | `bees` (`127.0.0.1:8090`) | `ntfy-sh.service` | `hosts/bees/caddy/routes/internal/services.caddy`, `hosts/bees/ntfy.nix` |
| `papra.internal.crussell.io` | `bees` (`127.0.0.1:30083`) | `papra.service` (quadlet) | `hosts/bees/caddy/routes/internal/services.caddy`, `hosts/bees/services.nix` |
| `prowlarr.internal.crussell.io` | `bees` (`127.0.0.1:9696`) | `prowlarr.service` (quadlet) | `hosts/bees/caddy/routes/internal/media.caddy`, `hosts/bees/media-services.nix` |
| `qbittorrent.internal.crussell.io` | `bees` (`127.0.0.1:8080`) | `qbittorrent.service` (quadlet) | `hosts/bees/caddy/routes/internal/media.caddy`, `hosts/bees/media-services.nix` |
| `quadview.internal.crussell.io`, `quadview-bees.internal.crussell.io` | `bees` (`10.10.0.6:7476`) | `quadview.service` (user) | `hosts/bees/caddy/routes/internal/quadview.caddy`, `modules/quadview.nix` |
| `quadview-bee.internal.crussell.io` | `bee` (`10.10.0.12:7476`) | `quadview.service` (user) | `hosts/bees/caddy/routes/internal/quadview.caddy`, `modules/quadview.nix` |
| `radarr.internal.crussell.io` | `bees` (`127.0.0.1:7878`) | `radarr.service` (quadlet) | `hosts/bees/caddy/routes/internal/media.caddy`, `hosts/bees/media-services.nix` |
| `sagent.internal.crussell.io`, `sagent-bees.internal.crussell.io` | `bees` (`10.10.0.6:7474`) | `sagent.service` (user) | `hosts/bees/caddy/routes/internal/sagent.caddy`, `modules/sagent.nix` |
| `sagent-bee.internal.crussell.io` | `bee` (`10.10.0.12:7474`) | `sagent.service` (user) | `hosts/bees/caddy/routes/internal/sagent.caddy`, `modules/sagent.nix` |
| `sonarr.internal.crussell.io` | `bees` (`127.0.0.1:8989`) | `sonarr.service` (quadlet) | `hosts/bees/caddy/routes/internal/media.caddy`, `hosts/bees/media-services.nix` |
| `sweatshop.internal.crussell.io` | `bee` (`10.10.0.12:3330`) | `sweatshop.service` (user quadlet) | `hosts/bees/caddy/routes/internal/sweatshop.caddy`, `hosts/bee/sweatshop.nix` |
| `trades.internal.crussell.io` | `bee` (`10.10.0.12:3320`) | `tastyquant-desk.service` (user quadlet) | `hosts/bees/caddy/routes/internal/services.caddy`, `hosts/bee/tastyquant.nix` |
| `wankbank.internal.crussell.io`, `spankbank.internal.crussell.io` | `bees` (`127.0.0.1:3098`) | quadlet on `bees` (non-Nix) | `hosts/bees/caddy/routes/internal/services.caddy` |
| `pv-*.preview.internal.crussell.io` | `bees` (`10.10.0.6:7080`) | `preview-caddy` (user, `preview` CLI) | `hosts/bees/caddy/Caddyfile`, `hosts/bees/caddy/routes/preview/preview-cli.caddy` |
| `*.preview.internal.crussell.io` | `bee` (`10.10.0.12:3330`) | `sweatshop.service` (user quadlet) | `hosts/bees/caddy/Caddyfile`, `hosts/bees/caddy/routes/preview/sweatshop-previews.caddy` |
| `*.podploy.internal.crussell.io` | `bees` (`10.10.0.6:7080`) | podploy listener on `bees` (non-Nix) | `hosts/bees/caddy/Caddyfile` |

## 3. Non-HTTP & Overlay Infrastructure

| Service | Host & Endpoint | Unit | Config File | Purpose / Notes |
| --- | --- | --- | --- | --- |
| Nebula public lighthouse + relay | `gateway` (`178.156.171.212:4242/udp`, `10.10.0.2`) | `nebula@homelab.service` | `hosts/gateway/configuration.nix` | Public mesh discovery and NAT relay (`10.10.0.0/24`) |
| Nebula local lighthouse | `bee` (`192.168.20.105:4243/udp`, `10.10.0.1`) | `nebula@lighthouse.service` | `hosts/bee/configuration.nix` | LAN discovery-only lighthouse (`tun.disable = true`) |
| Nebula overlay clients | `bee` (`.12`), `bees` (`.6`), `nas` (`.3`), `think` (`.10`), `homeassistant` (`.51`), `phone` (`.11`) | `nebula@homelab.service` | `modules/nebula-client.nix`, `lib/host-meta.nix` | Encrypted overlay mesh; prefers LAN `192.168.20.0/24` |
| NFSv4 storage exports | `nas` (`192.168.20.31:2049/tcp`) | `nfs-server.service` | `hosts/nas/nfs-exports.nix` | Exports `/pool/{media,photos,backups,surveillance}` to `192.168.20.0/24` |
| SMB file shares | `nas` (`192.168.20.31:445/tcp`) | `samba-smbd.service` | `hosts/nas/samba.nix` | Guest shares (`media`, `photos`, `backups`, `surveillance`) + Avahi/WSDD |
| RustFS S3 object store | `nas` (`10.10.0.3:9000/tcp`, Nebula-only) | `rustfs.service` (quadlet) | `hosts/nas/rustfs.nix` | Shared S3 store on `/pool/rustfs`; holds OpenObserve parquet logs (`openobserve` bucket) |
| zot OCI registry | `bees` (`10.10.0.6:5000/tcp`, Nebula-only) | `zot.service` (quadlet) | `hosts/bees/zot-registry.nix` | Plain-HTTP OCI registry over WireGuard for CI-built images (`sweatshop`, `comfylab`, `tastyquant`) |
| `llama.cpp` inference server | `bees` (`10.10.0.6:8888/tcp`, on-demand) | `llama-server@<model>.service` | `hosts/bees/llama-server.nix` | OpenAI-compatible Strix Halo Vulkan RADV LLM server (mutually exclusive with ComfyUI) |
| ComfyUI server | `bees` (`10.10.0.6:8188/tcp`, on-demand) | `comfyui.service` | `hosts/bees/comfyui.nix` | Strix Halo ROCm image/video generation API (mutually exclusive with `llama-server`) |
| Hermes Serve API | `bee` (`10.10.0.12:9119/tcp`, Nebula-only) | `hermes-serve.service` | `hosts/bee/hermes.nix` | JSON-RPC/WebSocket API for remote Hermes clients (username/password sign-in): the `think` Hermes Desktop app ([Remote machine](../hosts/think/README.md#hermes-desktop)) and mobile |
| Sweatshop Podman API | `bee` (`10.10.0.12:8750`), `bees` (`10.10.0.6:8750`) | `sweatshop-podman-api.socket` (user) | `modules/sweatshop-sandbox-host.nix` | Rootless Podman API for sandboxes; Nebula firewall allows only `10.10.0.12/32` |
| Forgejo Git-over-SSH | `gateway` (`178.156.171.212:2222/tcp`) | `forgejo.service` | `hosts/gateway/forgejo.nix` | Built-in public-key-only Git SSH server (`git@git.crussell.io`) |
| Beszel monitoring agents | `bees`, `bee`, `nas`, `gateway` → `beszel.internal.crussell.io` | `beszel-agent.service` | `modules/beszel-agent.nix` | Outbound WebSocket push (`DISABLE_SSH=true`, no inbound port) |
| Vector → OpenObserve logs | `bees`, `bee`, `nas`, `gateway` → `http://10.10.0.6:5080` | `vector.service` | `modules/vector-log-shipper.nix` | Ships fleet journald + container logs as gzipped JSON (256 MiB disk buffer) |
| Off-box `bees` watch | `gateway` → `10.10.0.6` → Discord `#infra` | `bees-watch.timer` | `hosts/gateway/bees-watch.nix` | Pings `bees` every 2m; alerts Discord webhook after 3 consecutive misses |
| Wake-on-LAN watcher | `bee` → `bees`/`nas` LAN | `wol-watch.timer` | `hosts/bee/wol-watch.nix` | Pings `bees`/`nas` every 2m; sends WoL magic packets after 3 misses |
