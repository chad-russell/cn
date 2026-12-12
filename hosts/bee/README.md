# bee — dev server + Nebula lighthouse

Dev host running the local Nebula lighthouse, Hermes Agent, dsh web UI, and rootless user quadlets. See [AGENTS.md](../../AGENTS.md) for fleet rules and change workflow, and [docs/service-map.md](../../docs/service-map.md) for the full route map.

## Host Details

| Field | Value |
| --- | --- |
| **Role** | Dev server, local Nebula lighthouse, agent/quadlet host |
| **LAN IP** | `192.168.20.105` |
| **Nebula IP** | `10.10.0.12` (client); `10.10.0.1` (local lighthouse, UDP `4243`) |
| **OS** | NixOS 26.11 |
| **Hardware** | AMD Ryzen 7 7840HS (8C/16T), 27 GB RAM, 1 TB NVMe, 1 GbE |
| **Runtime** | Podman only (no Docker daemon) |
| **SSH** | `ssh -o IdentitiesOnly=yes crussell@10.10.0.12` (LAN fallback `192.168.20.105`) |
| **Deploy** | `nix run .#deploy -- bee` (run from `bees`) |

## Running Services & Ports

| Unit | Scope | Bind / Port | Purpose & Operational Notes |
| --- | --- | --- | --- |
| `nebula@homelab.service` | system | `10.10.0.12` (UDP `4242`) | Nebula overlay client |
| `nebula@lighthouse.service` | system | `10.10.0.1` (UDP `4243`) | Local LAN discovery lighthouse (`tun.disable = true`; certs in `/etc/nebula-lh/`) |
| `hermes-agent.service` | system | outbound (Discord) | Hermes Agent gateway (`crussell:users`, supplementary `hermes`; state `/var/lib/hermes/.hermes`; built-in `MEMORY.md`/`USER.md` scratchpad; Discord `#general` + DMs; daily `hermes-checkpoints-prune.timer` at `04:41`) |
| `hermes-serve.service` | system | `10.10.0.12:9119` | Hermes JSON-RPC/WebSocket API over Nebula for desktop/mobile remote clients (basic-auth plugin); since v1.0 it relays each client session to `hermes-agent.service` |
| `dsh-web.service` + `dsh-web-proxy.socket` | system | `127.0.0.1:3080` → `10.10.0.12:3080` | DeepSeek Harness web UI (`dsh.internal.crussell.io`, relay `:3443`); default model `zai-coding/glm-5.3`; `DSH_HOME=/var/lib/dsh` is a local git repo (commit config edits in place; runtime state gitignored, restic-backed) |
| `artifacts-server.service` | system | `10.10.0.12:8910` | Static artifact host (`artifacts.internal.crussell.io`); serves `~/artifacts` + catalog + `/-/delete`, `/-/reindex`, `/-/health`; keep-forever retention, restic-backed |
| `sweatshop.service` | user (`crussell`) | `10.10.0.12:3330` | Sweatshop web app (`sweatshop.internal.crussell.io`) + Host-header sandbox previews (`*.preview.internal.crussell.io`); CI-built zot image `sweatshop/app:main`; state `~/sweatshop-data` with `23:05` `sweatshop-db-snapshot.timer` (`VACUUM INTO`) |
| `sweatshop-podman-api.socket` | user (`crussell`) | `10.10.0.12:8750` | Socket-activated rootless Podman API for sweatshop sandboxes (Nebula firewall restricted to `10.10.0.12/32`) |
| `hindsight.service` | user (`crussell`) | `10.10.0.12:8888` (API/MCP), `:9999` (UI) | Agent-memory server (`hindsight.internal.crussell.io`, `hindsight-ui.internal.crussell.io`); local BGE embeddings + MiniLM reranker, OpenRouter `deepseek/deepseek-v4-flash` extraction; embedded pg0 in volume `hindsight-data`; UI gated by `HINDSIGHT_CP_ACCESS_KEY`; policy `~/.hindsight/coding-agent.json` |
| `filebrowser.service` | user (`crussell`) | `10.10.0.12:8093` | FileBrowser Quantum (`files.internal.crussell.io`); state `~/filebrowser/data` |
| `comfylab.service` | user (`crussell`) | `10.10.0.12:3350` | Mobile ComfyUI front-end (`comfylab.internal.crussell.io`); CI-built zot image `comfylab/app:main`; state `~/comfylab-data` (incl. restricted SSH key for bees ComfyUI power toggle) |
| `tastyquant-{desk,site,gateway,market}.service` | user (`crussell`) | `:3320` (desk), `:8808` (site), `127.0.0.1:8810` (gw), `:8811` (mkt) | Options quant desk (`trades.internal.crussell.io`); CI-built zot image `tastyquant/app:main`; state `~/tastyquant-data`; weekday timers `tastyquant-{scan,capture,sweep}` (`10:15`, `17:10`, `17:35` ET) |
| `t3code-nix.service` | user (`crussell`) | `127.0.0.1:3773` | Headless T3 Code server (`modules/ai-harnesses.nix`); skips start if `:3773` is already bound |
| `sagent.service` | user (`crussell`) | `10.10.0.12:7474` | `sagent` HTTP/SSE API server and web UI (`sagent-bee.internal.crussell.io`, `modules/sagent.nix`) |
| `quadview.service` | user (`crussell`) | `10.10.0.12:7476` | `quadview` Podman/Quadlet/systemd dashboard and HTTP/SSE API (`quadview-bee.internal.crussell.io`, `modules/quadview.nix`) |
| `forgejo-runner-bee.service` | system | outbound (`git.crussell.io`) | Forgejo Actions runner (`seddit-rust:host`, `ubuntu-latest:host`; supplementary `podman` group) |
| `server-bubblebox-apply.service` + `server-bubblebox-check.timer` | user (`crussell`) | on switch/boot + daily | Auto-applies deployed `hosts/server-bubblebox/` profile + lock and checks for drift/CI updates (`modules/bubblebox-host.nix`) |
| `wol-watch.timer` | system | timer every 2 min | Pings `bees`/`nas` LAN IPs; sends WoL magic packets after 3 consecutive misses (~6 min) |
| `beszel-agent.service` | system | outbound WebSocket | Host metrics pushed to `beszel.internal.crussell.io` (no inbound port) |
| `vector.service` | system | outbound (`10.10.0.6:5080`) | Journald → OpenObserve log shipper |
| `restic-backups-*.timer` | system | daily | Restic backups to NAS `/mnt/backups` + AWS S3 (`backup.nix`) |
| `podman-auto-update.timer` | user (`crussell`) | nightly | Updates rootless quadlets labeled `AutoUpdate=registry` |
| `tailscaled.service` | system | on-demand | Tailscale (not enabled at boot) |

