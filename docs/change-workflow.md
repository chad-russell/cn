# Change Workflow

How changes reach the hosts: branches, PRs, CI checks, auto-deploy, rollback, manual deploys, and installs. The short version is in the root [AGENTS.md](../AGENTS.md#making-changes); this page is the detail.

## Agent Identity on Forgejo

Agent sessions act on Forgejo as the `glen` Forgejo user — never `chad` — so Chad's approvals/merges stay distinct from agent-authored changes. Mechanics:

- API/PRs: `secrets/forgejo-token.age` (deployed as `FORGEJO_TOKEN` on `bee`, `bees`, and `think`; scopes `write:repository,write:issue`). Rotate with `forgejo admin user generate-access-token -u glen -t <name> --scopes ...` on the gateway (as the `forgejo` user, `FORGEJO_WORK_DIR=/var/lib/forgejo`), then re-encrypt the agenix file.
- Pushes (preferred — works on `bees`, `bee`, and `think` without Proton Pass): push inline over HTTPS using `FORGEJO_TOKEN` so the token is never written to `.git/config`: `git push "https://glen:${FORGEJO_TOKEN}@git.crussell.io/chad/cn.git" <branch>`. On `bee`, the SSH key **"glen forge SSH key (bee)"** (Proton Pass, Glen vault) also works if staged to a `0600` temp file with `GIT_SSH_COMMAND='ssh -F /dev/null -i <keyfile> -o IdentitiesOnly=yes'`.
- Commits: author as `Glen <glen@noreply.git.crussell.io>` (the account's email, so Forgejo links the avatar).
- Origin: pushes go to Forgejo (`git.crussell.io/chad/cn`, user `git`, SSH port 2222) over Nebula, where there are no rate limits; the GitHub mirror syncs out automatically.
- `tea` on bee still carries a `chad` login in `~/.config/tea` (outside agent sandboxes) — agents use the API directly; Chad owns the tea config.
- **Chad reviews every PR before merge (2026-09-24).** Agents open PRs and watch checks — never merge, never self-approve. After his merge, the deploy/image-build follow-up is agent work again.

## The Normal Path — PR → Checks → Auto-Deploy

Infrastructure changes go through Forgejo Actions (`.forgejo/workflows/`):

1. **Branch + PR.** Push a branch, open a PR against `main` — agents through the API; with Chad's own login, `tea pr create --repo chad/cn --base main --head <branch> ...`.
2. **PR checks** (`ci.yml`, bees runner, `nix-host` label): `treefmt --ci`, `scripts/check-repo.sh`, then `nix flake check` — the flake's checks BUILD every host toplevel, so this is a real build gate, incremental on bees's persistent store. Branch protection on `main` requires the check before merging.
3. **Merge → deploy** (`deploy.yml`): evaluates all deployable host toplevels in one `nix eval --json .#deployToplevels` call and compares each outPath against `readlink /run/current-system` on the target; deploys only where they differ (a `modules/` change fans out to every host it touches; a `hosts/bee/`-only change deploys just bee). Both remote hosts (switched in parallel) and the detached `bees` self-switch (`systemd-run`, registering the system profile generation before switching) go through the same `nix run .#deploy --` app as the manual path. `think` is never deployed: it is applied at the laptop ([hosts/think/README.md](../hosts/think/README.md), "Applying changes").
4. **Watch / retry**: runs at https://git.crussell.io/chad/cn/actions; job logs from any host with gateway root SSH: `scripts/ci-log.sh [run]` (run = the number in the Actions URL, or omit for latest; this Forgejo build predates the Actions log API, so the script reads the zstd logs straight off the gateway's actions_log storage). Failures ping Discord `#infra` via `homelab-notify`. Check what actually switched before choosing [rollback](#rollback) or retrying via **Run workflow**.

Job shells execute as `crussell` on bees (host-exec runner, per-host override in `hosts/bees/forgejo-runner.nix`). Single-user forge with registration disabled — only chad/glen can trigger runs — but treat PR job definitions with the same care as shell access to bees.

### What else CI does

- **Automated weekly bump PRs.** `update-flake.yml` (Mondays 09:23 UTC) refreshes `flake.lock` via `scripts/bump-flake-inputs.sh`, `update-bubblebox.yml` (Mondays 09:50 UTC) refreshes stale `profile.lock` digests against `https://bubblebox.internal.crussell.io` via `scripts/bump-bubblebox-locks.sh`, and `check-updates.yml` (Mondays 10:15 UTC) alerts on pinned container/package releases — and on Gloo model catalog drift: a model curated in `lib/models.nix` that Gloo retired, deprecated, or re-priced upstream (fix by editing that file; it feeds both Hermes and OpenCode).
- **Open PRs stay current with main.** After every merge, `pr-autoupdate.yml` merges `main` into each open PR that is behind (Forgejo's update API, as glen), which re-runs CI on the PR. A PR whose merge has a real textual conflict gets a comment listing the files, plus a Discord `#infra` ping; resolving it is agent work, so hand the PR link back to an agent.
- **Agents: one PR per independent change.** If a PR depends on another one, say so in its description and base it on that branch, not on `main`.
- **Deploys queue instead of cancelling.** Two deploys never run at once: a second one waits, because a deploy cancelled mid-switch is worse than a queued one.
- **Retry after a failed deploy** uses the `workflow_dispatch` trigger ("Run workflow" in the Actions UI): a run on current main re-evaluates drift and deploys only what changed. This Forgejo build has no re-run API.

## Rollback

On the affected NixOS machine, pause deployments and inspect the running system
and the system profile. A failed job can leave them pointing at different builds.

```bash
readlink -f /run/current-system
readlink -f /nix/var/nix/profiles/system
sudo nix-env --profile /nix/var/nix/profiles/system --list-generations
```

If the host cannot boot, select a known good generation from the boot menu
at the console. Otherwise, **only if the preceding profile generation is the
one you want**, run `sudo nixos-rebuild switch --rollback` on that host. This
activates an existing local build and can restart services. Keep a console or
independent access path available. A rollback leaves mutable state in place:
check database migrations and preserve data before downgrading an application.

Verify `/run/current-system`, `systemctl --failed` and a real client request.
Revert or fix the offending change on `main` before resuming deployments;
the next deploy will reconcile any drift. See [recovery](recovery.md) for
missing data or unavailable hosts.

## Manual Deploy (Fallback)

Standard deploy — use the helper script from bee (or bees):

```bash
~/Code/cn/scripts/deploy.sh bee          # build+switch bee from origin/main
~/Code/cn/scripts/deploy.sh bees         # build+switch bees (local switch on bees)
~/Code/cn/scripts/deploy.sh bee bees     # multiple at once
~/Code/cn/scripts/deploy.sh gateway      # build on bees, push closure to gateway
```

The helper fast-forwards a clean `main` on bees to `origin/main`. It stops if that checkout is on another branch, has tracked changes, or contains unmerged commits. It runs the deploy app detached on bees and tails its log, so a session restart on bee only interrupts the log viewer.

Manual fallback (raw commands on bees):

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6
cd ~/Code/cn && git pull
nix run .#deploy -- bees      # local switch on bees (no SSH-to-self)
nix run .#deploy -- bee       # build on bees, push closure to bee
nix run .#deploy -- bee bees  # multiple at once
nix run .#deploy -- gateway   # build on bees, push closure to gateway
```

If `bees` is down, use a verified local checkout on the affected host. Compare
the commit with a known good revision; the [GitHub mirror](https://github.com/chad-russell/cn)
may lag. A cold build may still require private Forgejo inputs and release
assets. Check access as the building user; root may lack the user's Git SSH key.
If the build cannot fetch dependencies, use [rollback](#rollback) or restore
Forgejo first. Example on `bee` with a clean checkout:

```bash
cd ~/Code/cn
git status -sb
git log -1
nixos-rebuild build --flake .#bee
# After successful build and review, with independent access:
sudo nixos-rebuild switch --flake .#bee
```

## Install

Install/wipe a new host with nixos-anywhere (requires mandatory safety flag).
Before wiping anything, verify backups, target disk IDs and the [replacement
key plan](recovery.md#recover-the-dependencies). **The NAS disk layout includes
the data pool.** Keep surviving disks isolated from destructive installation.
**Not for `think`**: the app refuses it (no `installUser`), and the laptop has no scripted
install at all — [hosts/think/README.md](../hosts/think/README.md) ("Reinstall") says what one takes.

```bash
# WARNING: destructive. The flag is mandatory to prevent confusing install with deploy.
nix run .#install -- bees 192.168.20.41 --i-understand-this-wipes-the-disk
nix run .#install -- bee 192.168.20.105 --i-understand-this-wipes-the-disk
```

## Validation Commands

For a repo check failure, start with [the list of checks](../scripts/repo_checks/__main__.py).
`inventory.py` checks Git, secrets and Nebula; `bubblebox.py` checks profiles and
locks; `caddy.py` checks routes against the service map; `docs.py` checks skill
references and links. The shell wrapper also runs the tests, Python compilation,
ShellCheck, Justfile parsing and the Podman stub tests.

```bash
# Repo hygiene (same entry point as CI)
nix develop -c ./scripts/check-repo.sh

# Just the Python regression tests, from the repo root
python3 -B -m unittest -v scripts.tests.test_repo_checks

# Build gate: every host toplevel (what ci.yml runs) — incremental on bees
nix flake check

# Eval a single host
nix eval .#nixosConfigurations.bees.config.networking.hostName --raw

# Build without switching
nix build .#nixosConfigurations.bees.config.system.build.toplevel

# Format check (no changes if clean)
nix develop -c treefmt --ci
```

The flake only sees files git tracks: `git add` new files before evaluating.
