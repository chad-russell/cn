---
name: monarch
description: Answer personal-finance questions from Monarch Money — net worth, accounts, transactions, spending, budgets, cashflow, goals, subscription/recurring charges, and bank sync health — via a read-only CLI. Use when the user asks about finances, money, net worth, spending, budgets, or whether the banks are syncing.
---

# Monarch Money CLI (read-only)

`monarch` is on PATH on bee, bees, and think (Nix package `pkgs/monarch` in
cn, installed by `modules/monarch.nix`). First move: `monarch --help` — the
command list is the documentation.

## Contract

- Every command prints the tool's JSON envelope on **stdout**; log noise
  and errors go to stderr.
- Output shape: list-style commands return
  `{"tool","args","count","total_count","truncated","data":[…]}`; scalars
  return domain JSON directly — read `obj.get("data", obj)`.
  `truncated: true` means more pages exist: re-run with `--offset`.
- Exit codes: `0` ok · `1` error envelope (`"error": true` — read the
  `message`) or no session · `2` engine raised · `3` import failure
  (package broken — rebuild/redeploy).
- `--month 2026-08` expands to that month's `--since/--until` on every
  command that takes dates.

## Typical questions

- "What's our net worth doing?" → `monarch net-worth --since <date>` (or
  `net-worth-by-type` for the breakdown).
- "How much did we spend in August / on groceries?" →
  `monarch spending-summary --month 2026-08`, then drill with
  `monarch search --search <merchant> --month …` or
  `monarch transactions --category <id> --month …` (ids from
  `monarch categories`).
- "Which subscriptions are coming?" → `monarch recurring`.
- "Are the banks syncing?" → `monarch sync-health` — broken links fail
  silently in Monarch and balances freeze; check before trusting recent
  numbers.

## Read-only law

This CLI is read-only by construction: only read functions are wired, and
the wrapper exports `MONARCH_MCP_READ_ONLY=1`. Never wire a mutating
function into it, never unset that variable, and never suggest one-off
writes against the API — edits happen in the Monarch app by the human,
deliberately.

## Auth failures (401 / "Unauthorized" / no session)

One session serves every host: the agenix secret `monarch-session`
(`/run/agenix/monarch-session`). Its browser cookies last months, then die;
every call then returns a 401 error envelope. `monarch auth-status` only
checks that a session exists (no API call), so it passes even when the
cookie is dead — `monarch sync-health` is the real test.

Refreshing needs Chad (a logged-in browser), on any host:

1. In a logged-in app.monarch.com tab: DevTools → Network → any `graphql`
   request → copy the whole `cookie` **request header** into a file. Never
   paste it into a terminal — it truncates around 1024 chars.
2. `monarch-login` → choice 1 (cookie) → point it at the file. Writes
   `~/.monarch-mcp-server/token` on that host. Delete the cookie file.
3. Check it: `MONARCH_SESSION_FILE=~/.monarch-mcp-server/token monarch sync-health`.
4. `monarch-session-encrypt` (default checkout `~/Code/cn`) re-encrypts it
   into `secrets/monarch-session.age`; commit, open a cn PR. After merge,
   deploy updates bee and bees; think picks it up on its next
   `nixos-rebuild switch`.
5. Delete `~/.monarch-mcp-server/token` once deployed — the shared secret is
   the source of truth.

Agents: report the 401 and point Chad here; never try to log in yourself.

## Maintenance

When Monarch breaks their API, the fix lands upstream
(robcerda/monarch-mcp-server). Bump the pinned `rev`/`hash` in
`pkgs/monarch/default.nix` and open a cn PR; the build runs the engine's
test suite. Architecture, provenance, and failure modes:
`references/internals.md` beside this file.

## Verify

```bash
monarch auth-status    # session present (no API call)
monarch sync-health    # real API call: a 401 means refresh the session
```
