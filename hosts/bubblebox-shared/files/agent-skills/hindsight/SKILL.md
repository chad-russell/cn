---
name: hindsight
description: Runbook for the self-hosted Hindsight agent-memory server on bee — service ops, image updates, backup layout, REST/MCP endpoints, and coding-agent wiring. Use when the hindsight server itself needs operating (restart, update, verify) or when wiring new agents to it.
---

# hindsight (agent memory server)

Upstream: <https://github.com/vectorize-io/hindsight> (MIT, Vectorize.io).
Runs as a rootless podman quadlet managed by bubblebox (cn
`hosts/bee/bubblebox/quadlets/hindsight.container`, declared in
`hosts/bee/bubblebox/profile.toml`; live since 2026-09-21) — D-017 filebrowser
mechanics. Full image (`ghcr.io/vectorize-io/hindsight:latest`, ~2.6 GB
compressed): BGE embeddings + MiniLM reranker run IN the container, so the
only external dependency is the extraction LLM.

- **API + MCP**: `http://10.10.0.12:8888` (Nebula-only), MCP per bank at
  `/mcp/{bank_id}/` · **UI**: `:9999`, gated by `HINDSIGHT_CP_ACCESS_KEY`
  (in agenix `hindsight-env.age` with the LLM key).
- **Ingress (bees Caddy)**: `hindsight.internal.crussell.io` → `:8888`
  (API+MCP, `flush_interval -1` for MCP-over-SSE) ·
  `hindsight-ui.internal.crussell.io` → `:9999`.
- **Data**: embedded pg0 Postgres in named podman volume `hindsight-data`
  → `~/.local/share/containers/storage/volumes/` — inside bee's restic
  path; the re-pullable image layers (`storage/overlay*`) are excluded in
  `hosts/bee/backup.nix`.
- **LLM**: `deepseek/deepseek-v4-flash` via OpenRouter ($0.055/$0.111
  per M, 1M ctx — ~1/3 glm-5.3-flash's token price; picked by a
  2026-09-22 head-to-head extraction test: matched glm quality with
  better fact typing; qwen3.7-flash rejected — it burns whole output
  budgets on reasoning and truncates on capped extraction calls.
  Key = openrouter-api-key value, renamed `HINDSIGHT_API_LLM_API_KEY`
  inside the .age). Day-one history
  (2026-09-22): glm-5.3-flash on OpenRouter billed $7.05; a switch to
  the Z.AI coding-plan endpoint was REVERTED the same day — its
  request-rate limit (429 code 1302) starved Chad's interactive dsh
  sessions, so the sub stays interactive-only, never hindsight.
  Throttles live in the quadlet: mental-model refresh floor 1/h per
  bank, serialized refresh LLM calls, max 2 concurrent reflects.
- Hosted on **bee** (not bees): that's where the coding agents run
  (dsh/codex), D-017 rootless-quadlet precedent, and bees `:8888` is
  already llama-server.

## Coding-agent wiring

`npx @vectorize-io/hindsight-coding-agents install <harness> --server
self-hosted --api-url http://10.10.0.12:8888` (harnesses: `dsh`, `codex`,
`claude-code`, `opencode`, …; `all` = every detected agent). Installed for
**dsh** 2026-09-21: runtime `~/.hindsight/coding-agents`, config
`~/.hindsight/coding-agent.json`, skill `~/.agents/skills/hindsight-coding-agent`
(system scan root — not ours to edit), plugin row in
`/var/lib/dsh/profiles/glen/cordis.patch.yml`. Ingestion is automatic (git
history + sessions → per-repo bank); thinkpad can wire against
`https://hindsight.internal.crussell.io`.

⚠ GOTCHA: the installer writes its plugin row to stock `~/.dsh/` — inert
under `DSH_HOME=/var/lib/dsh`. Move rows into the glen profile patch by
hand.

## Ops

```
systemctl --machine=crussell@.host --user status hindsight  # via root SSH on bee
curl -s http://10.10.0.12:8888/health                        # {"status":"healthy",...}
# image update (manual — podman never re-pulls a pinned :latest):
ssh crussell@10.10.0.12 'podman pull ghcr.io/vectorize-io/hindsight:latest'
  + restart the unit
```

REST is tenant-scoped `/v1/default/...`; retain POST body is
`{"items":[{"content":"..."}]}`; banks auto-create on first write; DELETE
`/v1/default/banks/{id}` wipes a bank + all data. Bank IDs with `::` must
be URL-encoded (`%3A%3A`) — a wrong separator silently creates a NEW bank.
This session's household bank: `coding-agent::crussell`.

## Gotchas

- `HINDSIGHT_API_WORKER_ID=hindsight-bee` must stay stable or in-flight
  tasks park under dead worker IDs (upstream gotcha; needs admin-CLI
  surgery to recover).
- First start with no local image pulls ~9 GB → quadlet sets
  `TimeoutStartSec=30min`; pre-pull when convenient.

## Verify

```bash
curl -s -o /dev/null -w "%{http_code}\n" https://hindsight.internal.crussell.io/health
# expect: 200
```
