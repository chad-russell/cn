---
name: excalidraw
description: Draw and edit diagrams on the self-hosted Excalidraw canvas (excalidraw-canvas.internal.crussell.io) through the mcp_excalidraw MCP server or its CLI, and operate the two Excalidraw services on bees. Use when the user wants a whiteboard sketch, architecture diagram, or flowchart they can open and edit in Excalidraw.
---

# excalidraw (self-hosted whiteboard + agent canvas)

Two quadlets on bees (`hosts/bees/system-bubblebox/`), Nebula/internal only:

- **`https://excalidraw.internal.crussell.io`** — stock Excalidraw editor.
  Drawings live in the browser's localStorage; nothing is stored server-side.
- **`https://excalidraw-canvas.internal.crussell.io`** — the agent canvas
  ([mcp_excalidraw](https://github.com/yctimlin/mcp_excalidraw), MIT): an
  Excalidraw UI plus REST + WebSocket API. Agents draw here; Chad watches the
  same page live. State persists in `/var/lib/excalidraw-canvas`
  (`canvas-state-v1.json` + `blobs/`, in bees' restic set).

The API has **no authentication** and permissive CORS. Never route it
through the gateway or publish it publicly.

## How agents connect

The MCP server is **stdio only** — there is no remote `/mcp` endpoint. The
agent's own host runs the MCP (or CLI) process, which talks to the canvas
over HTTP:

```bash
export EXPRESS_SERVER_URL=https://excalidraw-canvas.internal.crussell.io
export EXCALIDRAW_NO_AUTOSTART=1   # never spawn a local canvas
```

MCP config (Claude Code / Codex / etc.):

```json
{
  "mcpServers": {
    "excalidraw": {
      "command": "npx",
      "args": ["-y", "mcp-excalidraw-server"],
      "env": {
        "EXPRESS_SERVER_URL": "https://excalidraw-canvas.internal.crussell.io",
        "EXCALIDRAW_NO_AUTOSTART": "1"
      }
    }
  }
}
```

No MCP client? Use the CLI with the same env vars:

```bash
npx -y mcp-excalidraw-server status               # reachability (exit 3 = canvas unreachable)
npx -y mcp-excalidraw-server mermaid diagram.mmd  # Mermaid -> canvas (needs a browser tab open on the canvas)
npx -y mcp-excalidraw-server add scene.json       # add Excalidraw elements
npx -y mcp-excalidraw-server describe             # text summary of the canvas
npx -y mcp-excalidraw-server snapshot save <name> # checkpoint before big edits
npx -y mcp-excalidraw-server clear --yes          # DESTRUCTIVE: wipes the shared canvas
```

(`screenshot --renderer browser` and `mermaid` exit 4 when no browser tab is
open on the canvas.) Run `... --help` for the full command list.

## Rules

- The canvas is **shared**. `snapshot save` before replacing or rearranging
  existing content; never `clear` without Chad asking.
- For a one-off finished diagram nobody needs to edit, prefer a Mermaid/SVG
  page via `publish-artifact` instead of the canvas.

## Ops (bees)

```bash
systemctl status excalidraw excalidraw-canvas --no-pager -n 0
curl -s http://127.0.0.1:30091/health          # canvas health
journalctl -u excalidraw-canvas -n 50 --no-pager
```

Both images float on `:latest` with `AutoUpdate=registry`
(`modules/podman-auto-update.nix`). If the canvas breaks after a nightly
update, pin a digest in `excalidraw-canvas.container`. Routes:
`hosts/bees/caddy/routes/internal/services.caddy`. Restart the quadlets with
the privilege path in the `homelab-ops` skill.
