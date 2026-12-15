# monarch CLI — internals, provenance, failure modes

## Architecture

`scripts/monarch.py` contains **no Monarch logic**. It is a table-driven
argparse front-end (the `COMMANDS` list — one `Cmd(...)` row per subcommand)
whose implementations are imported directly from the monarch-mcp-server
package and awaited as plain coroutines. The `@mcp.tool()` decorators in that
repo register the functions with FastMCP but return them unchanged, so no MCP
server, no JSON-RPC, and no MCP client ever run. Adding a command = one
`Cmd()` row; there is nothing else to touch.

Invocation — the vendored launcher `scripts/monarch` (bash, self-locating via
`readlink -f`, so the launcher+CLI pair can be moved or nix-ified without
edits). Everything lives in this skill dir, git-tracked in the DSH_HOME repo;
nothing is installed to `~/.local/bin` or PATH (house rule: if it isn't in
nix or in git, it doesn't belong on this box):

```
SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
MONARCH_MCP_READ_ONLY=1
uv run --locked --project /home/crussell/Code/monarch-mcp-server \
    python <skill-dir>/scripts/monarch.py "$@"
```

- `SSL_CERT_FILE` is mandatory on NixOS: the uv-managed cpython defaults its
  CA bundle to `/etc/ssl/cert.pem`, which does not exist here — every
  api.monarch.com call dies CERTIFICATE_VERIFY_FAILED without it.
- `--locked` is non-negotiable: the MCP SDK 2.0 release broke unpinned
  installs; uv.lock pins `mcp` + hashes.
- The CLI suppresses `monarch_mcp_server.*` logging below ERROR so stdout
  stays clean JSON (the engine logs ~30 INFO lines per import otherwise).

## Provenance

- **Engine** (all auth + queries): robcerda/monarch-mcp-server,
  https://github.com/robcerda/monarch-mcp-server — cloned at
  `~/Code/monarch-mcp-server`, a plain git checkout of upstream. Authored
  around the MonarchMoneyCommunity python library (wraps Monarch's
  unofficial web GraphQL API at api.monarch.com).
- The load-bearing file upstream is `src/monarch_mcp_server/monarch_auth.py`:
  the May-2026 api.monarch.com host migration, the `monarch-client-version`
  header (captured 2026-06-23, v1.0.1668 — its comment documents how to
  recapture from DevTools when Monarch rejects old clients), the
  `trusted_device` login payload (short-lived-token refusal), CAPTCHA /
  email-OTP / MFA handling, and browser-cookie login. A CLI written straight
  against the library without this layer is already broken.
- **This skill** (launcher + CLI + docs only):
  `~/.agents/skills/monarch/`, vendored in the cn repo.
  ~300 lines of glue, glen-lane only.

## Session / auth state

- Blob at `~/.monarch-mcp-server/token` (0600 file; bee has no keyring
  backend). JSON: `token`, `device_uuid`, `cookies`, `auth_mode` (bee:
  cookie mode). Runtime credential, not code — inherently outside git.
- The `device_uuid` is part of the identity: reloading the token without the
  original uuid 401s. Never re-login to "fix" things — refresh the cookie
  (SKILL.md runbook) or copy the blob between users.
- Shared by every harness running as crussell (this CLI, and any other
  monarch-mcp-server consumer on bee).

## Failure modes

1. **Monarch changes their API** → fix lands upstream →
   `git pull && uv sync` in the clone. Our code: zero changes.
2. **Upstream refactors internal function names** → CLI fails loudly at
   import (exit 3) → fix the `module:function` strings in the `COMMANDS`
   table. Import paths used: `tools.financial`, `tools.summaries`,
   `tools.transactions`, `tools.accounts`, `tools.budgets`,
   `tools.categories`, `tools.tags`, `tools.rules`, `tools.goals`,
   `tools.merchants`, `tools.debt`, `tools.sync_health`, `tools.identity`,
   `tools.auth`.
3. **Upstream disappears** → the clone keeps working indefinitely; fork it
   *then*, not before.
4. **Session cookie dies** → 401s on every call → cookie-refresh runbook in
   SKILL.md (`login_setup.py`, choice 1). Non-destructive; no restarts.
5. **CERTIFICATE_VERIFY_FAILED** → the launcher's `SSL_CERT_FILE` was
   bypassed (someone ran bare python). Use the launcher.

## Why no permanent MCP row (decision, 2026-09-14)

Wiring the server through `@deepseek-ai/dsh-mcp-client` permanently injects
all 30 read-only tools' schemas (~23.5KB ≈ 6–7K tokens) into every glen
request and every subagent — measured, not guessed. For an occasionally-used
surface that trade was rejected; this skill loads ~30 catalog tokens idle and
the CLI pays only per call. If monarch questions ever become frequent enough
that bash-driving feels heavy, revive the row: `mcp-monarch` plugin entry in
`.agent-presets/glen/agent.cordis.yml` (stdio, `uv run --locked --project
/home/crussell/Code/monarch-mcp-server monarch-mcp-server`, env as the
launcher above, `toolCallTimeoutMs: 120000`), restart dsh-web. The engine
already speaks MCP natively — that path was verified working on 2026-09-14.
