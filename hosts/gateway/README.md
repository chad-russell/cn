# gateway — Hetzner Cloud VPS (public ingress)

Public edge of the homelab: terminates TLS for all `*.crussell.io` hostnames (Let's Encrypt HTTP-01) and reverse-proxies to backends over Nebula, serves as the public Nebula lighthouse/relay, and hosts Forgejo (`git.crussell.io`). See [AGENTS.md](../../AGENTS.md) for fleet rules and [docs/service-map.md](../../docs/service-map.md) for the complete route map.

## Host Details

| Field | Value |
| --- | --- |
| **Role** | Public TLS ingress (`*.crussell.io`), public Nebula lighthouse + relay, Git forge (`git.crussell.io`), off-box liveness monitor |
| **Public IP** | `178.156.171.212` (Hetzner Cloud DHCP on `enp1s0`) |
| **Nebula IP** | `10.10.0.2` (lighthouse + relay, UDP `4242`) |
| **OS** | NixOS 26.11 on Hetzner Cloud x86_64 (legacy BIOS, GRUB) |
| **Firewall** | TCP `22`, `80`, `443`, `2222`; UDP `4242` |
| **SSH** | `ssh -o IdentitiesOnly=yes root@10.10.0.2` (public fallback `root@178.156.171.212`; key-only, `fail2ban` active) |
| **Deploy** | `nix run .#deploy -- gateway` (run from `bees`) |

## Running Services & Ports

| Unit | Type | Bind / Port | Purpose & Operational Notes |
| --- | --- | --- | --- |
| `caddy.service` | system (native NixOS) | TCP `80`, `443` | Terminates TLS for all `*.crussell.io` routes via Let's Encrypt HTTP-01 (no Route53 credentials); proxies over Nebula |
| `nebula@homelab.service` | system | UDP `4242`, `10.10.0.2` | Public Nebula lighthouse + relay (certs `/etc/nebula/`, PKI `hetzner-lighthouse.*`) |
| `forgejo.service` | system | `127.0.0.1:3000` (HTTP), TCP `2222` (Git SSH) | Self-hosted Git forge (`git.crussell.io`, SQLite, registration disabled, Actions enabled); state `/var/lib/forgejo` |
| `forgejo-dump-bounded.timer` | system | nightly | Bounded `forgejo dump` (retain 3) into `dump-temp/`, pulled to `bees` for restic backup |
| `bees-watch.timer` | system | timer every 2 min | Off-box ping of `bees` (`10.10.0.6`); alerts Discord `#infra` via webhook after 3 consecutive misses (~6 min) |
| `fail2ban.service` | system | watches `:22` | SSH brute-force protection (`maxretry = 5`, incremental backoff) |
| `beszel-agent.service` | system | outbound WebSocket | Host metrics pushed to `beszel.internal.crussell.io` over Nebula |
| `vector.service` | system | outbound (`10.10.0.6:5080`) | Journald → OpenObserve log shipper over Nebula |

### Public Routes (`*.crussell.io`)

Configured in `hosts/gateway/caddy.nix` (public DNS `*.crussell.io` → `178.156.171.212`; `*.internal.crussell.io` resolves directly to `10.10.0.6` and bypasses gateway):

| Public Hostname | Backend | Notes |
| --- | --- | --- |
| `homeassistant.crussell.io` | `10.10.0.51:8123` | Home Assistant (direct over Nebula; `10.10.0.2` in HA `trusted_proxies`) |
| `jellyfin.crussell.io` | `10.10.0.6:8096` | Jellyfin (`bees`) |
| `photos.crussell.io` | `10.10.0.6:2283` | Immich (`bees`) |
| `datenight.crussell.io` | `10.10.0.6:7890` | Date Night restaurant picker (`bees`) |
| `chex-mix-timer.crussell.io` | `10.10.0.6:8732` | Chex Mix Timer holiday PWA (`bees`) |
| `kaneo.crussell.io` | `10.10.0.6:5173` | Kaneo PM (`bees`, WebSockets supported) |
| `glen.crussell.io` | static `/srv/glen-site` | Google OAuth consent branding + privacy policy |
| `noms.crussell.io` | `10.10.0.6:3097` | Noms food planner (`bees`); `/design/*` served statically from `/srv/noms` |
| `purlinens-preview.crussell.io` | `10.10.0.12:3002` | Pürlin rebuild preview (`bee`, user unit `purlinens.service`) |
| `git.crussell.io` | `127.0.0.1:3000` | Forgejo (`gateway`); Git-over-SSH uses `:2222` directly |

## Operations & Traps

- **Lockout-sensitive host:** Never restart `nebula@homelab.service`, `sshd`, networking, or gateway `caddy.service` without explicit confirmation in the same request — remote access often traverses this host.
- **Adding/changing a public route:** Edit `hosts/gateway/caddy.nix` and deploy `gateway`. Wildcard DNS `*.crussell.io` already points here and Caddy auto-issues the cert on first request via HTTP-01.
- **Forgejo operations:**
  - Read CI job logs from any host with gateway root SSH: `scripts/ci-log.sh [run]` (reads zstd logs from Forgejo `actions_log`; see [docs/change-workflow.md](../../docs/change-workflow.md)).
  - Rotate the agent API token here as the `forgejo` user ([secrets/README.md](../../secrets/README.md)).
  - Backups and restore procedure: [docs/forgejo-backup/](../../docs/forgejo-backup/README.md).
- **Minimal-secrets VPS posture:** Public TLS needs no credentials (HTTP-01), and Forgejo dumps are pulled off-box by `bees` so no S3 keys live here. The only agenix secrets on gateway are `discord-infra-webhook.age` (`bees-watch`), `beszel-agent-env.age`, and `openobserve-env.age` (Vector log shipper).
- **Reinstall & manual state:** Destructive reinstall (preserves public IP): `nix run .#install -- gateway --i-understand-this-wipes-the-disk`. Afterward, place Nebula certs (`/etc/nebula/` from `nebula/pki/hetzner-lighthouse.*`) and the age identity (`/home/crussell/.config/age/key.txt`) by hand ([nebula/README.md](../../nebula/README.md), [secrets/README.md](../../secrets/README.md)).

## Source Files

All paths are relative to `hosts/gateway/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, public Nebula lighthouse/relay, firewall, `fail2ban`, `gateway-cert` freshness check
- `caddy.nix` — native NixOS Caddy public TLS termination and routes
- `disk-config.nix` — Hetzner BIOS/GRUB disk layout
- `forgejo.nix` — Forgejo (`git.crussell.io`, built-in SSH `:2222`)
- `forgejo-dump-bounded.nix` — nightly bounded Forgejo dump (retain 3)
- `bees-watch.nix` — off-box `bees` liveness probe → Discord `#infra`
- **Shared modules (`modules/`):** `base-server.nix`, `beszel-agent.nix`, `vector-log-shipper.nix`, `freshness-checks.nix` (does **not** import `nebula-client.nix`)
