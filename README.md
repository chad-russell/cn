# cn

Unified NixOS configurations for my homelab infrastructure — one flake, every
machine: home servers, the public ingress VPS, the NAS, and a NixOS
laptop, all tied together by a Nebula overlay network.

**Something down? [Start with the recovery guide](docs/recovery.md).** It covers
console and LAN access, missing storage, rollback, and restoring data without
Forgejo or an agent. While healthy, [prepare an offline kit](docs/recovery.md#prepare-while-healthy).
For an individual app, find its host, unit and port in the [service map](docs/service-map.md).

**Source of truth:** `flake.nix`, `hosts/*/*.nix`, `modules/*.nix`, and live
host state. Prefer these over older docs when facts disagree. Agent-facing
operating guide: [AGENTS.md](AGENTS.md), a hub that links to per-host
runbooks (`hosts/*/README.md`) and reference docs under `docs/`.

## Hosts

| Host | Hardware | Role |
| --- | --- | --- |
| `bee` | Beelink mini PC | Dev server + local Nebula lighthouse (Hermes, hindsight, toolkit services) |
| `bees` | Production server | Shared + media + internal services behind Caddy ingress (Immich, Jellyfin, *arr, linkding, papra, Kaneo, …) |
| `gateway` | Hetzner Cloud VPS | Public TLS ingress (Caddy, HTTP-01), Nebula lighthouse/relay |
| `nas` | NFS storage server | NFS + Samba exports, btrfs maintenance |
| `homeassistant` | HAOS appliance | Home Assistant OS + local Nebula add-on, incident notes |
| `think` | ThinkPad | NixOS laptop (`hosts/think/`, applied on the laptop, not a deploy target; includes bubblebox/`cjust` user layer) |

Host addressing and deploy metadata live in [`lib/host-meta.nix`](lib/host-meta.nix)
— the single source of truth. Add a host there and the deploy scripts and
`/etc/hosts` overlay follow automatically.

## Layout

```text
flake.nix              # hosts, deploy/install apps, checks
hosts/                 # per-machine NixOS configs + server-bubblebox/ shared CLI profile; bees, bee, nas, gateway, think have README runbooks
modules/               # shared NixOS modules (nebula, restic, …)
lib/                   # host-meta.nix, fleet.nix (addresses + placeholders), nfs-mount helper
pkgs/                  # in-repo packages (bubblebox, publish-artifact, monarch)
nebula/                # overlay network PKI, configs, scripts, reference
scripts/               # deploy.sh, ci-log.sh, check-repo.sh, check-updates.sh, verify-immich.sh
docs/                  # reference docs (change-workflow, adding-a-service, home-directory-layout,
                       # service-map) and topic runbooks (forgejo-backup, immich, kaneo)
secrets/               # agenix-encrypted secrets (README has the inventory)
.forgejo/workflows/    # CI: PR checks, merge → auto-deploy, open PRs kept current, flake updates, update checks
```

## Network

Nebula overlay `10.10.0.0/24` — full topology in
[`nebula/README.md`](nebula/README.md). At home, peers discover each other via
the local lighthouse on `bee`; away, via the Hetzner lighthouse/relay on
`gateway`. Public ingress routes through `gateway` to `bees` without exposing
the home WAN.

## Workflow

- **Origin is Forgejo** (`git.crussell.io/chad/cn`). GitHub `chad-russell/cn`
  is an automatic push mirror — never push to GitHub directly.
- PRs run `ci.yml` (formatting, repo tests and NixOS builds); merging to `main` triggers
  `deploy.yml` to auto-deploy.
- Deploy by hand with `nix run .#deploy -- <host>` **from `bees`** (the deploy
  origin).
- Formatting: `treefmt` (nixfmt RFC 166, via `nix develop -c treefmt --ci`).
- Secrets: agenix — never commit plaintext.
- [Change workflow and rollback](docs/change-workflow.md) · [Add or retire a service](docs/adding-a-service.md) · [Secrets and host replacement](secrets/README.md)
