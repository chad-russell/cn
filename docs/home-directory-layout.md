# Home Directory Layout Contract

Rules for every path under `~crussell` on bee and bees.

Server home dirs are infrastructure runtime state, not personal workspaces. Every path under `~crussell` on bee/bees (and eventually every host) must be exactly ONE of:

1. **Deployment checkout** — a git repo whose origin is Forgejo (`git.crussell.io/chad/*`) or GitHub (private), with its serving units declared in cn (`hosts/bee/tastyquant.nix` is the reference pattern). Checkout + cn unit + agenix env = the whole deployment.
2. **Declared data/volume state** — service-owned data (e.g. `~/comfylab-data`, `~/nsfw-suite-data`, `~/artifacts`), owned by the consuming service/user and covered by backup or explicitly documented as ephemeral.
3. **Rebuildable cache** — anything under `~/.cache`, `~/.npm`, etc. Safe to delete at any time; nobody may depend on its contents.
4. **Trash** — `~/.local/share/trash`. Treat as deleted.

Anything that fits none of these gets archived to trash or deleted. Dotfiles come from Nix (`modules/server-shell.nix`) or bubblebox (`hosts/server-bubblebox/`) only; a dotfile dir belonging to a retired tool is trash, not memorabilia. Interactive remote development runs through **Paseo** (`~/.paseo/worktrees`) on `bees` (primary) and `bee` (backup), alongside `sagent` sandboxes where isolated containers are wanted. **Sweatshop**, **Orca**, and **T3 Code** are retired.

## Agent & Dev State Roots (`bee` and `bees`)

- `~/.config/sagent`, `~/.local/state/sagent` — declared `sagent` config, harness auth, and transcript DB; covered by restic (`sessions/` excluded).
- `~/.paseo` — declared Paseo daemon state (`config.json`, daemon identity keypair, session metadata; `modules/paseo.nix`); covered by restic on `bee` and `bees` (`worktrees/`, logs, locks, caches, and speech models excluded).

## Inventory Snapshot (Updated 2026-12-16)

- **bee:** `Code` (cn + repos), `artifacts`, `personal`, `purlinens` (repo only; hosted on Railway), `tastyquant-data`, `comfylab-data`, `Gloo`.
- **bees:** `Code`, `comfy-tools`, `nsfw-suite`, `nsfw-suite-data`.

This inventory is a snapshot, not live state — verify with `ls` before relying on it.
