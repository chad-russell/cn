---
name: tastyquant
source: Chad's ratified pick from the R5-A mockup set (2026-09-26, direction B of 3)
seed: sentry (VoltAgent/awesome-design-md, MIT) — adapted, not copied
---

# tastyquant — Telemetry console

The personal options quant desk as a system under monitoring: bands
are checks, the ticket is an issue to resolve, honesty about
degradation is the voice. Status-first, sentence-led, not number-walls.

## Colors
- canvas `#150F23` · raised `#1F1633` · card `#241A3B` · hairline `#362D59`
- ink `#F4F2F9` · muted `#BDB8C0` · faint `#8B8499`
- lime `#C2EF4E` (ok + the ONE action: APPROVE) · pink `#FA7FAA` (degraded)
- red `#E5484D` (fail) · violet `#9B8CFF` / `#6A5FC1` (interactive)

## Typography
- chunky 800 system-sans headings; body 15px
- telemetry numerals: JetBrains Mono 600, tabular

## Layout
- monitoring console: status hero (not a card); check grid with
  severity-varied tiles (passing quiet, degraded/failing tinted)
- ticket as an ISSUE: description, gate timeline, linked-checks table
  (the nine band deltas), impact grid, APPROVE/DECLINE
- fleet row = accounts + NLV + list

## Rules this contract carries
- lime is reserved for ok-states and the single APPROVE action;
  DECLINE is quiet, never red (declining is safe, not destructive)
- degradation is spoken in sentences before numbers
- the honest zero (no tickets + why) is a first-class state, never a
  spinner or an empty canvas
