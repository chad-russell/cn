---
name: monarch
description: Answer personal-finance questions from Monarch Money — net worth, accounts, transactions, spending, budgets, cashflow, goals, subscription/recurring charges, and bank sync health — via a read-only CLI. Use when the user asks about finances, money, net worth, spending, budgets, or whether the banks are syncing.
---

# Monarch Money CLI (read-only)

Scripts live beside this SKILL.md (`scripts/monarch` launcher +
`scripts/monarch.py`); the engine it drives is the `~/Code/monarch-mcp-server`
clone, which it imports from directly. Nothing is installed to `~/.local/bin`
or PATH. First move: run the launcher with `--help` — the command list is the
documentation.

## Contract

- Every command prints the tool's JSON envelope on **stdout**; log noise
  and errors go to stderr.
- Output shape: list-style commands return
  `{"tool","args","count","total_count","truncated","data":[…]}`; scalars
  return domain JSON directly — read `obj.get("data", obj)`.
  `truncated: true` means more pages exist: re-run with `--offset`.
- Exit codes: `0` ok · `1` error envelope (`"error": true` — read the
  `message`) · `2` engine raised · `3` import failure (ran with bare
  python — use the vendored launcher).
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

(Shorthand above: `monarch <cmd>` = the launcher path from this skill's
`scripts/` dir — resolve it relative to this file, e.g.
`~/.agents/skills/monarch/scripts/monarch`.)

## Read-only law

This CLI is read-only by construction: only read functions are wired, and
the launcher exports `MONARCH_MCP_READ_ONLY=1`. Never wire a mutating
function into it, never unset that variable, and never suggest one-off
writes against the API — edits happen in the Monarch app by the human,
deliberately.

## Auth failures (401 / "Authentication needed")

Session cookies are long-lived but die eventually; every call then errors.

1. Confirm: `monarch auth-status` (no API call — this is also the verify
   command below).
2. Chad: in a logged-in app.monarch.com tab, DevTools → Network → any
   graphql request → copy the whole `cookie` **request header** into a
   file. Never paste into a terminal — it truncates around 1024 chars.
3. Run `cd ~/Code/monarch-mcp-server && uv run login_setup.py` → choice 1
   (cookie) → point it at the file. Non-destructive: the old session is
   kept until the new one verifies. No restart needed anywhere.

## Maintenance

- Monarch breaks their API → engine fixes land upstream → run
  `git pull && uv sync` in `~/Code/monarch-mcp-server`; this CLI inherits
  them with zero changes (it imports the clone's functions directly).
- Anything deeper — architecture, provenance, failure modes — lives in
  `references/internals.md` beside this file.

## Verify

```bash
~/.agents/skills/monarch/scripts/monarch auth-status
# expect: "✅ Session found in secure storage (auth_mode=cookie …)"
# exit 0, no API call — safe from a cold start
```
