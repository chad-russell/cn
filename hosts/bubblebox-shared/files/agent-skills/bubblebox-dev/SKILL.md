---
name: bubblebox-dev
description: bubblebox engine + bubblebox-pkgs development runbook (repos ~/Code/bubblebox, ~/Code/bubblebox-pkgs on bee) — agent-shell environment facts, the containerized build/test loop, package add/bump + verify loop, the nightly CI unit on bee, cache publishing model, and the wiki/cn cross-repo map. Use when working on either bubblebox repo: engine internals, adding or maintaining packages, or debugging the nightly CI.
---

bubblebox is a userspace, no-sudo, relocatable, content-addressed package
manager (OCI image → composefs descriptor in a shared store; entrypoints
compose packages at runtime into a bwrap sandbox; self-contained binary
cache). Four repos/hosts, one system:

- **`~/Code/bubblebox`** (engine, branch `master`) — Rust workspace: `cli/`
  (the `bubblebox` binary) + `fuse-mount/` (`bubblebox-fuse`). No bash.
- **`~/Code/bubblebox-pkgs`** (packages, branch `main`) — `<pkg>/Containerfile`
  + optional `entrypoint.toml` + `metadata.toml` + `smoke.toml`; its
  `AGENTS.md` (read in full before authoring) + `DESIGN-ecosystem.md` govern
  archetypes, pins, campaigns, CI bar, trust model. `tools/verify.sh` is the
  harness; `tools/nightly.sh` is the CI entrypoint.
- **`cn`** — consumer side: `hosts/think/bubblebox/profile.toml` (desired
  set) + `hosts/think/Justfile` (`bubblebox-*` recipes incl. publish).
  Deploying cn is the maintainer's, never the agent's.
- **bees** — hosts the cache: caddy serves
  `https://bubblebox.internal.crussell.io` from `/var/lib/bubblebox-cache/`.
- **bee** — agent host + the nightly CI (below). All engine dev happens here.

Wiki = documentation home: `https://git.crussell.io/chad/bubblebox/wiki/raw/<Page>`
(Architecture, Build-and-Run, Entrypoints, Gotchas, Decisions **binding**,
Status, Testing, feature spokes). Push doc changes via a clone of
`ssh://git@git.crussell.io:2222/chad/bubblebox.wiki.git`.

## Hard rules

Commit early and often, small well-scoped commits, never bank a diff; commit
format `<area>: <imperative summary>`. **Never merge a package you haven't
built and run** — evidence = verify.sh output in the commit/PR. Never trigger
cn rebuilds/deploys against live machines. Publishing to the cache is a
signed workflow_dispatch action (`publish.yml`) — do it only when asked.
Cross-repo changes land one commit per repo. A CLI command-surface change
usually needs matching `cn` Justfile/profile edits — flag it, don't sneak it.

## Agent identity (glen) — attribution + PR approval

Agent work on the forge is attributed to the **glen** user (distinct from
chad), so history and the UI show what's agent-made, and chad can APPROVE
agent PRs (branch protection on bubblebox-pkgs/main: 1 approval for
non-admins; admins bypass):

- Commits: `Glen <glen@crussell.io>` (per-repo git config in bubblebox,
  bubblebox-pkgs, skills; explicit `-c user.name=… -c user.email=…` in the
  mixed-authorship cn repo).
- Pushes: `GIT_SSH_COMMAND='ssh -F /dev/null -o IdentitiesOnly=yes -i
  ~/.ssh/id_ed25519_glen'`.
- PRs / workflow dispatches: read the DURABLE glen token from Proton Pass —
  item `forgejo/glen-agent-token` (Glen vault), field `API Key`
  (write:repository). Never print it; use it as `Authorization: token <tok>`
  for PR create / close / comment via the Forgejo API. Rotation: chad mints
  via gateway or UI and updates the Pass field. Gotchas: the item TITLE
  contains a slash, so `pass://Glen/forgejo/glen-agent-token` does NOT
  resolve — resolve the item by full id from `pass-cli item list Glen
  --output json`, then `pass-cli item view --vault-name Glen --item-id <id>
  --field "API Key"`; and do NOT verify repo-scoped tokens against
  `/api/v1/user` (needs read:user — false negative) — hit a repo endpoint
  instead. (Legacy one-shot minting via gateway root SSH is retired.)
- NEVER approve or merge own PRs — that's the human gate. Everything to
  bubblebox-pkgs main goes through a PR + chad's approval. The glen token is
  repo-write only: it cannot approve or merge, by scope.

## Agent-shell environment facts (bee, DSH)

