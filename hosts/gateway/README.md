# gateway — Hetzner Cloud VPS (public ingress)

The public face of the homelab: it terminates TLS for every `*.crussell.io` name and reverse-proxies to backends over Nebula, serves as a Nebula lighthouse/relay, and hosts Forgejo. The root [AGENTS.md](../../AGENTS.md) holds the rules, the machine registry, and the change workflow; this runbook covers only this host.

## Host Details

- **Public IP:** `178.156.171.212` (DHCP from Hetzner Cloud)
- **Nebula IP:** `10.10.0.2` (lighthouse + relay, UDP `4242`)
- **OS:** NixOS 26.05 on Hetzner Cloud x86_64 (legacy BIOS boot, GRUB)
- **SSH:** `ssh -o IdentitiesOnly=yes root@10.10.0.2` (Nebula) or `root@178.156.171.212` (public IP) — password auth is disabled (public-facing)
- **Firewall:** TCP `22`, `80`, `443`; UDP `4242`

## Source Files

All paths are relative to `hosts/gateway/`; `configuration.nix` imports each module.

- `configuration.nix` — host config
- `caddy.nix` — native NixOS Caddy, public TLS termination
- `disk-config.nix`
- `forgejo.nix` — Forgejo (`git.crussell.io`); backup and restore: [docs/forgejo-backup/](../../docs/forgejo-backup/README.md)
- `forgejo-dump-bounded.nix` — nightly Forgejo dump into a bounded pull directory
- `bees-watch.nix` — bees off-box liveness watch → Discord

## Public Ingress

- **Caddy terminates TLS for all `*.crussell.io` public hostnames** (native NixOS Caddy, Let's Encrypt HTTP-01 — no Route53) and reverse-proxies to each backend over the Nebula overlay. This replaced the old nginx TCP-passthrough → bees design, which made bees a single point of failure for all public routes.
- The VPS carries **no secrets** for ingress — HTTP-01 needs none. The one deliberate exception is the Discord webhook behind `bees-watch.nix` (see that file's header for the rationale).
- Public DNS: `*.crussell.io` → `178.156.171.212` (gateway). Internal DNS: `*.internal.crussell.io` → `10.10.0.6` (bees) — bypasses the gateway entirely.

## Public Routes

Gateway Caddy → backend over Nebula:

| Public hostname | Backend |
| --- | --- |
| `homeassistant.crussell.io` | `10.10.0.51:8123` (HA, direct; X-Forwarded-For stripped — see `hosts/gateway/caddy.nix`) |
| `jellyfin.crussell.io` | `10.10.0.6:8096` |
| `photos.crussell.io` | `10.10.0.6:2283` |
| `datenight.crussell.io` | `10.10.0.6:7890` |
| `chex-mix-timer.crussell.io` | `10.10.0.6:8732` (holiday party-timer PWA; quadlets on bees) |

> To add/change a public route, edit `hosts/gateway/caddy.nix` and `nix run .#deploy -- gateway`. Adding a new hostname requires it to resolve to the gateway (covered by the `*.crussell.io` wildcard) and Caddy auto-issues its cert on first request via HTTP-01.

## Forgejo

Forgejo itself runs here (`git.crussell.io`). Two things agents do on this host:

- **CI job logs** live in Forgejo's `actions_log` storage; `scripts/ci-log.sh [run]` reads the zstd logs from there over root SSH (see [docs/change-workflow.md](../../docs/change-workflow.md)).
- **Agent-token rotation** runs here as the `forgejo` user (see [secrets/README.md](../../secrets/README.md)).

Nightly dumps are written by `forgejo-dump-bounded.nix` and pulled to bees by `hosts/bees/forgejo-backup-pull.nix`; the whole scheme is documented in [docs/forgejo-backup/](../../docs/forgejo-backup/README.md).

## Nebula

Nebula certs at `/etc/nebula/{ca.crt,host.crt,host.key}` (deployed manually). PKI source: `nebula/pki/hetzner-lighthouse.{crt,key.age}`. Full reference: [nebula/README.md](../../nebula/README.md).

## Deploy

```bash
nix run .#deploy -- gateway
```

Install/rebuild (destructive — same IP preserved):

```bash
nix run .#install -- gateway --i-understand-this-wipes-the-disk
```

Use `ssh -o IdentitiesOnly=yes root@178.156.171.212` to verify.