> **Non-Nix user unit:** `purlinens.service` (`10.10.0.12:3002`, checkout `~/purlinens`) is proxied at `purlinens-preview.crussell.io` by gateway Caddy.

## Operations & Traps

- **Rootless user quadlets:** `sweatshop`, `hindsight`, `filebrowser`, `comfylab`, and `tastyquant-*` run in `crussell`'s user manager (linger enabled). Operate them over root SSH with:
  ```bash
  systemctl --machine=crussell@.host --user <status|restart|...> <unit>
  ```
- **Local agent-shell `sudo`:** `PATH` in local agent shells lacks `/run/wrappers/bin`, so bare `sudo` resolves to the unwrapped store binary and fails with a setuid error. Always call `/run/wrappers/bin/sudo`.
- **Self-deploy bounce:** Activating a new generation on `bee` can restart services hosting the active session. Use `~/Code/cn/scripts/deploy.sh bee` (schedules activation via `systemd-run` over root SSH); see [docs/change-workflow.md](../../docs/change-workflow.md).
- **Primary group rule for rootless podman:** Services that spawn rootless podman as `crussell` (`hermes-agent`, `hermes-serve`) must keep primary `Group = "users"` and put `hermes` in `SupplementaryGroups`, or `newuidmap`/`newgidmap` fails with exit 125.
- **HERMES_HOME must not be group-writable:** `/var/lib/hermes/.hermes` is `2750`, not the hermes-agent module's `2770` — `hosts/bee/hermes.nix` overrides both the module's tmpfiles rule and the `chmod` in its activation. Hermes refuses to drive a gateway whose state directory is group-writable, and that one check backs `hermes chat`, the desktop's SSH attach, and the relay inside `hermes-serve`. When remote clients connect over HTTP and drop on the WebSocket (code 4513), check `session_relay.state` on `http://10.10.0.12:9119/api/status` and the directory's mode.
- **WoL watcher during planned maintenance:** Stop `wol-watch.timer` before deliberately shutting down `bees` or `nas`, or `bee` will wake them back up ~6 minutes later.
- **Home-directory layout:** Nothing ad-hoc under `~crussell` — see [docs/home-directory-layout.md](../../docs/home-directory-layout.md).

## Source Files

All paths are relative to `hosts/bee/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, local Nebula lighthouse, Hermes Agent (`hermes-agent`, `hermes-serve`, checkpoint prune), `bubblebox-pkgs-nightly`
- `disk-config.nix` — NVMe disk layout
- `backup.nix` — Restic backup to NAS + S3
- `tailscale.nix` — on-demand Tailscale
- `bubblebox/` — bee-specific bubblebox overlay (inherits `hosts/server-bubblebox/`, adds `filebrowser` rootless quadlet + state dir)
- `sweatshop.nix` + `sweatshop/` — Sweatshop rootless quadlet + nightly SQLite `VACUUM INTO` snapshot
- `hindsight.nix` + `hindsight/` — Hindsight agent-memory quadlet + coding-agent policy
- `artifacts.nix` + `artifacts-server.py` — static artifact server + catalog API
- `comfylab.nix` + `comfylab/` — ComfyLab rootless quadlet
- `tastyquant.nix` + `tastyquant-quadlets/` — tastyquant quadlets + weekday timers
- `podman-auto-update.nix` — nightly rootless quadlet auto-update
- `forgejo-runner.nix` — Forgejo Actions runner
- `wol-watch.nix` — WoL watcher for `bees`/`nas`
- **Shared modules (`modules/`):** `base-server.nix`, `ai-harnesses.nix`, `sagent.nix`, `forgery.nix`, `quadview.nix`, `dsh.nix`, `nebula-client.nix`, `beszel-agent.nix`, `vector-log-shipper.nix`, `sweatshop-sandbox-host.nix`, `freshness-checks.nix`
