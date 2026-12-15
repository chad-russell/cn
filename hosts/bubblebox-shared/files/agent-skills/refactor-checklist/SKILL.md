---
name: refactor-checklist
description: The six-step discipline for safe refactors — hypothesis first, baseline green before touching anything, smallest diff, verify after, commit each step. Use when restructuring, renaming, or making behavior-preserving changes to code.
---

# Refactor checklist

1. **Hypothesis first** — state what the code does now and what the
   change will do. Can't state it? Read more before editing.
2. **Baseline green** — run the tests (or the narrowest real probe)
   before touching anything. A red baseline is a stop: fix that first,
   or you can't tell your diff from pre-existing breakage.
3. **Smallest diff** — one change at a time; no drive-by edits, no
   format-only hunks mixed into logic changes.
4. **Verify after** — re-run the same tests, same command. Evidence is
   real output, not assumption.
5. **Commit checkpoint** — each green step commits separately, the
   message naming the step, so any step can be reverted alone.
6. Behavior must change? That's not a refactor — split it out.

Pairs with the `systematic-debugging` skill when the baseline is red
for reasons you don't understand: root cause first, then refactor.