- **No host toolchain by design** (no rustup, no `dev` toolbox — the wiki's
  old `podman exec dev` loop is dead). Everything builds in
  `docker.io/library/rust:bookworm` via rootless podman.
- Default DSH sandbox has read-only `/run/user/1000` and a **private /tmp** —
  podman, FUSE, bwrap, and isolated-store tests all need the session's full
  file-access mode. Run build/verify commands under it (or ask the user to
  relax the policy).
- **`--userns=keep-id` is broken from the agent shell** (`crun: readlink ''`
  error). Don't use it — rootless podman's default mapping already makes
  container-root ≡ host crussell, so artifacts come out correctly owned.
  (`~/Code/bubblebox/scripts/build-portable.sh` uses keep-id and needs a real login shell;
  from the agent shell use the direct invocation below.)
- **All ssh needs `-F /dev/null`** (bad-perms systemd ssh_config include):
  `ssh -F /dev/null …`, and `GIT_SSH_COMMAND='ssh -F /dev/null'` for every
  git fetch/push. Key `bee-agent` authenticates as Forgejo user `chad`.
- `XDG_RUNTIME_DIR` is unset; the engine's RUN_DIR falls back to
  `/run/user/1000` — fine under full access.
- NixOS setuid helpers live in `/run/wrappers/bin`, which non-login PATHs
  lack (the `sudo` lesson, and formerly `fusermount3` — engine commit
  8d59009 now resolves the wrapper itself; pkgs scripts prepend it too).
- `cargo test --release` does **not** relink `release/bubblebox` — run an
  explicit `cargo build --release` when you need the binary.

## Engine loop (validated 2026-09-22)

```bash
cd ~/Code/bubblebox
# build + test in the container (default userns; ~25s warm build):
podman run --rm -v "$PWD":/src -v "$HOME/.cache/bubblebox/portable-cargo":/cargo \
  -w /src -e CARGO_HOME=/cargo -e CARGO_TARGET_DIR=/src/target-bookworm \
  docker.io/library/rust:bookworm cargo build --release --workspace
# same invocation with `cargo test --workspace` for the suite (99 tests).
# Binaries land side-by-side in target-bookworm/release/{bubblebox,bubblebox-fuse}
# (exe-adjacent FUSE resolution — no env var needed).
```

Functional check: `bubblebox doctor` (host deps), then the package-loop
verify below against an isolated store. Read wiki Gotchas before touching
mount/FUSE code. Cache-specific loops: wiki Testing page. `bubblebox plan
[--refresh] [--json]` is the read-only dry-run of apply (packages, wrappers,
files, units, would-be generation id; exits 1 when apply would fail) — use it
before apply when touching profile/reconcile code, and `--json` is the stable
contract for scripted checks. `bubblebox source packages|search <term>
[--json]` enumerates/searches a source's packages via their metadata cards.
After engine
changes that affect the CI: `cp target-bookworm/release/bubblebox{,-fuse}
~/.local/share/bubblebox-ci/bin/` and push — the nightly uses that pair.

## Package loop (add / bump / maintain)

Author per `bubblebox-pkgs/AGENTS.md`: archetype decision tree, pinned
bases + sha256-verified fetches, `--locked` cargo installs, comments that
explain WHY, `/persist` state pattern, compose-don't-vendor. Then:

```bash
cd ~/Code/bubblebox-pkgs
ISOL=/tmp/bb-check && rm -rf $ISOL && mkdir -p $ISOL/config
cat > $ISOL/config/sources.toml <<EOF
[[source]]
name = "personal"
kind = "local"
path = "$PWD"
EOF
BUBBLEBOX_BIN=~/Code/bubblebox/target-bookworm/release/bubblebox \
BUBBLEBOX_DATA_DIR=$ISOL/data BUBBLEBOX_RUN_DIR=$ISOL/run \
BUBBLEBOX_CONFIG_DIR=$ISOL/config tools/verify.sh <pkg>
$BUBBLEBOX_BIN unmount <pkg>   # verify leaves smoke mounts up
```

Commit `<pkg>: add <version> (<archetype>)` (or `<pkg>: bump …`), one package
per commit, then push (`GIT_SSH_COMMAND='ssh -F /dev/null' git push origin
main`) — the nightly only sees pushed commits. Campaigns: batches ≤10,
A→C→B→GUI-B order, dedup first (incl. virtual entrypoints + imports
territory → `imports.toml`). Maintenance duties: fedora pin moves on rebase
day (all B packages in one sitting), version bumps pinned+verified, the
`--locked` retrofit debt list in AGENTS.md §11.

