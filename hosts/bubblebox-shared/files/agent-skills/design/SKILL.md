---
name: design
description: The household workflow and design system for artifact pages, UI mockups, and diagrams, so output looks deliberately designed for its subject instead of a generic AI template. Use before authoring any HTML page, mockup, dashboard, or diagram — especially artifacts published via the artifacts skill.
---

# Design — intentional visual quality for everything we ship

## Workflow (always, in order)

1. **Load a design language.** Default: the house system below. If a look
   was named ("Linear-ish", "make it feel like Warp"), read the matching
   DESIGN.md from the vendored library (`library/`, indexed by
   `library/README.md`) instead of house, or vendor a new one with
   `library/design-fetch <name>`. When writing or auditing a DESIGN.md,
   follow the Google DESIGN.md format spec: YAML token front matter is
   normative, prose sections carry the rationale.
2. **Write a compact plan before any code** (5-10 lines): palette as 4-6
   named hex values, typefaces and their roles, one-sentence layout
   concept, 1-2 principles that make THIS page specific to ITS subject.
3. **Cliché-check the plan** (list below): for each axis ask "would I
   have produced this for ANY similar brief?" If yes, revise that axis
   and say why.
4. **Build** self-contained single HTML: inline CSS, no CDN
   dependencies. Shared assets (JetBrains Mono woff2, mermaid) live at
   `/assets/` on the artifact host. Floor: responsive to ~360px, visible
   keyboard focus, `prefers-reduced-motion` honored, `color-scheme:
   dark` declared.
5. **Self-critique before sharing**: re-read against the plan and the
   cliché list, then remove one accessory (the Chanel rule).

## House system — two sanctioned palettes

Dark, quiet, dense-but-calm; color spent on MEANING (status, roles,
interaction), never decoration. Never mix the two palettes on one page.
Pick by asking what mode the reader is in — scanning a system, or
reading a document.

**Slate/mono (default — terminal, ops, diagram, dashboard surfaces):**
canvas `#020617`, panels `#0f172a`, hairline borders `#1e293b`, text
`#e2e8f0` / dim `#94a3b8`; semantic accents only — cyan `#22d3ee`
(info/interactive), green `#34d399` (ok/live), amber `#fbbf24`
(warning/pending), rose `#fb7185` (error/danger), violet `#a78bfa`
(AI/agent/ours). JetBrains Mono is the voice for headings, labels,
stamps, code; sans for long prose (14-15px). Status coding: 3px left
border or 1px full border in the semantic color. Cards group content;
they don't chop it into fake uniformity.

**Everforest/serif (reading surfaces — plans, long documents,
catalogs):** bg `#2d353b`/`#343f44`, separators `#475258`, warm cream
ink `#d3c6aa`, dim `#9da9a0`; accents (semantic use only) red `#e67e80`,
orange `#e69875`, yellow `#dbbc7f`, green `#a7c080`, aqua `#83c092`,
blue `#7fbbb3`, purple `#d699b6`. A serif stack (Georgia/Iowan Old
Style) carries the whole page; full-width rows with hairline separators,
NOT cards; italic meta lines; circular ✕ icon buttons over word
buttons. Hexes are canonical from sainnhe/everforest.

Both: compact type scale (h1 18-24px, body 13-15px, micro-labels
10-12px uppercase), line length under ~80ch, diagrams as inline SVG on
a 40px grid, long documents get a TOC + print stylesheet. Never Google
Fonts CDN.

## Generated-look calibration list

These read as machine defaults — legitimate for some brief, never the
default: warm-cream + high-contrast serif + terracotta accent ("AI
brand imitator"); near-black + exactly one acid-green/vermilion accent
on void; broadsheet hairlines everywhere; the SaaS card kit (identical
rounded cards, one radius, same soft shadow, gradient washes as
decoration); tracked-out ALL-CAPS eyebrows on every heading; meta
joined with middle dots; "WORD — fragment" labels; hero = big number +
gradient accent; fade-and-slide entrances on every section. One
memorable element per page; everything else stays quiet.

## The library (vendored)

`library/` beside this SKILL.md holds complete DESIGN.md design systems
vendored from VoltAgent/awesome-design-md (MIT; LICENSE in that
directory) — adjacent-to-house shelf (warp, voltagent, vercel, ollama,
cursor, linear) plus a curated trading/quant dashboard set (binance,
coinbase, clickhouse, stripe, sentry). Fetch new ones with:

```bash
library/design-fetch <name>      # fetch + auto-index in README
library/design-fetch --list     # everything available upstream
```

It writes into the cn checkout
(`~/Code/cn/hosts/bubblebox-shared/files/agent-skills/design/library/`), not
the installed skill. Read the fetched file from there right away; commit it
and open a cn PR so it reaches every host. It refuses to overwrite without `--force`; read the file INSTEAD of
house when a look is named, still run the cliché-check pass. Net-new
brands with no identity: identityforge.io is the household-sanctioned
source — derive a scratch DESIGN.md and continue the workflow. Glance
at the artifact catalog (manifest.json) before designing; don't repeat
your own last trick.

## Provenance

House system derived from the original bee artifact pages (2026-09-07);
Everforest ratified 2026-09-14. Principles adapted (in our words, not
copied) from Anthropic's frontend-design skill for Claude Code.
DESIGN.md format is Google's open spec (google-labs-code/design.md,
Apache-2.0). We vendor from the awesome-design-md repo via design-fetch
— never from the getdesign.md hosted service.
