---
name: homelab-ops
description: Privilege paths, unit restarts, and cn deploy mechanics on bee/bees/nas/gateway from an agent shell — the operating rules and traps that are easy to get wrong. Use before restarting services, deploying hosts, or running any root action in the homelab.
---

# Homelab ops — privilege paths, unit restarts, cn deploy mechanics

Topology truth: `~/Code/cn/AGENTS.md`; deploy basics: run `~/Code/cn/scripts/deploy.sh <host>`.

## Privilege paths (read before any root action)

The agent shell's PATH does NOT include `/run/wrappers/bin`, so bare
`sudo` resolves to the unwrapped store binary and fails with a misleading
"must be owned by uid 0" setuid error (2026-09-14 lesson — sudo was never
broken; the path was). Passwordless sudo for wheel is on
(`modules/base-server.nix`).

- **bee:** `/run/wrappers/bin/sudo systemctl <verb> <unit>`, or `ssh
  root@10.10.0.12 systemctl …` (Nebula key auth). Plain ssh works from
  agent shells since 2026-09-23, when cn ab249b5 set
  `programs.ssh.systemd-ssh-proxy.enable = false` — the default include
  of the root-owned store file used to fail OpenSSH's security check
  inside sandbox user namespaces (`ssh -F /dev/null` was the old
  workaround). crussell's USER units: `systemctl --machine=crussell@.host
  --user <verb>` over that root SSH.
- **bees:** `ssh -o IdentitiesOnly=yes crussell@10.10.0.6
  '/run/wrappers/bin/sudo systemctl …'` — absolute wrapper path there too.
  **nas / gateway:** same ssh-then-wrapper-sudo pattern.
- polkit denies crussell bare `systemctl restart/start` of system units —
  that "Access denied" is expected, not a fault.

## Unit operations

After any restart, verify EVERY time: `systemctl is-active <unit>` plus
`journalctl -u <unit> -n 20 --no-pager`. Never kill-to-restart: units use
`Restart=on-failure`, so a caught SIGTERM exits cleanly with no revival —
the unit stays DOWN. Never run a service's launcher by hand outside
systemd; a detached rescue sourcing the unit's EnvironmentFiles is a LAST
resort — log to a file, announce it, fold it back under the unit. Before
restarting anything that serves sessions, commit pending `/var/lib/dsh`
changes (`git -C /var/lib/dsh`) so a restart that eats your own session
loses nothing.

## DSH_HOME is data, not nix (reload semantics)

`/var/lib/dsh` (settings.yaml, presets, `@glen/*` packages) is read at
process start; a cn deploy does NOT restart anything that only changed
there. `settings.yaml` hot-reloads (effective next request). Preset and
plugin edits need process restarts — Node's ESM cache pins the old
module. `dsh-web.service` serves every web session: restarting it kills
the invoking session, so schedule it LAST in any batch (detached `setsid
nohup bash -c 'sleep 10; … restart' &` or root-SSH `systemd-run`), warn
that the GUI blips, finish the reply first.

## Deploys — what the cn AGENTS.md doesn't say

- **Retry:** this Forgejo build has no re-run API — retry is the
  workflow_dispatch trigger ("Run workflow" on current main), which
  re-evaluates drift and deploys only what changed. Watch via the
  Actions UI or `~/Code/cn/scripts/ci-log.sh`.
- **bee self-deploy bounce:** activating a new generation on bee
  restarts dsh-web mid-activation. Finish decoupled via root SSH:
  `systemd-run --collect --unit=finish-bee-switch /nix/store/<new-gen>/
  bin/switch-to-configuration switch`. If the deploy died before the
  profile was set, also pin the GC root (`nix-env --profile
  /nix/var/nix/profiles/system --set /nix/store/<gen>` — absolute
  nix-env path; transient units have minimal PATH), then verify
  `readlink /run/current-system` matches the newest `system-*-link`.
- **Manual multi-host runs:** grep the log for EVERY `>>> <host> done.`
  line (arg-splitting bug class). A failed unit at switch time (exit 4)
  aborts the remaining hosts silently.
- **bees-down fallback (proven):** build on the target as crussell —
  `cd ~/Code/cn && git pull && nix build --print-out-paths --no-link
  .#nixosConfigurations.<host>.config.system.build.toplevel` (repo must
  be user-owned; root-run nix build dies on libgit2) — then activate via
  root SSH + `systemd-run … switch-to-configuration switch`.
- Deploys restart only units whose nix definitions changed; expect your
  session to survive deploys of OTHER hosts only.

## nix gotchas that bite ops

- `writeShellScript` + string-concat produces a bogus store path
  (`…-xmore`, exit 127, switch exit 4) — build the body as one string or
  use the unit's native `script = ''…''`.
- shadow 4.19 `newuidmap`: a unit's primary `Group` for a real login user
  must be that user's passwd group or rootless podman dies (exit 125);
  shared groups go in `SupplementaryGroups`.
- Sockets binding a Nebula IP lose the 26.05 boot race — `FreeBind=true`
  plus wants/after/partOf the nebula unit.
- `system.stateVersion` never bumps; the flake only sees git-TRACKED
  files (`git add` before eval-gating); treefmt may rewrite files beyond
  your change — `git checkout --` formatter churn you didn't author.
- Long closure pushes (5–8 min) blow tool timeouts — start detached and
  poll; never fire a second deploy while one runs.

## Python one-offs on bee

`uv` everywhere (in systemPackages): one-liners
`uv run -q --no-project --with pytz python -c …` (repeat `--with`, always
`--no-project` near a pyproject); helpers as PEP 723 scripts. Cache never
self-cleans.

## Hard rules

1. Lockout-sensitive units — nebula, sshd, networking, gateway caddy —
   are never restarted on the agent's own initiative; require the user's
   explicit confirmation in the same request (the requester is often on
   a phone whose path runs through exactly that infrastructure).
2. Narrowest action: unit restart > deploy; `restart` > enable/mask/edit.
   Unit files come from nix — never edit under /etc directly.
3. Verify after every operation (`is-active`, log tail, health endpoint);
   report what you saw, not what you assume.
4. Secrets stay where they live — reference agenix/EnvironmentFile paths
   and variable names only, never contents (agenix `secrets/*.age`;
   Nebula `nebula/pki/*.key.age`).