## Nightly CI (bee) — bubblebox-pkgs-nightly

systemd **user** unit (linger on), timer 04:17 +30m jitter, `Persistent`.
Requirements: `~/src/bubblebox-pkgs` (git clone of origin — nightly.sh does
`git pull --ff-only`) and `~/.local/share/bubblebox-ci/bin/{bubblebox,
bubblebox-fuse}`. Runs `tools/verify.sh --all` in an isolated store under
`~/.local/state/bubblebox-nightly`; never publishes. Inspect:

```bash
ssh -F /dev/null root@10.10.0.12 'journalctl _SYSTEMD_USER_UNIT=\
bubblebox-pkgs-nightly.service _UID=1000 --no-pager | tail -20'
# start a validation run:
ssh -F /dev/null root@10.10.0.12 'systemctl --machine=crussell@.host \
--user start --no-block bubblebox-pkgs-nightly.service'
```

History: red Sep 5–19 2026 (unit PATH lacked /run/wrappers/bin →
fusermount3 EPERM; fixed engine-side 8d59009 + script-side af90b61) and
dormant Sep 19–22 (the ~/src checkout had vanished). Trust but verify: a
skipped run reports nothing — check `Condition: start condition unmet`.

## Forgejo CI (bees runner) — bubblebox-pkgs PR gate (P1, 2026-09-22)

`~/Code/bubblebox-pkgs/.forgejo/workflows/verify.yml` runs
`nightly.sh --changed origin/main` on the **bees** runner
(`runs-on: nix-host` — the label exists only on bees; gateway/Hetzner runs
no runner by policy). Runs by default; a `CI_DISABLED=true` variable pauses
it (this Forgejo's variables API can't CREATE variables). The engine is
built in-job via build-portable.sh — warm caches under /var/tmp/bb-ci
(persistent clone + cargo registry) make rebuilds ~0.1 s.
`BUBBLEBOX_SIGNING_KEY` is a chad/bubblebox-pkgs repo secret (pubkey
10c3f915…7112f0 — publish-side only until DESIGN-gitops P3). Job logs are
NOT fetchable via the unauth API — read them on gateway at
`/var/lib/forgejo/data/actions_log/<owner>/<repo>/*/*.log.zst` (zstd -d),
or have steps tee to /var/tmp/bb-ci/. Jobs force cgroupfs via
CONTAINERS_CONF (crun's sd-bus to the user systemd gets EPERM in the
service context); paths exported via $GITHUB_ENV MUST be absolute; no
heredoc bodies inside run: blocks (they break the YAML block-scalar
indentation — use printf). hostPackages is an allowlist: any new tool the
pipeline shells out to (gzip was the case) needs a cn commit + bees
redeploy. Push-to-main runs verify nothing (--changed vs HEAD==main is
empty) — the gate bites on pull_request events. `nightly.yml` runs the
whole-repo verify at 08:17 UTC on the same runner (separate
RUN_HOME=/var/tmp/bb-nightly-ci; runs parallel to the bee systemd timer
until retirement per DESIGN-gitops D7; nightly job logs only land in
actions_log/ at completion — mid-run watch `ps -u crussell` on bees).
Remaining phases (publish workflow, release artifacts): DESIGN-gitops.md
in bubblebox-pkgs.

## Engine releases (P4)

`git tag -a vX.Y.Z && git push origin vX.Y.Z` on the engine repo fires
`release.yml` on the bees runner: builds the portable tarball and attaches
it to the Forgejo release (find-or-create; ids parsed with python3 — never
sed). bubblebox-pkgs nightly.yml + publish.yml PIN the release tarball
(ENGINE_VERSION in each workflow — bump deliberately on a new engine
release); the PR gate still builds engine master as the engine canary.
Consumers install from
https://git.crussell.io/chad/bubblebox/releases — the hand-copied
bubblebox-ci/bin pair on bee is obsolete once the P2 timer retires.

## Publishing + trust

thinkpad `cjust bubblebox-publish` = `push --stage-dir` (hardlinks under
BUBBLEBOX_DATA_DIR) + rsync to `bees:/var/lib/bubblebox-cache/`. ORDERING
TRAP: publish BEFORE `apply --refresh`, else the stale cache index rolls
freshly built hosts back. Internal cache signs with
`BUBBLEBOX_SIGNING_KEY` (E1); public cache is gated on
`metadata.toml redistribution = "ok"`. If asked to publish from bee: build
in an isolated store, `push --stage-dir`, rsync `-e "ssh -F /dev/null"` to
bees — but default to leaving it thinkpad-side.
