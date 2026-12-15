# Agent skills

How coding-agent skills (`SKILL.md` folders) reach `bee`, `bees`, and `think`, and how to add or change one.

## Where skills come from

| Kind | Lives in | Linked by | Hosts |
| --- | --- | --- | --- |
| Our own, all hosts | `hosts/bubblebox-shared/files/agent-skills/<name>/` | bubblebox `[[files]]` in `hosts/bubblebox-shared/profile.toml` | bee, bees, think |
| Our own, one host | `hosts/<host>/bubblebox/files/agent-skills/<name>/` | per-skill `[[files]]` in that host's profile | that host (today: bee — `monarch`, `proton-pass`, `smart-home-control`) |
| Bundled with a Nix-packaged tool | the tool's flake input (`skills/<name>/`) | `homelab.agentSkills.fromNix` in `modules/agent-skills.nix`, set by the tool's module through `lib/mk-toolkit-service.nix` (`skills = …`) | wherever the tool is enabled (forgery, quadview, sagent, preview: bee, bees) |
| Installed by other tools at runtime | not in this repo | Paseo, Orca, the hindsight plugin | untouched by both mechanisms |

Everything lands in two roots, which between them cover every harness we run:

- `~/.agents/skills` — Codex, Antigravity (`agy`), Cursor, dsh/Hermes
- `~/.claude/skills` — Claude Code, OpenCode, Cursor

The old extra roots (`~/.codex/skills`, `~/.config/opencode/skills`, `~/.gemini/config/skills`) are no longer written; `modules/agent-skills.nix` sweeps the links it or earlier hand setup left there.

bubblebox links our own skills **file by file** (real directories, one symlink per file into `~/.local/share/bubblebox/store`). That keeps tool-installed skills in the same roots intact, and a skill deleted from the repo is unlinked on the next apply. Tool-bundled skills are whole-directory symlinks into `/nix/store`.

## Adding or changing a skill

1. Edit or add `hosts/bubblebox-shared/files/agent-skills/<name>/SKILL.md` (plus any scripts) — or the host profile's `files/agent-skills/` for a host-only skill, and add two `[[files]]` entries there (one per root, `dst = ".agents/skills/<name>"` and `".claude/skills/<name>"`).
2. `git add` it — the profile is copied into the Nix store from git-tracked files only.
3. `scripts/check-repo.sh` validates every skill's frontmatter (`name` matches the directory, `description` present) and that skills referenced as `` `<name>` skill`` exist on the same hosts.
4. Open a PR. After merge, `deploy.yml` deploys bee and bees, and `server-bubblebox-apply.service` links the result. On think, run `sudo nixos-rebuild switch --flake .#think` **then** `cjust bubblebox-apply`.

## Rules for skill content

- **The repo is public** (GitHub push mirror). Nothing employer-internal or secret goes in a skill here.
- **Scripts self-locate with `dirname "$0"` (or `${BASH_SOURCE[0]}` without `pwd -P` on a file), never `readlink -f`/`realpath` on the script.** Resolving the per-file link lands in the bubblebox store, away from sibling files.
- **Never write into an installed skill directory.** Files there are links into the bubblebox store; writing through one edits the store blob. Tools that grow a skill's content (`design/library/design-fetch`) write into the `~/Code/cn` checkout instead.
- **Host-only skill → per-skill `dst`.** A second `[[files]]` entry with `dst = ".agents/skills"` in a host profile *replaces* the shared one (include merging is keyed by `dst`), silently dropping every shared skill on that host.
- Name a command in the skill text directly (e.g. `publish-artifact`) rather than only pointing at another skill, so an agent that lacks the other skill still knows what to run.

## Known gaps (bubblebox 0.6.1)

- **No lock-only command.** Regenerating a `profile.lock` means a full `bubblebox apply` of that profile on its own host (it also installs units, quadlets, and secrets), so skill edits made from another host leave the lock stale. That is harmless — apply hashes the files from the profile either way and only warns that it cannot mirror the lock into the Nix store — and committed locks already drift from realized generations (bees, 2026-12-14). On think, `cjust bubblebox-apply` rewrites the lock in the checkout; commit it. A `bubblebox lock` subcommand would close this.
- **Removing a skill leaves empty directories** under the two roots (bubblebox removes its links, not the directories it created). Harnesses skip directories without a `SKILL.md`; delete them by hand if they bother you.
- **Same-`dst` entries replace each other across `include`** instead of merging or erroring — hence the per-skill `dst` rule above.
