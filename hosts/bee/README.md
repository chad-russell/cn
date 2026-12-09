# bee — dev server + Nebula lighthouse

Dev host running the local Nebula lighthouse, the dsh web UI, and a set of rootless quadlets. The root [AGENTS.md](../../AGENTS.md) holds the rules, the machine registry, and the change workflow; this runbook covers only this host.

## Host Details

- **LAN IP:** `192.168.20.105`
- **Nebula IP:** `10.10.0.12`; also the local Nebula lighthouse `10.10.0.1` (UDP `4243`)
- **OS:** NixOS 26.05
- **Hardware:** AMD Ryzen 7 7840HS, 8C/16T, 27 GB RAM, 1 TB NVMe, 1 GbE
- **Runtime:** podman only (no Docker daemon)
- **SSH:** `ssh -o IdentitiesOnly=yes crussell@10.10.0.12` (deployed as crussell with sudo); LAN fallback `crussell@192.168.20.105`

Deploy with `nix run .#deploy -- bee` from the deploy origin (`bees`).

## Source Files

All paths are relative to `hosts/bee/`; `configuration.nix` imports each module.

- `configuration.nix` — host config + Hermes Agent gateway
- `disk-config.nix`
- `backup.nix` — Restic backup to S3
- `tailscale.nix` — on-demand Tailscale (not enabled at boot)
- `filebrowser.nix` + `filebrowser/` — filebrowser rootless quadlet (10.10.0.12:8093; buzz stack files removed 2026-09-19, D-014)
- `sweatshop.nix` + `sweatshop/` — sweatshop rootless quadlet (10.10.0.12:3330 → sweatshop.internal.crussell.io), running the CI-built zot image `sweatshop/app:main` (image gitops: merge to chad/sweatshop main → bees runner builds → zot → ssh bee pull + `systemctl --user restart sweatshop.service`; sandbox app previews at `https://<slug>.preview.internal.crussell.io` (bees Caddy second wildcard site, Host-based routing in sweatshop); state `~/sweatshop-data`, restic-backed, nightly VACUUM INTO snapshot 23:05)
- `hindsight.nix` + `hindsight/` — hindsight agent-memory quadlet
- `artifacts.nix` + `artifacts-server.py` — static artifact host
- `comfylab.nix` + `comfylab/` — comfylab (rootless quadlet, crussell)
- `tastyquant.nix` + `tastyquant-quadlets/` — tastyquant (trades.internal.crussell.io); the reference pattern for a home-dir deployment checkout
- `podman-auto-update.nix` — nightly podman auto-update for rootless quadlets
- `forgejo-runner.nix` — Forgejo Actions runner on bee (executes CI jobs from git.crussell.io)
- `wol-watch.nix` — WoL watcher: wakes bees/nas when they go dark

Host-wide pieces that live in `modules/`: `dsh.nix` (the dsh web UI) and `ai-harnesses.nix` (agent harness CLIs and the `t3code-nix` user service).

## Running Services

