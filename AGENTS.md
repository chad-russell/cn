# AGENTS.md

Root navigation and operating guide for agents working in this personal infrastructure repository.

**Read this first.** The repository uses a unified Nix flake. Prefer the Nix configuration and live host state over older docs when facts disagree.

Last validated via SSH: **2026-09-09**.

This file is the hub: the rules, the machine registry, the repo map, the change workflow, and the traps that are easy to get wrong. Per-host runbooks and step-by-step procedures are spokes that you read on demand — see [Where to Look](#where-to-look). Keep this file short: when you add a service, change a procedure, or learn a trap, update the spoke that owns it.

## Ground Rules for Agents

1. **Source of truth:** `flake.nix`, `hosts/*/*.nix`, `modules/*.nix`, and live host state are authoritative.
2. **Use Nix for host config changes** whenever possible. Deploy with `nix run .#deploy -- <host>` run **from `bees`** (the deploy origin — see [Making Changes](#making-changes)).
3. **Git origin is Forgejo:** `ssh://git@git.crussell.io:2222/chad/cn.git` (bee + bees checkouts). GitHub `chad-russell/cn` is an automatic **push mirror** — every push to Forgejo syncs out; never push to GitHub directly.
4. **Caddy route source lives in `hosts/bees/caddy/`** and is installed to `/etc/caddy` by the `hosts/bees/caddy.nix` module; deploy `bees`, then **restart** the Caddy container — a reload is not enough (see [Known Traps](#known-traps)).
5. **Never commit plaintext secrets.** Existing plaintext secret-like files should be treated carefully; do not print or copy their contents into docs, logs, or chat unless explicitly necessary.
6. **When unsure, verify live state over SSH** using the [SSH Access](#ssh-access) notes.
7. **Never restart lockout-sensitive units on your own initiative** — nebula, sshd, networking, gateway caddy. They need the user's explicit confirmation in the same request: the requester is often on a phone whose path runs through exactly that infrastructure.

## Where to Look

Spokes are plain files in this repo. None are loaded automatically — read one when a task touches its area.

| When your task is… | Read |
| --- | --- |
| Anything under `hosts/bees/`: a bees service, internal Caddy routes, Beszel | [hosts/bees/README.md](hosts/bees/README.md) |
| Anything under `hosts/bee/`: bee's quadlets and user units | [hosts/bee/README.md](hosts/bee/README.md) |
| Storage, or public ingress and `*.crussell.io` routes | [hosts/nas/README.md](hosts/nas/README.md), [hosts/gateway/README.md](hosts/gateway/README.md) |
| Nebula overlay, certs, lighthouses, adding a machine | [nebula/README.md](nebula/README.md) |
| Adding or rotating a secret, or placing the age identity on a reinstalled host | [secrets/README.md](secrets/README.md) |
| Anything under `modules/`: a shared module | [modules/README.md](modules/README.md) |
| Opening a PR, pushing as the agent, reading CI, manual deploy, rollback, install | [docs/change-workflow.md](docs/change-workflow.md) |
| Adding or updating a service (NixOS module, quadlet, Caddy route) | [docs/adding-a-service.md](docs/adding-a-service.md) |
| Creating or deleting anything under `~crussell` on bee/bees | [docs/home-directory-layout.md](docs/home-directory-layout.md) |
| Home Assistant (HAOS) | [hosts/homeassistant/README.md](hosts/homeassistant/README.md) |
| The `think` laptop's OS (NixOS since 2026-12-09: applying changes, post-switch notes, the switch/`install.sh`, `nix run .#think-rehearsal`) | [hosts/think/README.md](hosts/think/README.md) |
| The `think` user layer (bubblebox profile, `cjust`) — plus the legacy Bluefin tooling (host-image, nebula/backup/tailscale quadlets), rollback only | [hosts/thinkpad/README.md](hosts/thinkpad/README.md) |
| A past project: Forgejo backup, Immich loop, Kaneo, RustFS migration | `docs/<topic>/` |

## Repository Map

```text
.
├── flake.nix, flake.lock     # Unified NixOS flake: hosts, deploy/install apps, checks
├── AGENTS.md                 # This hub
├── README.md                 # Human-facing overview
├── treefmt.toml              # nixfmt-classic formatter config
├── hosts/                    # Per-host config; every deploy target has a README runbook
│   ├── bee/  bees/  nas/  gateway/   # NixOS deploy targets
│   ├── think/                        # `think` laptop's NixOS (installed 2026-12-09) — built by CI, applied on the laptop, not a deploy target
│   │   ├── install.sh                # the switch (done): installed beside Bluefin, formatted nothing
│   │   └── rehearse/                 # `nix run .#think-rehearsal`: rehearse the switch in a VM
│   ├── homeassistant/                # HAOS docs + helper scripts, Nebula add-on, incident post-mortems
│   └── thinkpad/                     # `think` user layer (bubblebox/, Justfile); Bluefin image tooling is legacy/rollback only
├── modules/                  # Shared NixOS modules (see modules/README.md)
├── lib/host-meta.nix         # Single source of truth: host → IPs + deploy metadata
├── nebula/                   # Overlay network: PKI, config templates, scripts, README
├── pkgs/                     # In-repo packages (dsh)
├── scripts/                  # deploy.sh, ci-log.sh, verify-immich.sh
├── docs/                     # change-workflow, adding-a-service, home-directory-layout; topic deep-dives
├── secrets/                  # Agenix-encrypted secrets, secrets.nix, README
└── .forgejo/workflows/       # ci.yml (PR checks), deploy.yml (merge → auto-deploy)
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
  │ media, photos, backups; shared RustFS S3        │
  └─────────────────────────────────────────────────┘

Also on LAN: homeassistant / HAOS at 192.168.20.51, Nebula 10.10.0.51.
Laptop: think / NixOS 26.05 (`hosts/think/`, Bluefin kept as fallback boot), user layer under `hosts/thinkpad/`.
```

Public DNS: `*.crussell.io` → `178.156.171.212` (gateway). Internal DNS: `*.internal.crussell.io` → `10.10.0.6` (bees) — internal clients reach bees directly over the overlay, bypassing the gateway.

## Machine Registry

| Host | LAN IP | Nebula IP | OS | Config | Purpose / services |
| --- | --- | --- | --- | --- | --- |
| `bees` | `192.168.20.41` | `10.10.0.6` | NixOS 26.05 | `hosts/bees/` | Production server: Caddy (**internal `*.internal.crussell.io` only**), ntfy, datenight, linkding, papra, Jellyfin, Sonarr, Radarr, Prowlarr, qBittorrent, Immich, OpenObserve (central logs), Kaneo, Chex Mix Timer. |
| `bee` | `192.168.20.105` | `10.10.0.12` + lighthouse `10.10.0.1` | NixOS 26.05 | `hosts/bee/` | Dev server: Nebula lighthouse (local LH `10.10.0.1` + Hetzner relay), Hermes Agent gateway (retiring), dsh web UI, sweatshop + sandbox previews, hindsight, filebrowser, artifacts, comfylab, tastyquant, restic backup. |
| `think` | varies | `10.10.0.10` | NixOS 26.05 | `hosts/think/` (user layer `hosts/thinkpad/bubblebox/`) | Laptop: GNOME, bubblebox tools + Flatpaks, native Nebula (`nebula@homelab`), restic to S3. Switched from Bluefin 2026-12-09 via `hosts/think/install.sh`; Bluefin stays bootable as the fallback. Not a deploy target — applied on the laptop with `nixos-rebuild`. |
| `nas` | `192.168.20.31` | `10.10.0.3` | NixOS 26.05 | `hosts/nas/` | NFS storage: media, photos, backups. Btrfs RAID1, btrfs-maintenance. Shared RustFS S3 (`10.10.0.3:9000`, logs parquet). |
| `homeassistant` | `192.168.20.51` | `10.10.0.51` | HAOS | `hosts/homeassistant/` (add-on + docs) | Home Assistant OS. Nebula via local add-on. |
| `gateway` | `178.156.171.212` | `10.10.0.2` | NixOS 26.05 | `hosts/gateway/` | Hetzner Cloud VPS: **Caddy public TLS ingress** for `*.crussell.io` (HTTP-01, reverse-proxies to backends over Nebula). Nebula lighthouse/relay. Forgejo (`git.crussell.io`). |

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

`think` (`hosts/think/`) runs NixOS and has a `nixosConfigurations` entry, so `nix flake check` builds it — but it is not a deploy target: no `deployUser`, so the deploy/install apps refuse it and `deploy.yml` never targets it. After merge, apply it at the laptop (passworded sudo): `cd ~/Code/cn && git pull && sudo nixos-rebuild switch --flake .#think`. Building it on bees first warms nothing for the laptop (no remote builder/substituter yet).

**Never `nix run .#install` it** (that wipes a disk): its install was
`hosts/think/install.sh`, which installed beside Bluefin and formatted nothing.
Rehearse changes to `hosts/think/` that affect boot or install with
`nix run .#think-rehearsal` (needs KVM; run it on bee).

Infrastructure changes go through Forgejo Actions (`.forgejo/workflows/`):

1. **Branch + PR.** Push a branch and open a PR against `main`, acting as the agent identity below.
2. **PR checks** (`ci.yml`, bees runner): `treefmt --ci`, then `nix flake check`, which builds every host toplevel — a real build gate, incremental on bees's persistent store. Branch protection on `main` requires it before merging.
3. **Merge → deploy** (`deploy.yml`): each host's new toplevel is compared with `/run/current-system` on the target, and only hosts that differ are deployed. A `modules/` change fans out to every host it touches; a `hosts/bee/`-only change deploys just bee.
4. **Watch / retry.** Runs: https://git.crussell.io/chad/cn/actions. Job logs: `scripts/ci-log.sh [run]`. Failures ping the `cn-ci` ntfy topic. Retry with **Run workflow** in the Actions UI — this Forgejo build has no re-run API. Rollback on a target: `sudo nixos-rebuild --rollback`.

**Chad reviews every PR before merge (2026-09-24).** Agents open PRs and watch checks — never merge, never self-approve. After his merge, the deploy/image-build follow-up is agent work again.

### Agent Identity on Forgejo

Agent sessions act on Forgejo as the `glen` user — never `chad` — so Chad's approvals and merges stay distinct from agent-authored changes.

- **Commits:** author as `Glen <glen@noreply.git.crussell.io>` (the account's email, so Forgejo links the avatar).
- **Pushes:** the glen account's SSH key, **"glen forge SSH key (bee)"** (Proton Pass, Glen vault). Agent sandboxes can't write `~/.ssh`, so stage it per call: extract the item's `SshKey.private_key` to a `0600` temp file and push with `GIT_SSH_COMMAND='ssh -F /dev/null -i <keyfile> -o IdentitiesOnly=yes'`.
- **PRs:** the API, with the agent token from `secrets/forgejo-token.age` (deployed as `FORGEJO_TOKEN`). `tea` on bee carries a `chad` login that Chad owns — agents use the API directly.

Token scopes and rotation, how CI and deploy behave in detail, the manual deploy path, and host install: [docs/change-workflow.md](docs/change-workflow.md).

### Before You Push

```bash
# Format check (no changes if clean) — the same command as ci.yml
nix shell nixpkgs#treefmt nixpkgs#nixfmt-classic -c treefmt --ci

# Eval a single host
nix eval .#nixosConfigurations.bees.config.networking.hostName --raw

# Build one host without switching
nix build .#nixosConfigurations.bees.config.system.build.toplevel
```

The flake only sees files git tracks: `git add` new files before evaluating. Run these on bees, where the store is warm.

## Secrets

- Prefer encrypted `*.age` files for new secrets; do not add plaintext `*.env` files, raw keys, tokens, or passwords.
- Every secret encrypts to one age key (`secrets/secrets.nix`). `nas` and `gateway` need that identity placed by hand after a reinstall, like their Nebula certs.
- Gloo env files are backed by 1Password — not managed by Nix or agenix.

Inventory, key placement, and rotation: [secrets/README.md](secrets/README.md).

## Known Traps

- **A Caddy route change needs a container restart.** A deploy repoints the `/etc/caddy` symlinks on the host, but the running `systemd-caddy` container keeps the old store path. `caddy reload` inside it is not enough — deploy `bees`, then `sudo systemctl restart caddy.service` ([procedure](hosts/bees/README.md#updating-caddy-routes)).
- **Deploying bee can kill the session doing the deploy.** `scripts/deploy.sh` schedules bee's activation through `systemd-run` from root SSH so the switch survives; expect the bounce with raw commands.
- **Bare `sudo` fails in local agent shells on bee.** `PATH` lacks `/run/wrappers/bin`, so `sudo` resolves to the unwrapped store binary and dies with a misleading setuid error. Use `/run/wrappers/bin/sudo`. polkit also refuses crussell's bare `systemctl restart` of system units — that "Access denied" is expected, not a fault.
- **Nothing ad-hoc under `~crussell` on bee/bees.** Every path must be a deployment checkout, declared data, a rebuildable cache, or trash ([docs/home-directory-layout.md](docs/home-directory-layout.md)).

## Skills

OpenCode and dsh sessions also load global skills from the `chad/skills` repo (`~/.agents/skills`), among them `homelab-ops`, `forgejo-pr`, `proton-pass`, `logs`, `outage-triage`, and `homelab-health-monitoring`. Not every harness loads them, so this repo's own docs stay self-sufficient; the skills add procedure detail.
