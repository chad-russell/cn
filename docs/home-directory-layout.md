# Home Directory Layout Contract

Rules for every path under `~crussell` on bee and bees. (Moved out of AGENTS.md on 2026-12-09.)

Server home dirs are infrastructure runtime state, not personal workspaces. Every path under `~crussell` on bee/bees (and eventually every host) must be exactly ONE of:

1. **Deployment checkout** — a git repo whose origin is Forgejo (`git.crussell.io/chad/*`) or GitHub (private), with its serving units declared in cn (`hosts/bee/tastyquant.nix` is the reference pattern). Checkout + cn unit + agenix env = the whole deployment.
2. **Declared data/volume state** — service-owned data (e.g. `~/filebrowser/data`, `~/nsfw-suite-data`, `~/artifacts`), owned by the consuming service/user and covered by backup or explicitly documented as ephemeral.
3. **Rebuildable cache** — anything under `~/.cache`, `~/.npm`, etc. Safe to delete at any time; nobody may depend on its contents.
4. **Trash** — `~/.local/share/trash`. Treat as deleted.

Anything that fits none of these gets archived to trash or deleted. Dotfiles come from `modules/server-home.nix` / bubblebox only; a dotfile dir belonging to a retired tool is trash, not memorabilia. Development happens in sweatshop sandboxes, not in bare home-dir checkouts (the `~/Gloo` → sweatshop migration is the known exception still in progress).

## Inventory After the 2026-10-23 Cleanup

- **bee:** `Code` (cn + repos), `artifacts`, `filebrowser`, `personal`, `purlinens` (→ GitHub + Railway gitops, in progress), `sweatshop` (renamed successor checkout), `sweatshop-data`, `sweatshop-old` (retired app data, read-only), `tastyquant`, `Gloo` (exception, migrating).
- **bees:** `Code`, `comfy-tools`, `noms`, `nsfw-suite`, `nsfw-suite-data`, `deploy-inbox.sh` (review pending).

This inventory is a snapshot, not live state — verify with `ls` before relying on it.
