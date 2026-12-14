# Home Directory Layout Contract

Rules for every path under `~crussell` on bee and bees.

Server home dirs are infrastructure runtime state, not personal workspaces. Every path under `~crussell` on bee/bees (and eventually every host) must be exactly ONE of:

1. **Deployment checkout** — a git repo whose origin is Forgejo (`git.crussell.io/chad/*`) or GitHub (private), with its serving units declared in cn (`hosts/bee/tastyquant.nix` is the reference pattern). Checkout + cn unit + agenix env = the whole deployment.
2. **Declared data/volume state** — service-owned data (e.g. `~/filebrowser/data`, `~/nsfw-suite-data`, `~/artifacts`), owned by the consuming service/user and covered by backup or explicitly documented as ephemeral.
3. **Rebuildable cache** — anything under `~/.cache`, `~/.npm`, etc. Safe to delete at any time; nobody may depend on its contents.
4. **Trash** — `~/.local/share/trash`. Treat as deleted.

Anything that fits none of these gets archived to trash or deleted. Dotfiles come from Nix (`modules/server-shell.nix`) or bubblebox (`hosts/server-bubblebox/`) only; a dotfile dir belonging to a retired tool is trash, not memorabilia. Interactive remote development runs through **Orca** (`~/orca/workspaces` git worktrees + optional Podman environments) on `bees` (primary) and `bee` (backup), alongside `sagent` sandboxes where isolated containers are wanted. **Sweatshop was retired 2026-12-12**; **T3 Code** (`~/.t3`) is being phased out in favor of Orca.

## Agent & Dev State Roots (`bee` and `bees`)

- `~/.orca` — declared Orca daemon/user state (session, orchestration, profile, and bot DBs, custom bots, MCP config, attachments, E2EE/authority keys); covered by restic in `hosts/bee/backup.nix` and `hosts/bees/backup.nix` (transient runtime dirs/caches/sockets excluded).
- `~/.orca-remote` — Orca-managed `orcad` + Node runtime auto-deployed over SSH; rebuildable cache, not backed up.
- `~/orca/workspaces` — Orca git worktrees for active branches; ephemeral dev workspaces, not backed up.
- `~/.config/sagent`, `~/.local/state/sagent` — declared `sagent` config, harness auth, and transcript DB; covered by restic (`sessions/` excluded).
- `~/.paseo` — declared Paseo daemon state (`config.json`, daemon identity keypair, session metadata; `modules/paseo.nix`); covered by restic on `bee` and `bees` (`worktrees/`, logs, locks, caches, and speech models excluded).
- `~/.t3/userdata` — T3 Code state (phasing out; still backed up while in use).

## Inventory Snapshot (Updated 2026-12-11)

- **bee:** `Code` (cn + repos), `orca` (Orca workspaces), `artifacts`, `filebrowser`, `personal`, `purlinens` (repo only; hosted on Railway), `tastyquant`, `comfylab-data`, `Gloo`.
- **bees:** `Code`, `orca` (Orca workspaces), `comfy-tools`, `nsfw-suite`, `nsfw-suite-data`.

This inventory is a snapshot, not live state — verify with `ls` before relying on it.
