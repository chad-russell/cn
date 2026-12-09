# AGENTS.md

Root navigation and operating guide for agents working in this personal infrastructure repository.

**Read this first.** The repository uses a unified Nix flake. Prefer the Nix configuration and live host state over older docs when facts disagree.

Last validated via SSH: **2026-09-09**.

## Ground Rules for Agents

1. **Source of truth:** `flake.nix`, `hosts/*/*.nix`, `modules/*.nix`, and live host state are authoritative.
2. **Use Nix for host config changes** whenever possible. Deploy with `nix run .#deploy -- <host>` run **from `bees`** (the deploy origin — see [Nix Operations](#nix-operations)).
3. **Git origin is Forgejo:** `ssh://git@git.crussell.io:2222/chad/cn.git` (bee + bees checkouts). GitHub `chad-russell/cn` is an automatic **push mirror** — every push to Forgejo syncs out; never push to GitHub directly.
4. **Caddy route source lives in `hosts/bees/caddy/`** and is installed to `/etc/caddy` by the `hosts/bees/caddy.nix` module; deploy `bees`, then validate/reload Caddy.
5. **Never commit plaintext secrets.** Existing plaintext secret-like files should be treated carefully; do not print or copy their contents into docs, logs, or chat unless explicitly necessary.
6. **When unsure, verify live state over SSH** using the SSH notes below.

## Current Repository Map

```text
.
├── flake.nix                  # Unified NixOS flake: hosts, deploy/install apps, checks
├── flake.lock
├── treefmt.toml               # nixfmt-classic formatter config (run: treefmt)
├── AGENTS.md                  # This guide
├── .forgejo/workflows/        # Forgejo Actions: ci.yml (PR checks), deploy.yml (merge → auto-deploy)
├── hosts/
│   ├── bee/                   # Beelink mini PC: dev server + Nebula lighthouse
│   │   ├── configuration.nix
│   │   ├── disk-config.nix
│   │   ├── backup.nix         # Restic backup to S3
│   │   ├── tailscale.nix      # On-demand Tailscale (not default-on)
│   │   ├── sweatshop.nix      # renamed successor quadlet (10.10.0.12:3330, zot + CI gitops)
│   │   │   └── sweatshop/     # .container quadlet + db-snapshot.mjs
│   │   ├── filebrowser.nix    # filebrowser rootless quadlet (10.10.0.12:8093)
│   │   │   └── filebrowser/   # the .container quadlet input
│   │   ├── hindsight.nix      # hindsight agent-memory quadlet (10.10.0.12:8888 API+MCP / :9999 UI)
│   │   │   └── hindsight/     # the .container quadlet input
│   ├── bees/                  # Production server: all shared + media + ingress services
│   │   ├── configuration.nix
│   │   ├── disk-config.nix
│   │   ├── caddy.nix + caddy/ (Caddyfile, routes, caddy.container)
│   │   │   ├── routes/internal/ (services.caddy, media.caddy, beszel.caddy)
│   │   │   └── routes/preview/ (sweatshop-previews.caddy — *.preview.internal)
│   │   ├── media-services.nix
│   │   ├── immich-quadlet.nix   # Immich quadlets (server + ML containers)
│   │   ├── immich-native.nix    # native PG + redis-immich + db dump + freshness
│   │   ├── beszel.nix         # Beszel monitoring hub
│   │   ├── ntfy.nix, datenight.nix
│   │   ├── services.nix
│   │   ├── kaneo.nix           # Kaneo PM quadlet stack (5173) + nightly pg_dump
│   │   ├── chex-mix-timer.nix # holiday Chex Mix timer PWA (GHCR frontend/backend + redis, 8732)
│   │   ├── openobserve.nix    # central log search (quadlet :5080)
│   │   ├── backup.nix         # Restic backup to S3
│   │   └── *.container        # linkding, papra, jellyfin, jellyseerr, sonarr, radarr, prowlarr, qbittorrent
│   ├── gateway/               # Hetzner Cloud VPS: public TLS ingress
│   │   ├── configuration.nix
│   │   ├── caddy.nix          # Native NixOS Caddy (HTTP-01, no secrets)
│   │   └── disk-config.nix
│   ├── nas/                   # NFS storage server
│   │   ├── configuration.nix
│   │   ├── disk-config.nix
│   │   ├── nfs-exports.nix
│   │   ├── samba.nix
│   │   ├── rustfs.nix        # shared RustFS S3 (10.10.0.3:9000)
│   │   └── btrfs-maintenance.nix
│   ├── homeassistant/         # HAOS operational docs + helper scripts + Nebula add-on
│   │   ├── addons/nebula/     # Local HAOS add-on: Nebula VPN client
│   │   ├── incidents/         # Post-mortem notes
│   │   ├── scripts/           # Deploy, SSH, supervisor helpers
│   │   └── README.md
│   ├── think/                 # `think` laptop as NixOS — built by CI, not installed yet, not a deploy target
│   │   ├── install.sh          # the switch: installs beside Bluefin, formats nothing
│   │   └── rehearse/           # `nix run .#think-rehearsal`: rehearse the switch in a VM
│   └── thinkpad/              # `think` laptop: custom Bluefin image (NOT NixOS deploy target)
│       ├── Justfile            # `cjust` task runner (entry point for all maintenance)
│       ├── README.md           # Comprehensive thinkpad-specific guide
│       ├── host-image/        # bootc Containerfile + build/switch/upgrade scripts
│       ├── nebula/            # Nebula VPN (rootful podman quadlet)
│       ├── backup/            # Restic S3 backup quadlets + timers
│       ├── bubblebox/         # Host's bubblebox profile.toml
│       ├── bubblebox/files/  # Host-native dotfiles (managed by bubblebox apply)
│       ├── bubblebox/units/  # User systemd units (managed by bubblebox apply)
│       ├── gloo/              # Gloo dev quadlets (local copies)
│       ├── buildspace/        # Buildspace dev stack
│       ├── tailscale/         # On-demand Tailscale container
│       └── wycliffe-vpn/      # GlobalProtect VPN wrapper
├── lib/
│   └── host-meta.nix          # Single source of truth: host → IPs + deploy metadata
├── modules/
│   ├── base-server.nix        # Shared server baseline: user, SSH, networkd, packages, GC, NFS client
│   ├── server-shell.nix       # Shared zsh/CLI setup for servers
│   ├── server-home.nix        # Home-manager config for crussell on all servers
│   ├── nebula-client.nix      # Shared Nebula client defaults (used by servers)
│   ├── nebula-hosts.nix       # /etc/hosts entries for Nebula overlay names (generated from lib/host-meta.nix)
│   ├── dsh.nix                # DeepSeek Harness (dsh) web UI on bee
│   ├── beszel-agent.nix       # Beszel agent (default-on for importers)
│   ├── vector-log-shipper.nix # journald→OpenObserve Vector agent (default-on)
│   ├── restic-backup.nix      # Shared restic backup job builder
│   ├── btrfs-snapshots.nix    # Btrfs snapshot management
│   ├── freshness-checks.nix   # Periodic health checks with ntfy alerting
│   └── fzf-history-widget.zsh # Shared fzf Ctrl+R widget for zsh
├── nebula/
│   ├── configs/               # Nebula config templates
│   ├── pki/                   # Nebula CA/certs and age-encrypted private keys
│   └── scripts/               # Nebula helper binaries/scripts
├── pkgs/                   # dsh (npm dist); buzz pkg removed 2026-09-19 (D-014)
├── secrets/                   # Agenix secrets used by server modules
└── treefmt.toml               # nixfmt-classic formatter config
```

## Current Architecture

```
                              Internet
                                  │
                                  ▼
                ┌────────────────────────────────────┐
                │ gateway / Hetzner VPS              │
                │ 178.156.171.212 / NixOS 26.05      │
                │ Caddy: *.crussell.io TLS ingress   │
                │   (HTTP-01) → backends over Nebula │
                │ Nebula lighthouse+relay 10.10.0.2  │
                └───────────────┬────────────────────┘
                                │ Nebula to 10.10.0.6 / 10.10.0.51
                ┌───────────────┴──────────────────┐
                ▼                                  ▼
   ┌──────────────────────────┐   ┌──────────────────────────┐
   │ bees — production server │   │ bee — dev + Nebula LH    │
   │ 192.168.20.41            │   │ 192.168.20.105           │
   │ Nebula 10.10.0.6         │   │ Nebula 10.10.0.12        │
   │                          │   │ Nebula LH 10.10.0.1      │
   │ AMD Ryzen AI MAX+ 395    │   │ AMD Ryzen 7 7840HS       │
   │ 16C/32T, ~62 GB RAM      │   │ 8C/16T, 27 GB RAM        │
   │ 2 TB NVMe, dual 10GbE    │   │ 1 TB NVMe, 1 GbE         │
   │                          │   │                          │
   │ ALL PRODUCTION SERVICES: │   │ SERVICES:                │
   │   Caddy (*.internal TLS) │   │  Nebula lighthouse       │
   │    ntfy, datenight       │   │                          │
   │   linkding, papra        │   │                          │
   │  Jellyfin, Sonarr,       │   │                          │
   │  Radarr, Prowlarr,       │   │                          │
   │  qBittorrent, Jellyseerr │   │                          │
   │  Immich (server + ML)    │   │                          │
   └──────────┬───────────────┘   └──────────┬───────────────┘
              │ NFS (10GbE)                  │ NFS
              ▼                              ▼
    ┌─────────────────┐            ┌─────────────────┐
    │ nas / NixOS     │            │ nas / NixOS     │
    │ 192.168.20.31   │            │ 192.168.20.31   │
    │ NFS: media,     │            │ NFS: backups    │
    │ photos, backups │            └─────────────────┘
    └─────────────────┘

Also on LAN: homeassistant / HAOS at 192.168.20.51, Nebula 10.10.0.51.
Laptop: think / custom Bluefin (Fedora atomic), tooling under `hosts/thinkpad/`.
```

## Machine Registry

| Host            | LAN IP            | Nebula IP                             | OS          | Config                               | Purpose / services                                                                                                                                                                                 |
| --------------- | ----------------- | ------------------------------------- | ----------- | ------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `bees`          | `192.168.20.41`   | `10.10.0.6`                           | NixOS 26.05 | `hosts/bees/`                        | Production server: Caddy (**internal `*.internal.crussell.io` only**), ntfy, datenight, linkding, papra, Jellyfin, Sonarr, Radarr, Prowlarr, qBittorrent, Jellyseerr, Immich, OpenObserve (central logs), Kaneo. |
| `bee`           | `192.168.20.105`  | `10.10.0.12` + lighthouse `10.10.0.1` | NixOS 26.05 | `hosts/bee/`                         | Dev server: Nebula lighthouse (local LH `10.10.0.1` + Hetzner relay), Hermes Agent gateway (retiring), dsh web UI, filebrowser quadlet, dev quadlets (gpl/polymer/buildspace), restic backup.                                |
| `think`          | varies            | `10.10.0.10`                          | Bluefin (atomic) | `hosts/thinkpad/`               | Laptop: custom Bluefin image, bubblebox tools, Nebula client (container). Resolves Nebula overlay names via baked `/usr/etc/hosts` (Containerfile step 3.7). Not a NixOS deploy target. The NixOS successor lives in `hosts/think/`; `hosts/think/install.sh` performs the switch and `nix run .#think-rehearsal` rehearses it. |
| `nas`           | `192.168.20.31`   | `10.10.0.3`                           | NixOS 26.05 | `hosts/nas/`                         | NFS storage: media, photos, backups. Btrfs RAID1, btrfs-maintenance. Shared RustFS S3 (`10.10.0.3:9000`, logs parquet).                                                                                                                               |
| `homeassistant` | `192.168.20.51`   | `10.10.0.51`                          | HAOS        | `hosts/homeassistant/` add-on + docs | Home Assistant OS. Nebula via local add-on.                                                                                                                                                        |
| `gateway`       | `178.156.171.212` | `10.10.0.2`                           | NixOS 26.05 | `hosts/gateway/`                     | Hetzner Cloud VPS: **Caddy public TLS ingress** for `*.crussell.io` (HTTP-01, reverse-proxies to backends over Nebula). Nebula lighthouse/relay.                                                   |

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

## Nix Operations

**Deploy origin is `bees`.** The thinkpad no longer runs NixOS (it's a custom
Bluefin / Fedora atomic image now), so all NixOS builds and deploys originate from `bees`
itself — the most powerful machine and always on. Builds happen on `bees`; the
resulting closure is pushed to the target over Nebula and switched. When the
target *is* `bees`, the deploy script does a direct local switch (no SSH-to-self).

The repo's git origin is **`git.crussell.io/chad/cn`** (Forgejo on gateway,
SSH port 2222, user `git`). GitHub is a push mirror only — pushes go to
Forgejo (over Nebula, no rate limits) and mirror out automatically.

Available NixOS hosts (deploy targets): `bee`, `bees`, `nas`, `gateway`.

`think` (`hosts/think/`) also has a `nixosConfigurations` entry, so
`nix flake check` builds it — but it is build-only: no `deployUser`, so the
deploy/install apps refuse it and `deploy.yml` never targets it.

Its switch to NixOS is NOT `nix run .#install` (that wipes): it is
`hosts/think/install.sh`, which installs beside Bluefin and formats
nothing. Rehearse it with `nix run .#think-rehearsal` (needs KVM; run on
bee) before changing `hosts/think/` in ways that affect boot or install.

## Normal path — PR → checks → auto-deploy

**Agent identity on Forgejo:** agent sessions act as the `glen` Forgejo
user — never `chad` — so Chad's approvals/merges stay distinct from
agent-authored changes. Mechanics:

- API/PRs: `secrets/forgejo-token.age` (deployed as `FORGEJO_TOKEN`;
  scopes `write:repository,write:issue`). Rotate with
  `forgejo admin user generate-access-token -u glen -t <name> --scopes ...`
  on the gateway (as the `forgejo` user, `FORGEJO_WORK_DIR=/var/lib/forgejo`),
  then re-encrypt the agenix file.
- Pushes: SSH key **"glen forge SSH key (bee)"** (Proton Pass, Glen vault),
  registered on the glen account. Agent sandboxes can't write `~/.ssh`, so
  stage it per-call: extract the item's `SshKey.private_key` to a `0600`
  temp file and push with
  `GIT_SSH_COMMAND='ssh -F /dev/null -i <keyfile> -o IdentitiesOnly=yes'`.
- Commits: author as `Glen <glen@noreply.git.crussell.io>` (the account's
  email, so Forgejo links the avatar).
- `tea` on bee still carries a `chad` login in `~/.config/tea` (outside
  agent sandboxes) — agents use the API directly; Chad owns the tea config.
- **Chad reviews every PR before merge (2026-09-24).** Agents open PRs and
  watch checks — never merge, never self-approve. After his merge, the
  deploy/image-build follow-up is agent work again.

Infrastructure changes go through Forgejo Actions (`.forgejo/workflows/`):

1. **Branch + PR.** Push a branch, open a PR against `main`
   (`tea pr create --repo chad/cn --base main --head <branch> ...`).
2. **PR checks** (`ci.yml`, bees runner, `nix-host` label): `treefmt --ci`
   then `nix flake check` — the flake's checks BUILD every host toplevel,
   so this is a real build gate, incremental on bees's persistent store.
   Branch protection on `main` requires the check before merging.
3. **Merge → deploy** (`deploy.yml`): for each host, eval the new
   toplevel and compare against `readlink /run/current-system` on the
   target; deploy only where they differ (a `modules/` change fans out to
   every host it touches; a `hosts/bee/`-only change deploys just bee).
   Remote hosts go through the same `nix run .#deploy --` app as the
   manual path; the bees self-switch runs detached (`systemd-run`) since
   activating bees can restart the runner mid-job.
4. **Watch / retry**: runs at
   https://git.crussell.io/chad/cn/actions; job logs from any host with
   gateway root SSH: `scripts/ci-log.sh [run]` (run = the number in the
   Actions URL, or omit for latest; this Forgejo build predates the
   Actions log API, so the script reads the zstd logs straight off the
   gateway's actions_log storage). Failures ping the `cn-ci`
   ntfy topic (`ntfy.internal.crussell.io/cn-ci`). Retry = re-run the job
   from the Actions UI; `sudo nixos-rebuild --rollback` on a target (or
   the manual path below) always remains available.

Job shells execute as `crussell` on bees (host-exec runner, per-host
override in `hosts/bees/forgejo-runner.nix`). Single-user forge with
registration disabled — only chad/glen can trigger runs — but treat PR
job definitions with the same care as shell access to bees.

## Manual deploy (fallback)

Standard deploy — use the helper script from bee (or bees):

```bash
~/Code/cn/scripts/deploy.sh bee          # push local commits, build+switch bee
~/Code/cn/scripts/deploy.sh bees         # build+switch bees (local switch on bees)
~/Code/cn/scripts/deploy.sh bee bees     # multiple at once
~/Code/cn/scripts/deploy.sh gateway      # build on bees, push to gateway
```

The script handles: push-before-pull sequencing (no "local commit not on bees"
failures), fully detached deploy so session drops don't abort the build, log
tailing with pass/fail detection, and the bee self-deploy bounce trap
(schedules the activation via `systemd-run` from root SSH on bee so it
survives a hermes-agent restart mid-switch).

Manual fallback (raw commands on bees):

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6
cd ~/Code/cn && git pull
nix run .#deploy -- bees      # local switch on bees (no SSH-to-self)
nix run .#deploy -- bee       # build on bees, push closure to bee
nix run .#deploy -- bee bees  # multiple at once
nix run .#deploy -- gateway   # build on bees, push closure to gateway
```

Fallback if `bees` is down — pull the flake from the GitHub mirror and build on
each target (secrets still decrypt on-target via agenix, so no key material is
needed beyond what the target already holds). The mirror lags origin by at most
the sync interval (~8h worst case; normally seconds after each push):

```bash
ssh -o IdentitiesOnly=yes crussell@<host-nebula-ip>
sudo nixos-rebuild switch --flake github:chad-russell/cn#<host>
```

Forgejo runs on the gateway, so any host that can reach the overlay can pull
origin directly without bees:

```bash
sudo nixos-rebuild switch --flake 'git+ssh://git@git.crussell.io:2222/chad/cn.git#<host>'
```

Install/wipe a new host with nixos-anywhere (requires mandatory safety flag):

```bash
# WARNING: destructive. The flag is mandatory to prevent confusing install with deploy.
nix run .#install -- bees 192.168.20.41 --i-understand-this-wipes-the-disk
nix run .#install -- bee 192.168.20.105 --i-understand-this-wipes-the-disk
```

Useful validation before deploy:

```bash
# Eval gate: check all hosts eval cleanly (fast — no building)
nix flake check

# Eval a single host
nix eval .#nixosConfigurations.bees.config.networking.hostName --raw

# Build without switching
nix build .#nixosConfigurations.bees.config.system.build.toplevel

# Format check (no changes if clean)
nix shell nixpkgs#treefmt nixpkgs#nixfmt-classic -c treefmt --ci
```

## Service Operations by Host

### bees — Production server (all workloads)

Source files:

- `hosts/bees/configuration.nix`
- `hosts/bees/caddy.nix` + `hosts/bees/caddy/` (Caddyfile, routes, caddy.container)
- `hosts/bees/media-services.nix` — Jellyfin, Sonarr, Radarr, Prowlarr, qBittorrent, Jellyseerr
- `hosts/bees/immich-quadlet.nix` — Immich server + ML quadlets (wired at cutover)
- `hosts/bees/immich-native.nix` — native postgres + redis-immich + nightly pg_dump + freshness check
- `hosts/bees/beszel.nix` — Beszel monitoring hub
- `hosts/bees/thinkpad-registry.nix` + `zot.container` — zot OCI registry (thinkpad host images; retention policies per repo in `zot-config.json`) + daily build/publish service
- `hosts/bees/ntfy.nix`, `datenight.nix`
- `hosts/bees/services.nix` + `*.container` — linkding, papra
- `hosts/bees/kaneo.nix` + `kaneo.container` + `kaneo-postgres.container` — Kaneo (kaneo.crussell.io, public via gateway; 2.49.0-pinned quadlets + containerized Postgres 16 + nightly pg_dump)
- `hosts/bees/openobserve.nix` + `openobserve.container` — central log
  search (single-node, parquet in RustFS on nas, fed by the fleet-wide
  Vector shipper; UI at `logs.internal.crussell.io`)
- `hosts/bees/chex-mix-timer.nix` + `chex-mix-timer-{frontend,backend,redis}.container` + `chex-mix-timer.network` — Chex Mix Timer (chex-mix-timer.crussell.io, public via gateway; holiday party-timer PWA, images built by the app repo's GitHub Actions to GHCR and rolled forward by `AutoUpdate=registry`; VAPID keys in `chex-mix-timer-env.age`; app repo `github.com/chad-russell/chex-mix-timer`)
- `hosts/bees/backup.nix` — Restic backup to S3
- `*.container` files — jellyfin, jellyseerr, sonarr, radarr, prowlarr, qbittorrent, linkding, papra

Live systemd services:

- `nebula@homelab.service` — service identity `10.10.0.6`
- `caddy.service` — Podman Quadlet, container name `systemd-caddy`
- `ntfy-sh.service` — port `8090`
- `datenight.service` — port `7890`
- `chex-mix-timer-frontend.service` — podman quadlet, nginx, `8732` (→ gateway)
- `chex-mix-timer-backend.service` — podman quadlet, web-push scheduler, no published port
- `chex-mix-timer-redis.service` — podman quadlet, delayed push queue (AOF, restic-covered volume)
- `linkding.service` — publishes `30080 -> 9090`
- `papra.service` — publishes `30083 -> 1221`
- `openobserve.service` — podman quadlet, OpenObserve central log search on
  Nebula `10.10.0.6:5080` only → `https://logs.internal.crussell.io`
  (`hosts/bees/openobserve.nix`; OTLP ingest from every host's Vector
  shipper, parquet in RustFS on nas; runbook = `logs` skill chad/skills)
- `vector.service` — journald→OpenObserve shipper
  (`modules/vector-log-shipper.nix`)
- `jellyfin.service` — `8096`
- `sonarr.service` — `8989`
- `radarr.service` — `7878`
- `prowlarr.service` — `9696`
- `jellyseerr.service` — `5055`
- `qbittorrent.service` — Web UI `8080`, torrenting `51413`
- `immich-server.service` — podman quadlet, `2283` (host network)
- `immich-machine-learning.service` — podman quadlet, `127.0.0.1:3003`
- `postgresql.service` — Immich DB
- `redis-immich.service`
- `beszel.service` — Beszel monitoring hub, `127.0.0.1:8091` (8091 not its default 8090, which ntfy uses)

Storage:

- `/mnt/media` from `192.168.20.31:/pool/media`
- `/mnt/photos` from `192.168.20.31:/pool/photos`
- `/mnt/backups` automount from `192.168.20.31:/pool/backups`

Useful checks:

```bash
ssh -o IdentitiesOnly=yes crussell@192.168.20.41
systemctl status caddy ntfy-sh datenight linkding papra jellyfin sonarr radarr prowlarr jellyseerr qbittorrent immich-server
podman ps
journalctl -u caddy -f
```

#### Public ingress (gateway)

Public `*.crussell.io` traffic is handled by **Caddy on the gateway**
(`hosts/gateway/caddy.nix`), which terminates TLS (Let's Encrypt HTTP-01) and
reverse-proxies to each backend over Nebula. Bees is **no longer** on the
public path — see the gateway section above.

#### Internal Caddy routes (bees)

Bees's Caddy (`hosts/bees/caddy/Caddyfile`) handles **only**
`*.internal.crussell.io` (Route53 DNS-challenge wildcard cert). Public DNS
resolves `*.internal.crussell.io` → `10.10.0.6` (bees Nebula), so internal
clients reach bees directly over the overlay, bypassing the gateway.

A second wildcard site, `*.preview.internal.crussell.io`, terminates its own
cert (same Route53 DNS challenge — one wildcard can't span both label depths)
and proxies every `<slug>` host to sweatshop for per-sandbox app previews; its
routes live under `hosts/bees/caddy/routes/preview/`.

Internal route snippets live under `hosts/bees/caddy/routes/internal/`:

- `services.caddy` — linkding, papra, ntfy, dsh, trades, nsfw, files, lane, lane-hooks, wankbank
- `media.caddy` — qBittorrent, Sonarr, Radarr, Prowlarr, Jellyseerr, Jellyfin internal
- `beszel.caddy` — Beszel hub (`beszel.internal.crussell.io` → `127.0.0.1:8091`, incl. WebSocket)

#### Updating Caddy Routes

Edit repo source files, deploy `bees` to update `/etc/caddy`, then **restart the
Caddy container** for changes to take effect. A bare `caddy reload` inside the
container is NOT enough: the Caddyfile and routes are NixOS `etc` symlinks, and
the podman container bind-mounts them at start — so a deploy repoints the
symlink on the host, but the running container keeps the old store path until
the container is recreated.

```bash
# from repo root
nix run .#deploy -- bees

ssh -o IdentitiesOnly=yes crussell@10.10.0.6 '
  sudo systemctl restart caddy.service &&
  sudo podman exec systemd-caddy caddy validate --config /etc/caddy/Caddyfile
'
```

The container is named `systemd-caddy` and managed by the `caddy.service` Quadlet.

Caddy's Route53 DNS challenge credentials are managed via agenix (`secrets/aws-env.age`), decrypted at runtime to `/run/agenix/aws-env`. **Bees uses this only for the internal `*.internal.crussell.io` wildcard cert**; the gateway's public ingress uses HTTP-01 and needs no credentials.

#### Beszel (resource monitoring)

[Beszel](https://beszel.dev) provides historical + current CPU/memory/disk/network stats across hosts, with a web dashboard and a PocketBase REST API. No Prometheus/Grafana — just a single Go hub binary + SQLite and tiny agent binaries, all from the one nixpkgs `beszel` package.

- **Hub:** native `beszel.service` on bees, `127.0.0.1:8091`, fronted by `beszel.internal.crussell.io` (Caddy route `hosts/bees/caddy/routes/internal/beszel.caddy`). Config: `hosts/bees/beszel.nix`. PocketBase data in `/var/lib/beszel`. REST API at `https://beszel.internal.crussell.io/api/...` (auth required).
- **Agents:** `modules/beszel-agent.nix` is imported by `bees`, `bee`, `nas`, `gateway`. Each agent connects OUT to the hub over the Nebula overlay via WebSocket (`DISABLE_SSH=true` — **no inbound port on any host**), authenticating with a universal token. Runs as its own `beszel-agent` user.
- **Secret:** `secrets/beszel-agent-env.age` holds `KEY=<hub public key>` + `TOKEN=<universal token>` (one env file shared by all agents), created in the hub UI under Settings → Tokens. Owned by `beszel-agent` so the non-root service can read it.
- The NAS agent additionally reports `/pool` (`extraFilesystems`).

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6
systemctl status beszel beszel-agent        # hub + local agent
journalctl -u beszel-agent | grep WebSocket # confirm connection
# agents on other hosts: ssh crussell@10.10.0.12 / .3 ; root@178.156.171.212
```

To rotate the token: create a new one in the hub UI, re-encrypt `secrets/beszel-agent-env.age` (see Secrets), and redeploy all hosts.

### bee — Dev server + Nebula lighthouse

Source files:

- `hosts/bee/configuration.nix` — host config + Hermes Agent gateway
- `hosts/bee/disk-config.nix`
- `hosts/bee/backup.nix` — Restic backup to S3
- `hosts/bee/tailscale.nix` — on-demand Tailscale (not enabled at boot)
- `hosts/bee/filebrowser.nix` + `filebrowser/` — filebrowser rootless quadlet (10.10.0.12:8093; buzz stack files removed 2026-09-19, D-014)
- `hosts/bee/sweatshop.nix` + `sweatshop/` — sweatshop rootless quadlet (10.10.0.12:3330 → sweatshop.internal.crussell.io), running the CI-built zot image `sweatshop/app:main` (image gitops: merge to chad/sweatshop main → bees runner builds → zot → ssh bee pull + `systemctl --user restart sweatshop.service`; sandbox app previews at `https://<slug>.preview.internal.crussell.io` (bees Caddy second wildcard site, Host-based routing in sweatshop); state `~/sweatshop-data`, restic-backed, nightly VACUUM INTO snapshot 23:05)

Running services:

- `nebula@homelab.service` — `10.10.0.12`
- `nebula@lighthouse.service` — local lighthouse `10.10.0.1`, UDP `4243`
- `hermes-agent.service` — Hermes Agent gateway (replaces buzz-acp; see `hosts/bee/configuration.nix`). Runs as `crussell` with full host access (delivery is Discord — the lane model; the legacy Buzz relay path was decommissioned 2026-08-20). Memory: built-in MEMORY.md/USER.md scratchpad (mem0+qdrant retired 2026-11-06 at the fresh-start wipe; codex OAuth + provider keys carried over). The kanban board/dashboard and `hermes-dashboard.service` were retired in the same wipe (`hermes dashboard` can be run transiently if needed).
- `hermes-serve.service` — Hermes JSON-RPC/WebSocket API on Nebula `10.10.0.12:9119` (desktop/mobile remote clients; basic-auth plugin). The WebUI (`hermes-webui.service`, port 8787, `https://hermes.internal.crussell.io`) was retired 2026-09-01 — desktop + Discord are the only chat surfaces.
- filebrowser (rootless quadlet, crussell user units) — web file manager on `10.10.0.12:8093` (`hosts/bee/filebrowser.nix`, 2026-09-19; replaced a manually-run container).
- `sweatshop.service` (rootless quadlet, crussell user units) — TanStack Start app on `10.10.0.12:3330` → `https://sweatshop.internal.crussell.io`; sandbox previews at `https://<slug>.preview.internal.crussell.io`. CI deploys the zot image `sweatshop/app:main`; state `~/sweatshop-data` is restic-covered with a 23:05 consistent db snapshot. The old app, rustfs skills sidecar, and harness network retired 2026-11; repo `chad/sweatshop-legacy` and checkout `~/sweatshop-old` preserve its data.
- `hindsight.service` (rootless quadlet, crussell user units) — agent-memory server `ghcr.io/vectorize-io/hindsight:latest` (`hosts/bee/hindsight.nix`, live 2026-09-21): retain/recall/reflect API + per-bank MCP on Nebula `10.10.0.12:8888`, control-plane UI `:9999` (gated by `HINDSIGHT_CP_ACCESS_KEY`); full image runs BGE embeddings + MiniLM reranker locally, extraction LLM is `deepseek/deepseek-v4-flash` via OpenRouter per-token ($0.055/$0.111 per M, 1M ctx — picked by a 2026-09-22 head-to-head extraction test vs glm-5.3-flash and qwen3.7-flash; glm-5.3-flash day one billed $7.05, the coding-plan endpoint was tried and reverted 2026-09-22 — its request-rate limit starved interactive dsh sessions; refresh/reflect throttles live in the quadlet; key = openrouter-api-key value in agenix `hindsight-env.age`, crussell-readable for the user quadlet). Data: embedded pg0 Postgres in named volume `hindsight-data` (restic-covered via `~/.local/share/containers`; image layers excluded in `backup.nix`). Ingress: bees Caddy `hindsight.internal.crussell.io` (+ `-ui`) — runbook is the `hindsight` skill (chad/skills). Coding agents: `npx @vectorize-io/hindsight-coding-agents install <harness> --server self-hosted --api-url http://10.10.0.12:8888` (dsh wired 2026-09-21).
- Restic backup (daily S3 backup via `hosts/bee/backup.nix`)
- `dsh-web.service` — DeepSeek Harness web UI (`modules/dsh.nix`): loopback `:3080` → `dsh-web-proxy` socket on Nebula `10.10.0.12:3080` → bees Caddy `https://dsh.internal.crussell.io`. Default model `zai-coding/glm-5.3` (personal coding plan; replaces opencode, retired 2026-09-02). `codex` CLI also installed for work-lane delegation. `DSH_HOME` (`/var/lib/dsh`) is a **local git repo** (no remote): agents commit config changes in place after each edit — hand-maintained files only (`sessions/`, `storages/`, `relay/`, `.credentials.yaml` are gitignored, restic covers them; see `modules/dsh.nix` header).
- Beszel agent (default-on via `modules/beszel-agent.nix`)
- `vector.service` — journald→OpenObserve shipper
  (`modules/vector-log-shipper.nix`, central logs live on bees)
- `artifacts-server.service` — static artifact host (`hosts/bee/artifacts.nix` + `artifacts-server.py`, 2026-09-14): serves `~/artifacts` on Nebula `10.10.0.12:8910` → bees Caddy `https://artifacts.internal.crussell.io` (route `hosts/bees/caddy/routes/internal/artifacts.caddy`). Files + folders + generated catalog (`index.html` reads `manifest.json`) + vendored `/assets/` (JetBrains Mono, mermaid) + JSON API (`POST /-/delete`, `/-/reindex`) for the catalog's delete buttons. Published by the dsh `artifacts` skill (`publish-artifact`, shim at `~/.local/bin/`); design governed by the dsh `design` skill. Replaced the hermes-era `python -m http.server` user unit (off-repo, retired same day). Keep-forever retention (no GC — old links must not rot); `~/artifacts` is inside bee's restic backup.

bee is podman-only (no Docker daemon). Deploy with `nix run .#deploy -- bee`
from the deploy origin (`bees`).

> Dev stacks for gpl, polymer, and buildspace were removed 2026-10-23 —
> superseded by sweatshop sandboxes. The thinkpad-side `cjust
> dev-tunnel`/`dev-up` recipes had already gone 2026-10-16.

### gateway — Hetzner Cloud VPS (public ingress)

Source files:

- `hosts/gateway/configuration.nix`
- `hosts/gateway/caddy.nix` — native NixOS Caddy, public TLS termination
- `hosts/gateway/disk-config.nix`

NixOS 26.05 on Hetzner Cloud x86_64 (legacy BIOS boot, GRUB).

- Public IP `178.156.171.212` (DHCP from Hetzner Cloud)
- Nebula `10.10.0.2` (lighthouse + relay, UDP `4242`)
- **Caddy terminates TLS for all `*.crussell.io` public hostnames** (native
  NixOS Caddy, Let's Encrypt HTTP-01 — no Route53, **no secrets on the
  VPS**) and reverse-proxies to each backend over the Nebula overlay.
  This replaced the old nginx TCP-passthrough → bees design, which made bees
  a single point of failure for all public routes.
- Public DNS: `*.crussell.io` → `178.156.171.212` (gateway).
  Internal DNS: `*.internal.crussell.io` → `10.10.0.6` (bees) — bypasses the
  gateway entirely.
- Firewall: TCP `22`, `80`, `443`; UDP `4242`

Public routes (gateway Caddy → backend over Nebula):

| Public hostname             | Backend                                                                                  |
| --------------------------- | ---------------------------------------------------------------------------------------- |
| `homeassistant.crussell.io` | `10.10.0.51:8123` (HA, direct; X-Forwarded-For stripped — see `hosts/gateway/caddy.nix`) |
| `jellyfin.crussell.io`      | `10.10.0.6:8096`                                                                         |
| `photos.crussell.io`        | `10.10.0.6:2283`                                                                         |
| `datenight.crussell.io`     | `10.10.0.6:7890`                                                                         |
| `chex-mix-timer.crussell.io` | `10.10.0.6:8732` (holiday party-timer PWA; quadlets on bees)                            |

> To add/change a public route, edit `hosts/gateway/caddy.nix` and `nix run .#deploy -- gateway`. Adding a new hostname requires it to resolve to the gateway (covered by the `*.crussell.io` wildcard) and Caddy auto-issues its cert on first request via HTTP-01.

- SSH password auth disabled (public-facing)

Nebula certs at `/etc/nebula/{ca.crt,host.crt,host.key}` (deployed manually).
PKI source: `nebula/pki/hetzner-lighthouse.{crt,key.age}`.

Deploy:

```bash
nix run .#deploy -- gateway
```

Install/rebuild (destructive — same IP preserved):

```bash
nix run .#install -- gateway --i-understand-this-wipes-the-disk
```

Use `ssh -o IdentitiesOnly=yes root@178.156.171.212` to verify.

## Nebula VPN

Nix-managed server defaults live in:

- `modules/nebula-client.nix` — shared client defaults for all NixOS server hosts
- `modules/nebula-hosts.nix` — `/etc/hosts` entries for overlay names
- per-host overrides in `hosts/*/configuration.nix`

Current overlay host entries from `modules/nebula-hosts.nix`:

| Nebula IP    | Name / role                                 |
| ------------ | ------------------------------------------- |
| `10.10.0.1`  | `nebula-lh` — local lighthouse on `bee`     |
| `10.10.0.2`  | `nebula-hetzner` — Hetzner lighthouse/relay |
| `10.10.0.3`  | `nas`                                       |
| `10.10.0.6`  | `bees` — production server                  |
| `10.10.0.11` | `phone`                                     |
| `10.10.0.12` | `bee` — dev server                          |
| `10.10.0.10` | `think` — laptop                            |

For NixOS hosts, certs are expected at:

```text
/etc/nebula/ca.crt
/etc/nebula/host.crt
/etc/nebula/host.key
```

`bee` also has local lighthouse certs at:

```text
/etc/nebula-lh/ca.crt
/etc/nebula-lh/host.crt
/etc/nebula-lh/host.key
```

Nebula PKI files:

- Public certs: `nebula/pki/*.crt` (safe to commit)
- Encrypted private keys: `nebula/pki/*.key.age` (safe to commit if correctly encrypted)
- Plain private keys: `nebula/pki/*.key` (gitignored by `nebula/.gitignore`; never commit)
- CA private key: `nebula/pki/ca.key.age` is critical infrastructure; handle with extra care.

Decrypt Nebula key material with the SSH ed25519 key when needed:

```bash
age -d -i ~/.ssh/id_ed25519 nebula/pki/bees.key.age > /tmp/bees.key
```

## Home Directory Layout Contract (2026-10-23)

Server home dirs are infrastructure runtime state, not personal
workspaces. Every path under `~crussell` on bee/bees (and eventually
every host) must be exactly ONE of:

1. **Deployment checkout** — a git repo whose origin is Forgejo
   (`git.crussell.io/chad/*`) or GitHub (private), with its serving
   units declared in cn (`hosts/bee/tastyquant.nix` is the reference
   pattern). Checkout + cn unit + agenix env = the whole deployment.
2. **Declared data/volume state** — service-owned data (e.g.
   `~/filebrowser/data`, `~/nsfw-suite-data`, `~/artifacts`), owned by
   the consuming service/user and covered by backup or explicitly
   documented as ephemeral.
3. **Rebuildable cache** — anything under `~/.cache`, `~/.npm`, etc.
   Safe to delete at any time; nobody may depend on its contents.
4. **Trash** — `~/.local/share/trash`. Treat as deleted.

Anything that fits none of these gets archived to trash or deleted.
Dotfiles come from `modules/server-home.nix` / bubblebox only; a
dotfile dir belonging to a retired tool is trash, not memorabilia.
Development happens in sweatshop sandboxes, not in bare home-dir
checkouts (the `~/Gloo` → sweatshop migration is the known exception
still in progress).

Current bee home (post 2026-10-23 cleanup): `Code` (cn + repos),
`artifacts`, `filebrowser`, `personal`, `purlinens` (→ GitHub +
Railway gitops, in progress), `sweatshop` (renamed successor checkout), `sweatshop-data`,
`sweatshop-old` (retired app data, read-only), `tastyquant`, `Gloo`
(exception, migrating). Current bees home: `Code`, `comfy-tools`,
`noms`, `nsfw-suite`, `nsfw-suite-data`, `deploy-inbox.sh` (review
pending).

## Secrets

Agenix and age are both used:

- `secrets/*.age` — server secrets (aws-env, openrouter-api-key, restic passwords, S3 credentials, beszel-agent-env, forgejo-token).
- `nebula/pki/*.key.age` — Nebula private keys encrypted to the SSH ed25519 public key.

All secrets are encrypted to a single age public key (`crussell` in `secrets/secrets.nix`), so every host that consumes a secret must have the matching private identity at `/home/crussell/.config/age/key.txt` (set as `age.identityPaths` in `modules/base-server.nix`). `bees` and `bee` have always had it; **`nas` and `gateway` first needed a secret for the Beszel agent and so require the identity placed manually** (like Nebula certs) — copy it from `bees` after any `nixos-anywhere` reinstall:

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.6 'cat ~/.config/age/key.txt' \
  | ssh -o IdentitiesOnly=yes <user>@<nas|gateway> \
    'mkdir -p ~/.config/age && cat > ~/.config/age/key.txt && chmod 600 ~/.config/age/key.txt'
```

Gloo env files (`.env` / `.env.local`) are gitignored and backed by 1Password — NOT managed by Nix or agenix.

Rules:

1. Prefer encrypted `*.age` files for new secrets.
2. Do not add plaintext `*.env`, raw keys, tokens, or passwords.
3. If a plaintext secret-like file is already tracked, avoid expanding its usage; consider migrating it to agenix in a separate explicit change.

## Adding or Updating Services

### Preferred: native NixOS module

1. Add a `hosts/<host>/<service>.nix` module or edit the host config.
2. Import it from `hosts/<host>/configuration.nix`.
3. Open firewall ports declaratively with `networking.firewall.allowedTCPPorts` / `allowedUDPPorts` if needed.
4. Deploy with `nix run .#deploy -- <host>`.
5. Verify with `systemctl status`, `journalctl`, `podman compose logs`, and HTTP checks.

### System Podman Quadlet on bees

Existing examples: `linkding.container`, `papra.container`, `caddy/caddy.container`.

1. Add a `.container` file under `hosts/bees/` or `hosts/bees/caddy/`.
2. Add an `environment.etc."containers/systemd/<name>.container"` entry in a Nix module.
3. Ensure data directories/volumes in activation scripts if needed.
4. Deploy `bees` and start/restart `<name>.service`.
5. Add Caddy route if externally reachable.

### Caddy route change

1. Edit `hosts/bees/caddy/Caddyfile` for public routes or `hosts/bees/caddy/routes/internal/*.caddy` for internal routes.
2. Deploy `bees` so Nix updates `/etc/caddy`.
3. Validate and reload Caddy inside the `systemd-caddy` container.
4. Test with `curl -I https://<host>` from a network that can resolve/reach the domain.
