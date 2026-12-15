# Design library — reference DESIGN.mds

Vibes-on-tap: complete design systems in DESIGN.md format, vendored from
https://github.com/VoltAgent/awesome-design-md (MIT — see LICENSE here).
Each describes a real product's visual language: color roles, type
hierarchy, components, do's/don'ts. The DESIGN.md format itself is Google's
open spec (google-labs-code/design.md, Apache-2.0) — vendored at
`../references/spec-designmd.md`: YAML token front matter is normative,
prose sections carry the rationale.

## Layout

- Legacy flat files: `library/<name>.md` (early fetches, pre-2026-09-19).
- New fetches: `library/<name>/DESIGN.md` (mirrors the upstream repo
  layout; created by `design-fetch`).

## Shelf — adjacent to the house style (dark/terminal/technical)

- `warp.md` — Warp terminal: dark IDE chrome, block-based command UI
- `voltagent.md` — void-black canvas, emerald accent, terminal-native
- `vercel.md` — black/white precision, Geist, restraint as aesthetic
- `ollama.md` — terminal-first monochrome simplicity (closest to house)
- `cursor.md` — dark AI code editor, gradient accents
- `linear.md` — Linear's product-polish system

## Curated: trading/quant dashboard set (R5, 2026-09-19)

Picked by actual content for the tastyquant R5 dashboard directions:

- `binance/DESIGN.md` — the trading reference: near-black terminal canvas,
  yellow CTAs, explicit green-up/red-down trading semantics in both themes
- `coinbase/DESIGN.md` — institutional fintech restraint (the light-canvas
  option); its own trading-semantics section; editorial-calm type
- `clickhouse/DESIGN.md` — dense data-dashboard chrome: near-black canvas,
  electric-yellow stat numbers, analytics surfaces
- `stripe/DESIGN.md` — fintech dashboard patterns: dark dashboard-app
  shell, tabular figures where money matters, indigo voltage
- `sentry/DESIGN.md` — monitoring-dashboard reference: midnight-violet
  canvas, semantic status colors, dense telemetry/charts chrome

## Adding one when a vibe is named

```bash
library/design-fetch <name>        # fetch + auto-index in this README
library/design-fetch --list        # names available in the repo (74)
library/design-fetch <name> --force  # re-fetch over an existing copy
```

Refuses to overwrite without --force; each fetch appends/refreshes its
entry under "## Fetched via design-fetch".

## Catalog relationship (getdesign.md ↔ awesome-design-md)

getdesign.md is the hosted catalog/service built over this same MIT repo
(550+ entries on the service, 74 vendored in the repo). We vendor from the
repo only, via design-fetch — never depend on the service.

Usage: read the file INSTEAD of house.md when Chad names the look; still
run the principles/cliché-check pass. Mixing house tokens with a library's
layout logic is fine — say what you took from where.
- `tastyquant.md` — household original (not fetched): Direction B "Telemetry console", Chad's ratified dashboard contract (2026-09-26). Seed: sentry.