- `nebula@homelab.service` — `10.10.0.12`
- `nebula@lighthouse.service` — local lighthouse `10.10.0.1`, UDP `4243`
- `hermes-agent.service` — Hermes Agent gateway (replaces buzz-acp; see `hosts/bee/configuration.nix`). Runs as `crussell` with full host access (delivery is Discord — the lane model; the legacy Buzz relay path was decommissioned 2026-08-20). Memory: built-in MEMORY.md/USER.md scratchpad (mem0+qdrant retired 2026-11-06 at the fresh-start wipe; codex OAuth + provider keys carried over). The kanban board/dashboard and `hermes-dashboard.service` were retired in the same wipe (`hermes dashboard` can be run transiently if needed).
- `hermes-serve.service` — Hermes JSON-RPC/WebSocket API on Nebula `10.10.0.12:9119` (desktop/mobile remote clients; basic-auth plugin). The WebUI (`hermes-webui.service`, port 8787, `https://hermes.internal.crussell.io`) was retired 2026-09-01 — desktop + Discord are the only chat surfaces.
- filebrowser (rootless quadlet, crussell user units) — web file manager on `10.10.0.12:8093` (`hosts/bee/filebrowser.nix`, 2026-09-19; replaced a manually-run container).
- `sweatshop.service` (rootless quadlet, crussell user units) — TanStack Start app on `10.10.0.12:3330` → `https://sweatshop.internal.crussell.io`; sandbox previews at `https://<slug>.preview.internal.crussell.io`. CI deploys the zot image `sweatshop/app:main`; state `~/sweatshop-data` is restic-covered with a 23:05 consistent db snapshot. The old app, rustfs skills sidecar, and harness network retired 2026-11; repo `chad/sweatshop-legacy` and checkout `~/sweatshop-old` preserve its data.
- `hindsight.service` (rootless quadlet, crussell user units) — agent-memory server `ghcr.io/vectorize-io/hindsight:latest` (`hosts/bee/hindsight.nix`, live 2026-09-21): retain/recall/reflect API + per-bank MCP on Nebula `10.10.0.12:8888`, control-plane UI `:9999` (gated by `HINDSIGHT_CP_ACCESS_KEY`); full image runs BGE embeddings + MiniLM reranker locally, extraction LLM is `deepseek/deepseek-v4-flash` via OpenRouter per-token ($0.055/$0.111 per M, 1M ctx — picked by a 2026-09-22 head-to-head extraction test vs glm-5.3-flash and qwen3.7-flash; glm-5.3-flash day one billed $7.05, the coding-plan endpoint was tried and reverted 2026-09-22 — its request-rate limit starved interactive dsh sessions; refresh/reflect throttles live in the quadlet; key = openrouter-api-key value in agenix `hindsight-env.age`, crussell-readable for the user quadlet). Data: embedded pg0 Postgres in named volume `hindsight-data` (restic-covered via `~/.local/share/containers`; image layers excluded in `backup.nix`). Ingress: bees Caddy `hindsight.internal.crussell.io` (+ `-ui`) — runbook is the `hindsight` skill (chad/skills). Coding agents: `npx @vectorize-io/hindsight-coding-agents install <harness> --server self-hosted --api-url http://10.10.0.12:8888` (dsh wired 2026-09-21).
- Restic backup (daily S3 backup via `hosts/bee/backup.nix`)
- `dsh-web.service` — DeepSeek Harness web UI (`modules/dsh.nix`): loopback `:3080` → `dsh-web-proxy` socket on Nebula `10.10.0.12:3080` → bees Caddy `https://dsh.internal.crussell.io`. Default model `zai-coding/glm-5.3` (personal coding plan; replaces opencode, retired 2026-09-02). `codex` CLI also installed for work-lane delegation. `DSH_HOME` (`/var/lib/dsh`) is a **local git repo** (no remote): agents commit config changes in place after each edit — hand-maintained files only (`sessions/`, `storages/`, `relay/`, `.credentials.yaml` are gitignored, restic covers them; see `modules/dsh.nix` header).
- Beszel agent (default-on via `modules/beszel-agent.nix`)
- `vector.service` — journald→OpenObserve shipper (`modules/vector-log-shipper.nix`, central logs live on bees)
- `artifacts-server.service` — static artifact host (`hosts/bee/artifacts.nix` + `artifacts-server.py`, 2026-09-14): serves `~/artifacts` on Nebula `10.10.0.12:8910` → bees Caddy `https://artifacts.internal.crussell.io` (route `hosts/bees/caddy/routes/internal/artifacts.caddy`). Files + folders + generated catalog (`index.html` reads `manifest.json`) + vendored `/assets/` (JetBrains Mono, mermaid) + JSON API (`POST /-/delete`, `/-/reindex`) for the catalog's delete buttons. Published by the dsh `artifacts` skill (`publish-artifact`, shim at `~/.local/bin/`); design governed by the dsh `design` skill. Replaced the hermes-era `python -m http.server` user unit (off-repo, retired same day). Keep-forever retention (no GC — old links must not rot); `~/artifacts` is inside bee's restic backup.

> Dev stacks for gpl, polymer, and buildspace were removed 2026-10-23 —
> superseded by sweatshop sandboxes. The thinkpad-side `cjust
> dev-tunnel`/`dev-up` recipes had already gone 2026-10-16.

## Operating bee

Several services are rootless quadlets in crussell's **user** units (sweatshop, hindsight, filebrowser, comfylab, tastyquant). Operate them with `systemctl --machine=crussell@.host --user <verb> <unit>` over root SSH. In local agent shells, use `/run/wrappers/bin/sudo` — bare `sudo` is not on `PATH` there and fails with a misleading setuid error. Per-host privilege paths and restart rules are in the `homelab-ops` skill.

Activating a new generation on bee restarts services that can host the session doing the deploy; `scripts/deploy.sh` handles that bounce (see [docs/change-workflow.md](../../docs/change-workflow.md)).

Home-directory rules for bee: [docs/home-directory-layout.md](../../docs/home-directory-layout.md).
