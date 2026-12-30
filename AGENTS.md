# AGENTS.md

Root navigation and operating guide for agents working in this personal infrastructure repository.

**Read this first.** The repository uses a unified Nix flake. Prefer the Nix configuration and live host state over older docs when facts disagree.

Last reviewed: **2026-12-14**.

This file is the hub: the rules, the machine registry, the repo map, the change workflow, and the traps that are easy to get wrong. Per-host runbooks and step-by-step procedures are spokes that you read on demand — see [Where to Look](#where-to-look). Keep this file short: when you add a service, change a procedure, or learn a trap, update the spoke that owns it.

## Ground Rules for Agents

1. **Source of truth:** `flake.nix`, `hosts/*/*.nix`, `modules/*.nix`, and live host state are authoritative.
2. **Use Nix for host config changes** whenever possible. Deploy with `nix run .#deploy -- <host>` run **from `bees`** (the deploy origin — see [Making Changes](#making-changes)).
3. **Git origin is Forgejo:** `ssh://git@git.crussell.io:2222/chad/cn.git` (bee + bees checkouts). GitHub `chad-russell/cn` is an automatic **push mirror** — every push to Forgejo syncs out; never push to GitHub directly.
4. **Caddy route source lives in `hosts/bees/caddy/`** and is served by native NixOS `services.caddy` (`pkgs.caddy.withPlugins` with Route53 DNS-01 in `hosts/bees/caddy.nix`); deploying `bees` triggers an automatic zero-downtime `caddy reload` whenever `Caddyfile` or `routes/*.caddy` change.
5. **Never commit plaintext secrets.** Existing plaintext secret-like files should be treated carefully; do not print or copy their contents into docs, logs, or chat unless explicitly necessary.
6. **When unsure, verify live state over SSH** using the [SSH Access](#ssh-access) notes.
7. **Never restart lockout-sensitive units on your own initiative** — nebula, sshd, networking, gateway caddy. They need the user's explicit confirmation in the same request: the requester is often on a phone whose path runs through exactly that infrastructure.

## Where to Look

Spokes are plain files in this repo. None are loaded automatically — read one when a task touches its area.

| When your task is… | Read |
| --- | --- |
| Outage triage, missing data, host loss or a restore drill | [docs/recovery.md](docs/recovery.md) |
| Looking up any public/internal route, host, port, unit, or non-HTTP overlay service | [docs/service-map.md](docs/service-map.md) |
| Anything under `hosts/bees/`: a bees service, internal Caddy routes, Beszel | [hosts/bees/README.md](hosts/bees/README.md) |
| Anything under `hosts/bee/`: bee's quadlets and user units | [hosts/bee/README.md](hosts/bee/README.md) |
| Shared headless server bubblebox CLI profile on `bee` and `bees` | [hosts/server-bubblebox/README.md](hosts/server-bubblebox/README.md) |
| Storage, or public ingress and `*.crussell.io` routes | [hosts/nas/README.md](hosts/nas/README.md), [hosts/gateway/README.md](hosts/gateway/README.md) |
| Nebula overlay, certs, lighthouses, adding a machine | [nebula/README.md](nebula/README.md) |
| Adding or rotating a secret, or placing the age identity on a reinstalled host | [secrets/README.md](secrets/README.md) |
| Anything under `modules/`: a shared module | [modules/README.md](modules/README.md) |
| Adding or changing an agent skill (`SKILL.md`) | [docs/agent-skills.md](docs/agent-skills.md) |
| Opening a PR, pushing as the agent, reading CI, manual deploy, rollback, install | [docs/change-workflow.md](docs/change-workflow.md) |
| Adding or updating a service (NixOS module, quadlet, Caddy route) | [docs/adding-a-service.md](docs/adding-a-service.md) |
| Creating or deleting anything under `~crussell` on bee/bees | [docs/home-directory-layout.md](docs/home-directory-layout.md) |
| Home Assistant (HAOS) | [hosts/homeassistant/README.md](hosts/homeassistant/README.md) |
| The `think` laptop (NixOS OS + bubblebox/`cjust` user layer, boot, disk layout, backups, Tailscale, Wycliffe VPN, reinstall notes) | [hosts/think/README.md](hosts/think/README.md) |
| Forgejo backup and restore, Immich's quadlet architecture, or Kaneo | [docs/forgejo-backup/](docs/forgejo-backup/README.md), [docs/immich/](docs/immich/README.md), [docs/kaneo/](docs/kaneo/README.md) |

## Repository Map

```text
.
├── flake.nix, flake.lock     # Unified NixOS flake: hosts, deploy/install apps, checks
├── AGENTS.md                 # This hub
├── README.md                 # Human-facing overview
├── treefmt.toml              # nixfmt (RFC 166) formatter config
├── hosts/                    # Per-host config; every deploy target has a README runbook
│   ├── bee/  bees/  nas/  gateway/   # NixOS deploy targets
│   ├── server-bubblebox/             # Shared headless server bubblebox CLI profile (bee + bees)
│   ├── think/                        # `think` laptop (NixOS + bubblebox/`cjust` user layer, restic excludes, Wycliffe VPN) — built by CI, applied on the laptop
│   └── homeassistant/                # HAOS docs + helper scripts, Nebula add-on, incident post-mortems
├── modules/                  # Shared NixOS modules (see modules/README.md)
├── lib/host-meta.nix         # Single source of truth: host → IPs + deploy metadata
├── lib/fleet.nix             # Addresses for Nix code + `@bees.nebula@`/`@registry@` placeholders in quadlets and Caddy routes
├── nebula/                   # Overlay network: PKI, config templates, scripts, README
├── pkgs/                     # In-repo packages (bubblebox, publish-artifact, monarch)
├── scripts/                  # deploy.sh, ci-log.sh, check-repo.sh, check-updates.sh, verify-immich.sh; podman-images.sh (plan, then apply a reviewed manifest; rig in scripts/tests/)
├── docs/                     # change-workflow, adding-a-service, home-directory-layout, service-map, agent-skills; topic runbooks
├── secrets/                  # Agenix-encrypted secrets, secrets.nix, README
└── .forgejo/workflows/       # ci.yml (PR checks), deploy.yml (merge → auto-deploy), update-flake.yml, check-updates.yml, pr-autoupdate.yml (keeps open PRs current with main)
```

## Current Architecture

```text
                          Internet
                             │
                             ▼
              ┌──────────────────────────────┐
              │ gateway — Hetzner VPS        │
              │ 178.156.171.212 / 10.10.0.2  │
              │ Caddy *.crussell.io ingress  │
              │ HTTP-01; backends via Nebula │
              └──────────────┬───────────────┘
                             │ Nebula
              ┌──────────────┴───────────────┐
                  ▼                      ▼
  ┌──────────────────────┐   ┌──────────────────────┐
  │ bees — production    │   │ bee — dev server     │
  │ 192.168.20.41        │   │ 192.168.20.105       │
  │ Nebula 10.10.0.6     │   │ Nebula 10.10.0.12    │
  │                      │   │ + LH 10.10.0.1       │
  └──────────┬───────────┘   └──────────┬───────────┘
             │ NFS media/photos/backups │ NFS: backups
             ▼                          ▼
  ┌──────────┴──────────────────────────┴───────────┐
  │ nas — NFS storage                               │
  │ 192.168.20.31 / Nebula 10.10.0.3                │
  │ media, photos, backups                          │
  └─────────────────────────────────────────────────┘

Also on LAN: homeassistant / HAOS at 192.168.20.51, Nebula 10.10.0.51.
Laptop: think / NixOS 26.11 (`hosts/think/`), including its bubblebox/`cjust` user layer.
```

Public DNS: `*.crussell.io` → `178.156.171.212` (gateway). Internal DNS: `*.internal.crussell.io` → `10.10.0.6` (bees) — internal clients reach bees directly over the overlay, bypassing the gateway.

## Machine Registry

| Host | LAN IP | Nebula IP | OS | Config | Purpose / services |
| --- | --- | --- | --- | --- | --- |
| `bees` | `192.168.20.41` | `10.10.0.6` | NixOS 26.11 | `hosts/bees/` | Production server and deploy origin: Caddy (**internal `*.internal.crussell.io` only**), Forgejo Actions runner (`nix-host`), Harmonia Nix cache (`nix-cache.internal`), zot OCI registry, Beszel hub, Paseo, `preview`, linkding, papra, Jellyfin, Sonarr, Radarr, Prowlarr, qBittorrent, Immich, Kaneo, nsfw-suite, on-demand ComfyUI / llama-server, Forgejo dump pull, restic backup. |
| `bee` | `192.168.20.105` | `10.10.0.12` + lighthouse `10.10.0.1` | NixOS 26.11 | `hosts/bee/` | Dev server: Nebula lighthouse (local LH `10.10.0.1` + Hetzner relay), Forgejo Actions runner (`ubuntu-latest:host`), Hermes Agent gateway, Paseo, `preview`, hindsight, artifacts, comfylab, tastyquant, Tailscale, `wol-watch` (wakes nas/bees), restic backup. |
| `think` | varies | `10.10.0.10` | NixOS 26.11 | `hosts/think/` | Laptop: GNOME, bubblebox tools + Flatpaks, native Nebula (`nebula@homelab`), Hermes Desktop (client for `bee`'s agent), Paseo daemon + Desktop, restic to S3. Not a deploy target — applied on the laptop with `nixos-rebuild`. |
| `nas` | `192.168.20.31` | `10.10.0.3` | NixOS 26.11 | `hosts/nas/` | NFS storage: media, photos, backups. Btrfs RAID1, btrfs-maintenance. |
| `homeassistant` | `192.168.20.51` | `10.10.0.51` | HAOS | `hosts/homeassistant/` (add-on + docs) | Home Assistant OS. Nebula via local add-on. |
| `gateway` | `178.156.171.212` | `10.10.0.2` | NixOS 26.11 | `hosts/gateway/` | Hetzner Cloud VPS: **Caddy public TLS ingress** for `*.crussell.io` (HTTP-01, reverse-proxies to backends over Nebula). Nebula lighthouse/relay. Forgejo (`git.crussell.io`). |

## SSH Access

Use the ed25519 key and force identities when automating:

```bash
ssh -o IdentitiesOnly=yes <user>@<host>
```

**Prefer Nebula overlay IPs over LAN IPs** — Nebula is always reachable regardless of physical network location.

Active targets:

```bash
# Production server (deployed as crussell with sudo)
ssh -o IdentitiesOnly=yes crussell@10.10.0.6          # bees (Nebula)
ssh -o IdentitiesOnly=yes crussell@192.168.20.41      # bees (LAN fallback)

# Dev server + lighthouse (deployed as crussell with sudo)
ssh -o IdentitiesOnly=yes crussell@10.10.0.12         # bee (Nebula)
ssh -o IdentitiesOnly=yes crussell@192.168.20.105     # bee (LAN fallback)

# Hetzner gateway
ssh -o IdentitiesOnly=yes root@10.10.0.2              # gateway (Nebula)
ssh -o IdentitiesOnly=yes root@178.156.171.212        # gateway (public IP)
```

Home Assistant SSH: see `hosts/homeassistant/README.md` and helper scripts under `hosts/homeassistant/scripts/`.

## Making Changes

**Deploy origin is `bees`.** All NixOS builds and deploys originate from `bees` itself — the most powerful machine and always on. Builds happen on `bees`; the resulting closure is pushed to the target over Nebula and switched. When the target *is* `bees`, the deploy script does a direct local switch (no SSH-to-self). Deploy targets: `bee`, `bees`, `nas`, `gateway`.

`think` (`hosts/think/`) runs NixOS and has a `nixosConfigurations` entry, so `nix flake check` builds it — but it is not a deploy target: no `deployUser`, so the deploy/install apps refuse it and `deploy.yml` never targets it. After merge, apply it at the laptop (passworded sudo): `cd ~/Code/cn && git pull && sudo nixos-rebuild switch --flake .#think`. CI builds on `bees` warm closures for `think`: `modules/common.nix` configures `bees`'s signed Harmonia binary cache (`https://nix-cache.internal.crussell.io`) on every non-`bees` host, so `think` pulls pre-built store paths over Nebula instead of rebuilding locally.

**It has no scripted install.** `nix run .#install` refuses it (no `installUser`).
[hosts/think/README.md](hosts/think/README.md) ("Reinstall") lists what a reinstall has to
recreate, including the state NixOS does not manage (Nebula certs, the age identity).

Infrastructure changes go through Forgejo Actions (`.forgejo/workflows/`):

1. **Branch + PR.** Push a branch and open a PR against `main`, acting as the agent identity below.
2. **PR checks** (`ci.yml`, bees runner): `treefmt --ci`, then `nix flake check`, which builds every host toplevel — a real build gate, incremental on bees's persistent store. Branch protection on `main` requires it before merging.
3. **Merge → deploy** (`deploy.yml`): each host's new toplevel is compared with `/run/current-system` on the target, and only hosts that differ are deployed. A `modules/` change fans out to every host it touches; a `hosts/bee/`-only change deploys just bee.
4. **Watch / retry.** Runs: https://git.crussell.io/chad/cn/actions. Job logs: `scripts/ci-log.sh [run]`. Failures ping Discord `#infra`. Retry with **Run workflow** in the Actions UI — this Forgejo build has no re-run API. For [rollback](docs/change-workflow.md#rollback), verify the generation and database compatibility first.

**Chad reviews every PR before merge (2026-09-24).** Agents open PRs and watch checks — never merge, never self-approve. After his merge, the deploy/image-build follow-up is agent work again.

### Agent Identity on Forgejo

Agent sessions act on Forgejo as the `glen` user — never `chad` — so Chad's approvals and merges stay distinct from agent-authored changes.

- **Commits:** author as `Glen <glen@noreply.git.crussell.io>` (the account's email, so Forgejo links the avatar).
- **Pushes (works on `bees`, `bee`, and `think`):** push over HTTPS using `FORGEJO_TOKEN` (from `secrets/forgejo-token.age`, already in agent shells with `write:repository` scope) without saving the token in `.git/config`: `git push "https://glen:${FORGEJO_TOKEN}@git.crussell.io/chad/cn.git" <branch>`. (Alternatively on `bee`, the **"glen forge SSH key (bee)"** item in Proton Pass's Glen vault also authenticates as `glen` over SSH.)
- **PRs:** the API (`POST https://git.crussell.io/api/v1/repos/chad/cn/pulls`), with `Authorization: token ${FORGEJO_TOKEN}`. `tea` on bee carries a `chad` login that Chad owns — agents use the API directly.

Token scopes and rotation, how CI and deploy behave in detail, the manual deploy path, and host install: [docs/change-workflow.md](docs/change-workflow.md).

### Before You Push

```bash
# Format check (no changes if clean) — the same command as ci.yml
nix develop -c treefmt --ci

# Eval a single host
nix eval .#nixosConfigurations.bees.config.networking.hostName --raw

# Build one host without switching
nix build .#nixosConfigurations.bees.config.system.build.toplevel
```

The flake only sees files git tracks: `git add` new files before evaluating. Run these on bees, where the store is warm.

## Secrets

- Prefer encrypted `*.age` files for new secrets; do not add plaintext `*.env` files, raw keys, tokens, or passwords.
- Each secret encrypts to `crussell`'s admin age key plus the SSH ed25519 host key(s) of the host(s) that consume it (`secrets/secrets.nix`). Hosts decrypt at activation via `/etc/ssh/ssh_host_ed25519_key` (`modules/common.nix`) — after reinstalling a host, paste its new SSH host pubkey into `secrets/secrets.nix` and re-encrypt its secrets (no manual `~/.config/age/key.txt` copy to `nas` or `gateway`).
- Gloo env files are backed by 1Password — not managed by Nix or agenix.

Inventory, per-host keys, and rotation: [secrets/README.md](secrets/README.md).

## Known Traps

- **Caddy Route53 plugin hash on nixpkgs Caddy bumps.** `hosts/bees/caddy.nix` builds native NixOS Caddy via `pkgs.caddy.withPlugins` (`github.com/caddy-dns/route53`), whose fixed-output `hash` vendors against nixpkgs's Caddy version. When `update-flake.yml` bumps Caddy to a new release, replace `hash` with `lib.fakeHash`, build once on `bees` to get the updated hash, and commit it.
- **Deploying bee can kill the calling session.** `scripts/deploy.sh` runs the deploy detached on bees. If disconnected, check the log path it printed on startup before retrying.
- **An EXIT trap must return 0.** Under `set -e`, a trap's last status becomes the script's exit status. The deploy app's `cleanup` once ended in `[ -n "$OUT_LINK" ] && rm -f …`, which returns 1 when there is nothing to clean, so every deploy that switched a remote host printed "All hosts deployed." and then exited 1 — `deploy.yml` skipped its bees and verify steps and pinged a false FAILED. Write traps as `[ -z "$X" ] || rm …`; `checks.x86_64-linux.deploy-exit-trap` runs the shipped snippet in every state. When a deploy run is marked failed, read the log (`scripts/ci-log.sh`) before trusting the status either way: a bees self-switch can also kill its own job after the switch succeeded.
- **A trailing `2>&1` on its own line is a null command.** In `v=$(cmd …` + newline + `2>&1)` the redirect does not attach to the last command; bash runs it as a separate command that always succeeds, so the substitution's status is 0. That silenced every inline command-mode freshness check (root-space reported `OK — / 96% full`). Put `exec 2>&1` first inside the substitution, as `mkCheckScript` in `modules/freshness-checks.nix` does; `checks.x86_64-linux.freshness-command-mode-status` guards it.
- **Bare `sudo` fails in local agent shells on bee.** `PATH` lacks `/run/wrappers/bin`, so `sudo` resolves to the unwrapped store binary and dies with a misleading setuid error. Use `/run/wrappers/bin/sudo`. polkit also refuses crussell's bare `systemctl restart` of system units — that "Access denied" is expected, not a fault.
- **Nothing ad-hoc under `~crussell` on bee/bees.** Every path must be a deployment checkout, declared data, a rebuildable cache, or trash ([docs/home-directory-layout.md](docs/home-directory-layout.md)).

## Skills

Agent skills are vendored in this repo and linked into `~/.agents/skills` and `~/.claude/skills` on bee, bees, and think: our own through bubblebox (`hosts/bubblebox-shared/files/agent-skills/`, host-only ones in a host profile), tool-bundled ones (`preview`) through `modules/agent-skills.nix`. Among them: `homelab-ops`, `forgejo-pr`, `outage-triage`, `homelab-health-monitoring`, `artifacts`, `design`, and on bee `proton-pass`. Adding or changing one, and the rules for skill content: [docs/agent-skills.md](docs/agent-skills.md). This repo's own docs stay self-sufficient; skills add procedure detail.

For lightweight personal apps, stateful dashboards, and prototypes (Cloudflare Workers + SQLite Durable Objects on `crussell.dev` via the `chad/lab` monorepo, rather than opening `cn` PRs), see the [`prototype-app` skill](hosts/bubblebox-shared/files/agent-skills/prototype-app/SKILL.md). One-shot static pages go to `artifacts.internal.crussell.io` with `publish-artifact` (on PATH on bee, bees, and think).
