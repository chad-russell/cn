---
name: systematic-debugging
description: The discipline for any technical failure — build a tight red/green feedback loop, find the root cause, and only then fix. Use for ANY technical issue (tests, prod, builds, performance, unexpected behavior), especially under time pressure or after fixes didn't work.
---

# Systematic debugging

Random fixes waste time and create new bugs; quick patches mask
underlying issues. The Iron Law: **no fixes without root-cause
investigation first** — until Phase 1 is complete, no fix may be
proposed. Simple bugs have root causes too.

## The feedback loop is the debugging work

Before reading code to theorize, create or identify a tight command
that goes RED on the user's exact symptom and GREEN when the bug is
fixed. Tight = fast, deterministic, runnable in one shell call, and
specific to THIS bug — not merely "doesn't crash". When a clean repro
is hard, spend disproportionate effort building the loop; guessing
without a red-capable loop is the failure mode this skill prevents. Ten
constructions, roughly in order:

1. failing test at the seam that reaches the bug (unit / integration /
   end-to-end);
2. HTTP script / curl against a running dev server;
3. CLI invocation with fixture input, diffing stdout/stderr against
   expected;
4. headless browser script (Playwright/Puppeteer) asserting on DOM,
   console, or network;
5. replay of a captured trace (HAR, request payload, event log, queue
   message, webhook body);
6. throwaway harness booting the smallest useful slice of the system
   that hits the failing path;
7. property / fuzz loop, for intermittent wrong output over a broad
   input space;
8. bisection harness suitable for `git bisect run`;
9. differential loop — old vs new version, two configs, two providers,
   two datasets;
10. scripted human-in-the-loop, only as a last resort.

Tighten it: cache setup, narrow scope, pin time, seed randomness,
isolate the filesystem, freeze network; assert the exact symptom, not
generic success. Flaky bugs: raise the reproduction rate (run the
trigger 100×, parallelize, stress, narrow timing windows) — a 50%
flake is debuggable, a 1% flake usually is not.

## Phase 1 — root-cause investigation

1. Read the error completely — stack traces, line numbers, file paths,
   codes; grep the error string in the codebase.
2. Build the tight loop (above) and confirm it is red now.
3. Check recent changes: `git log --oneline -10`, `git diff`,
   `git log -p --follow <problematic-file>`.
4. Multi-component systems (API → service → DB; CI → build → deploy):
   before proposing fixes, instrument each component boundary — what
   enters and exits, env/config propagation, state per layer; run once
   to see WHERE it breaks, then investigate that component.
5. Trace data flow upstream to where the bad value originates; fix at
   the source, not the symptom.

Exit checklist: errors fully read · tight loop exists, is red, asserts
the exact symptom · deterministic or repro-rate high enough · recent
changes reviewed · problem isolated to a component · hypotheses
stateable. STOP until you understand WHY.

## Phase 2 — pattern analysis

Minimize the repro — cut inputs/callers/config one at a time until any
further cut turns it green; the minimal repro often becomes the
regression test. Find working examples of similar code in the same
codebase; read reference implementations COMPLETELY; identify every
difference between working and broken, however small; understand
dependencies and assumptions.

## Phase 3 — hypothesis and testing

Form 3–5 ranked falsifiable hypotheses before testing any, each with a
prediction ("if X is the cause, Y happens"); discard untestable ones;
show the ranked list to the user when present. Test minimally: smallest
probe on the top hypothesis, one variable at a time; a breakpoint beats
ten logs; tag temporary logs with a unique prefix (`[DEBUG-a4f2]`) so
cleanup is one search. A failed hypothesis is replaced by a new one —
never stack fixes on top.

## Phase 4 — implementation

Fix the root cause, not the symptom. Failing regression test FIRST
(red), then the fix (green), then the full suite. ONE fix — no
"while I'm here" improvements (that discipline is the
`refactor-checklist` skill). Rule of three: under three failed
attempts, return to Phase 1 with the new information; at three or more,
STOP and question the architecture — fixes that keep revealing new
coupling elsewhere are not failed hypotheses but a wrong architecture;
discuss with the user before attempt #4.

## Red flags — return to Phase 1

"Quick fix for now, investigate later" · "just try changing X" · "add
multiple changes, run tests" · "skip the test, I'll verify manually" ·
"it's probably X" · "I don't fully understand but this might work" ·
fixes listed before investigation · "one more fix attempt" after two
failures · each fix revealing a new problem somewhere else.

## Harness mapping

read/grep/glob for source, error strings, and call sites; bash runs
the loop itself (tests, repro scripts, git history); web search/fetch
for error research. For multi-component debugging, delegate
INVESTIGATION only to subagents and have the orchestrator
independently run the repro — delegatee self-reports are unreliable.
