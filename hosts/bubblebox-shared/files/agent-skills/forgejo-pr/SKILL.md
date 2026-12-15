---
name: forgejo-pr
description: Open and inspect Forgejo pull requests on git.crussell.io from an agent shell — the working token path (agenix over root SSH; tea's config token is revoked). Use when opening a PR, checking PR/CI status, or when a `tea` command failed with "access token does not exist".
---

# forgejo-pr — PRs on git.crussell.io without tea

**One command:**

```sh
~/.agents/skills/forgejo-pr/scripts/pr.sh open glen/my-branch "Title" body.md
```

(branch must already be pushed to origin; `body.md` is the PR
description file — never leave a PR body empty, per the repos' house
rules). Also: `pr.sh list`, `pr.sh view <nr>`, `pr.sh ci <nr>`.

## Why agents keep getting confused (read once)

1. **`tea` is a trap on this host.** `~/.config/tea/config.yml` has a
   login whose token was REVOKED server-side: every authed call dies
   with `access token does not exist [sha: …]`. That error means "the
   server deleted this token" — nothing you can fix from the client.
   Do not debug tea; do not `tea login add` with a guessed token. If
   this file still lists a stale login, remove it
   (`tea logins remove glen`) so the next agent fails fast instead.
2. **The working token is an agenix secret.** `forgejo-token.age`
   (cn) → `/run/agenix/forgejo-token` on bee, content
   `FORGEJO_TOKEN=<40-hex>` (strip the prefix, strip the newline).
   Agent shells CANNOT sudo locally (no-new-privileges); the
   documented privilege path is root SSH:
   `ssh root@10.10.0.12 cat /run/agenix/forgejo-token`.
3. **The token is REPO-scoped.** `GET /api/v1/user` returns 403 —
   that is expected, not a bad token. Never "test" the token against
   `/user`; test against `GET /api/v1/repos/<owner>/<repo>` (200).
   PR create/list on `chad/*` repos works (verified: PRs #58, #59).
4. **Never write the token anywhere** — no files, no logs, no
   commits, no tea config. The script keeps it in a shell variable
   for one curl and drops it. If the token ever 401s on repo
   endpoints too, it was rotated — ping Chad; do not hunt for
   replacements in Proton Pass (the `git.crussell.io` item there is
   Chad's personal login, not an agent token).

## What the script does

`pr.sh` reads the token over root SSH each run, talks to
`https://git.crussell.io/api/v1` with curl, JSON-encodes via python3,
prints the PR number and URL. Defaults: base `main`, repo `chad/hod`;
override per command (`pr.sh open <head> <title> <body> [base]
[owner/repo]`). SSH failures surface as errors — if root SSH is down,
say so and stop rather than improvising auth.

## Ops notes

- Updating this skill: edit
  `hosts/bubblebox-shared/files/agent-skills/forgejo-pr/` in the cn repo and
  open a PR; bubblebox links it into `~/.agents/skills` and
  `~/.claude/skills` on deploy.
- The genuinely clean long-term fix is a scoped, revocable agent
  token in the Proton Pass Glen vault (the household's agent lane),
  minted by Chad in the Forgejo UI — then this script's `token()`
  swaps to `pp-read.sh` and the root-SSH hop disappears. Until that
  item exists, agenix-over-SSH is the one true path.
