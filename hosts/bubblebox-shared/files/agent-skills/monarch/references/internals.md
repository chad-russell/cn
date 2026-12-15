# monarch CLI — internals, provenance, failure modes

## Architecture

`pkgs/monarch/monarch.py` (cn) contains **no Monarch logic**. It is a
table-driven argparse front-end (the `COMMANDS` list — one `Cmd(...)` row per
subcommand) whose implementations are imported directly from the
monarch-mcp-server package and awaited as plain coroutines. The
`@mcp.tool()` decorators in that repo register the functions with FastMCP but
return them unchanged, so no MCP server, no JSON-RPC, and no MCP client ever
run. Adding a command = one `Cmd()` row; there is nothing else to touch.

Packaging (`pkgs/monarch/default.nix`): the engine is built from a pinned
GitHub revision with nixpkgs' Python set, plus an override of
`monarchmoneycommunity` to the version the engine requires. The build runs
both test suites (the library's and the engine's), so a dependency mismatch
fails the build rather than the first agent call. The `monarch` wrapper:

- sets `SSL_CERT_FILE` to Nix's CA bundle;
- exports `MONARCH_MCP_READ_ONLY=1`;
- sets `PYTHON_KEYRING_BACKEND` to keyring's fail backend, so the engine's
  keyring probe fails and it falls back to its token file (otherwise think's
  GNOME keyring would be preferred and the shared session ignored);
- runs Python with a throwaway `HOME` whose `.monarch-mcp-server/token`
  links to the session file (`$MONARCH_SESSION_FILE`, default
  `/run/agenix/monarch-session`), then deletes it.

The CLI suppresses `monarch_mcp_server.*` logging below ERROR so stdout stays
clean JSON (the engine logs ~30 INFO lines per import otherwise).

## Provenance

- **Engine** (all auth + queries): robcerda/monarch-mcp-server (MIT),
  https://github.com/robcerda/monarch-mcp-server, written around the
  monarchmoneycommunity library (wraps Monarch's unofficial web GraphQL API
  at api.monarch.com).
- The load-bearing file upstream is `src/monarch_mcp_server/monarch_auth.py`:
  the May-2026 api.monarch.com host migration, the `monarch-client-version`
  header (its comment documents how to recapture it from DevTools when
  Monarch rejects old clients), the `trusted_device` login payload, CAPTCHA /
  email-OTP / MFA handling, and browser-cookie login. A CLI written straight
  against the library without this layer is already broken.
- **Library pin**: monarchmoneycommunity 1.7.1 declares `gql==4.4.0`, which
  needs a pre-release graphql-core. The only newer gql API it uses
  (`GraphQLRequest`) is unchanged in nixpkgs' gql 4.0.0, so the pin is
  relaxed and the library's own test suite runs against 4.0.0 in the build.
- Until 2026-12 this ran from a hand-made `~/Code/monarch-mcp-server` clone
  via `uv run` on bee only; that clone was lost in a home-directory cleanup.

## Session / auth state

- One session for every host: `secrets/monarch-session.age` (cn), decrypted
  by `modules/monarch.nix` to `/run/agenix/monarch-session` (owner crussell,
  0400). Content = the engine's token JSON: `auth_mode` (cookie), `cookies`,
  `device_uuid`.
- The engine writes the token only at login; reads never modify it, so a
  read-only secret is safe.
- The `device_uuid` is part of the identity: reloading the cookies without
  the original uuid 401s. Refresh via `monarch-login` (writes a complete new
  token), never by hand-editing the JSON.

## Failure modes

1. **Session cookie dies** → 401 on every API call (`auth-status` still
   passes; it makes no API call) → refresh runbook in SKILL.md.
2. **Monarch changes their API** → fix lands upstream → bump `rev`/`hash` in
   `pkgs/monarch/default.nix`, cn PR.
3. **Upstream raises its monarchmoneycommunity floor** → build fails on the
   bump → raise `mmcVersion`/`mmcHash` too.
4. **Upstream refactors internal function names** → CLI exits 3 at import →
   fix the `module:function` strings in the `COMMANDS` table. Import paths
   used: `tools.financial`, `tools.summaries`, `tools.transactions`,
   `tools.accounts`, `tools.budgets`, `tools.categories`, `tools.tags`,
   `tools.rules`, `tools.goals`, `tools.merchants`, `tools.debt`,
   `tools.sync_health`, `tools.identity`, `tools.auth`.
5. **Upstream disappears** → the pinned revision keeps building from the Nix
   cache; fork it *then*, not before.

## Why no permanent MCP row (decision, 2026-09-14)

Wiring the server as an MCP server permanently injects all 30 read-only
tools' schemas (~23.5KB ≈ 6–7K tokens) into every request and subagent —
measured, not guessed. For an occasionally-used surface that trade was
rejected; this skill costs ~30 catalog tokens idle and the CLI pays only per
call. The engine still speaks MCP natively (`monarch-mcp-server` entry point
in the package's engine) if that ever changes.
