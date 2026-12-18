# Nebula Network Reference

This document describes the current Nebula overlay. The live NixOS host configuration in `hosts/*/configuration.nix` and `modules/nebula-client.nix` is the source of truth for Nix-managed machines; `nebula/configs/phone.yaml.age` holds the encrypted mobile config.

Last reviewed: 2026-12-17.

## Goals

- Keep homelab services reachable from roaming clients.
- Keep local mesh discovery working on the LAN even if public internet is down.
- Route public ingress through Hetzner to the home service endpoint without exposing home WAN details.

## Current Topology

Overlay CIDR: `10.10.0.0/24`

| Nebula IP | Role |
| --- | --- |
| `10.10.0.1` | Local lighthouse on `bee`, UDP `4243`, discovery-only/tun disabled |
| `10.10.0.2` | Hetzner lighthouse + relay, public UDP `4242` |
| `10.10.0.3` | `nas` NixOS host |
| `10.10.0.6` | `bees` production server (internal Caddy, `*.internal.crussell.io`) |
| `10.10.0.10` | `think` laptop |
| `10.10.0.11` | `phone` |
| `10.10.0.12` | `bee` Beelink mini PC |
| `10.10.0.51` | `homeassistant` HAOS (via local add-on) |

## Agent Quick Reference

Moved here from the root `AGENTS.md` on 2026-12-09. Where this page and the Nix configuration disagree, the configuration wins.

**Where the Nix-managed config lives**

- `modules/nebula-client.nix` — shared client defaults for all NixOS server hosts
- `modules/nebula-hosts.nix` — `/etc/hosts` entries for overlay names, generated from `lib/host-meta.nix`
- per-host overrides in `hosts/*/configuration.nix`

**Overlay hostnames** — the `/etc/hosts` entries generated from `lib/host-meta.nix`:

| Nebula IP | Name / role |
| --- | --- |
| `10.10.0.1` | `nebula-lh` — local lighthouse on `bee` |
| `10.10.0.2` | `nebula-hetzner` — Hetzner lighthouse/relay |
| `10.10.0.3` | `nas` |
| `10.10.0.6` | `bees` — production server |
| `10.10.0.10` | `think` — laptop |
| `10.10.0.11` | `phone` |
| `10.10.0.12` | `bee` — dev server |
| `10.10.0.51` | `homeassistant` — HAOS |

**Certificates:** NixOS hosts get `ca.crt` and `<stem>.crt` straight from `nebula/pki/` in the Nix store and decrypt `<stem>.key.age` at activation via agenix (`/run/agenix/nebula-host-key`, plus `/run/agenix/nebula-lh-key` on `bee`) using `/etc/ssh/ssh_host_ed25519_key` — see [NixOS Deployment Notes](#nixos-deployment-notes). No manual `/etc/nebula/` SCP is required.

**PKI file safety**

- Public certs: `nebula/pki/*.crt` (safe to commit)
- Encrypted private keys: `nebula/pki/*.key.age` (safe to commit if correctly encrypted)
- Plain private keys: `nebula/pki/*.key` (gitignored by `nebula/.gitignore`; never commit)
- CA private key: `nebula/pki/ca.key.age` is critical infrastructure; handle with extra care.

Decrypt Nebula key material with the SSH ed25519 key when needed:

```bash
age -d -i ~/.ssh/id_ed25519 nebula/pki/bees.key.age > /tmp/bees.key
```

## Traffic Flow

At home:

- Clients discover peers via local lighthouse `10.10.0.1` at `192.168.20.105:4243`.
- Clients prefer LAN underlay addresses with `preferred_ranges: ["192.168.20.0/24"]`.
- Service traffic to `10.10.0.6` lands on `bees`.

Away from home:

- Clients reach Hetzner lighthouse/relay `10.10.0.2` at `178.156.171.212:4242`.
- Direct peer paths are attempted first; relay via Hetzner is available when direct NAT traversal fails.

Public ingress (`*.crussell.io`):

```text
Internet -> Hetzner Caddy (TLS, HTTP-01) -> backend over Nebula
            178.156.171.212   (10.10.0.51 HA, 10.10.0.6 bees, ...)
```

Internal DNS (`*.internal.crussell.io`):

- Route53 points at the Nebula service endpoint `10.10.0.6`.
- Caddy on `bees` terminates TLS and routes to LAN/Nebula backends.

## Important Files

Nix-managed current config:

- `modules/nebula-client.nix` - shared client defaults for NixOS servers.
- `modules/nebula-hosts.nix` - `/etc/hosts` entries for overlay names.
- `hosts/bee/configuration.nix` - `bee` client plus local lighthouse.
- `hosts/bees/configuration.nix` - `bees` client (service endpoint `10.10.0.6`).
- `hosts/nas/configuration.nix` - `nas` client (`10.10.0.3`).
- `hosts/gateway/configuration.nix` - Hetzner public lighthouse + relay (`10.10.0.2`).
- `hosts/think/configuration.nix` - `think` laptop client (native `nebula@homelab`, `10.10.0.10`; cert + agenix key from `nebula/pki/thinkpad.*`).

PKI, mobile config, and helper scripts:

- `nebula/configs/phone.yaml.age` - encrypted phone config with embedded key.
- `nebula/pki/` - CA, certs, and encrypted private keys.
- `nebula/scripts/init-ca.sh`, `nebula/scripts/gen-certs.sh`, `nebula/scripts/check-certs.sh`, and `nebula/scripts/renew-certs.sh` - CA/cert generation, expiry-audit, and renewal helper scripts (invoke inside `nix shell nixpkgs#nebula` or `nix develop`).

## Live Services

On `bee`:

- `nebula@homelab.service` -> client identity `10.10.0.12`.
- `nebula@lighthouse.service` -> local lighthouse identity `10.10.0.1`, UDP `4243`, tun disabled.

On `bees`:

- `nebula@homelab.service` -> service endpoint identity `10.10.0.6`.

On `nas`:

- `nebula@homelab.service` -> client identity `10.10.0.3`.

On `gateway` (Hetzner):

- `nebula@homelab.service` -> lighthouse + relay identity `10.10.0.2`, UDP `4242`.

## Certificate Model

CA files:

- `nebula/pki/ca.crt` - public CA certificate.
- `nebula/pki/ca.key.age` - encrypted CA private key; critical infrastructure.
- Plain `*.key` files are gitignored by `nebula/.gitignore` and must not be committed.

Common identities:

- `crussell-lh-local` -> `10.10.0.1/24`, groups: `lighthouse`.
- `bees` -> `10.10.0.6/24` (with `unsafeNetworks: 192.168.20.0/24`), production server service endpoint. Note: the live 2026–2027 cert was inherited from `k2-host` and keeps CN `k2-host` until the next renewal (normalize to CN `bees` via `renew-certs.sh --only bees --name bees --groups servers --apply`).
- `hetzner-lighthouse` -> `10.10.0.2/24`, groups include lighthouse/relay access.
- `bee-host`, `thinkpad`, `nas`, `phone`, `homeassistant` have matching cert/key files in `nebula/pki/`.

Example signing command (using `nebula-cert` from nixpkgs):

```bash
cd /home/crussell/Code/cn/nebula/pki

nix shell nixpkgs#nebula -c nebula-cert sign \
  -ca-crt ca.crt \
  -ca-key ca.key \
  -name "new-host" \
  -networks "10.10.0.X/24" \
  -groups "servers" \
  -out-crt new-host.crt \
  -out-key new-host.key
```

Encrypt new private keys before committing:

```bash
age -e -R <(printf '%s\n' 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOpNEpdHo8X0L9rgsJ+8fuXA4DodZftJaCd3Q6eCrVsw crussell@fedora') \
  -o new-host.key.age new-host.key
```

## Certificate Expiry & Renewal

**Automated host monitoring (`freshness-nebula-certs`):** `modules/freshness-checks.nix` automatically registers a daily `freshness-nebula-certs.timer` / `freshness-nebula-certs.service` on every NixOS host with an enabled `services.nebula.networks` entry (`bee` — both `homelab` and `lighthouse`, `bees`, `nas`, `gateway`, and `think`). It inspects each network's live `cert` and `ca` files with `nebula-cert print -json` and alerts via Discord `#infra` if:

- any host certificate has fewer than **45 days** remaining (or is expired/unreadable), or
- any CA certificate has fewer than **90 days** remaining.

**Fleet-wide PKI audit (`nebula/scripts/check-certs.sh`):** Because `phone` and `homeassistant` are not NixOS hosts, audit the full PKI directory (including non-NixOS devices) at any time with:

```bash
nix develop -c ./nebula/scripts/check-certs.sh
# Override the host warning threshold (default 45 days):
nix develop -c ./nebula/scripts/check-certs.sh --warn-days 60
```

**Current renewal window:**

- **2027-05-04:** `bee-host`, `bees`, `crussell-lh-local`, `hetzner-lighthouse`, `nas`, `phone`, and `thinkpad` (alerts start ~2027-03-20).
- **2027-06-09:** `homeassistant` (HAOS add-on — renew alongside the May wave so all host certs stay aligned).
- **2036-05-01:** `ca.crt` (`Crussell Nebula CA`).

**Scripted renewal (`nebula/scripts/renew-certs.sh`):** Dry-run by default; decrypts `ca.key.age` into a mode-0700 temp directory, preserves each cert's `networks`, `groups`, and `unsafeNetworks`, verifies against `ca.crt`, and re-encrypts each new key directly to all recipients declared in `nebula/pki/secrets.nix` (admin age key, admin SSH key, and the target host's SSH host key — plaintext keys never touch `nebula/pki/`):

```bash
# Preview the renewal plan (dry-run)
nix develop -c ./nebula/scripts/renew-certs.sh

# Renew a single host (e.g. normalizing bees's CN from k2-host -> bees)
nix develop -c ./nebula/scripts/renew-certs.sh --only bees --name bees --groups servers --apply

# Renew all host certs for the May wave
nix develop -c ./nebula/scripts/renew-certs.sh --apply
```

After running `--apply`, commit and open a PR: NixOS hosts (`bee`, `bees`, `nas`, `gateway`) roll out the renewed certs/keys automatically via agenix + `deploy.yml` (and `think` picks up `thinkpad.*` on its next `nixos-rebuild switch`). Only non-NixOS devices (`phone` via `nebula/configs/phone.yaml.age` and `homeassistant` via the HAOS Nebula add-on) need manual updates. Always confirm out-of-band / LAN access before merging a renewal that restarts Nebula on `gateway`.

## NixOS Deployment Notes

For Nix-managed hosts (`bee`, `bees`, `nas`, `gateway`, `think`), Nebula config, certificates, and private keys are all managed declaratively by Nix + agenix:

- `ca` and `cert` point at `nebula/pki/ca.crt` and `nebula/pki/<stem>.crt` in the Nix store.
- `key` points at `/run/agenix/nebula-host-key` (owned `root:nebula-homelab`, mode `0440`), decrypted at activation via `/etc/ssh/ssh_host_ed25519_key`.
- `bee`'s local lighthouse (`nebula@lighthouse.service`) uses `nebula/pki/crussell-lh-local.crt` and `/run/agenix/nebula-lh-key` (owned `root:nebula-lighthouse`, mode `0440`).

After reinstalling a NixOS host, paste its new `/etc/ssh/ssh_host_ed25519_key.pub` into both `secrets/secrets.nix` and `nebula/pki/secrets.nix`, re-encrypt its `.age` files, commit, and deploy — no manual `/etc/nebula/` copy is needed.

Deploy NixOS config or cert changes with:

```bash
nix run .#deploy -- bee
nix run .#deploy -- bees
```

## Hetzner Lighthouse / Relay

Hetzner is now Nix-managed via `hosts/gateway/configuration.nix`. Live details:

- SSH: `root@178.156.171.212` (or `root@10.10.0.2` via Nebula)
- OS: NixOS 26.11
- Service: `nebula@homelab.service` (native NixOS module)
- Certs come from `nebula/pki/{ca,hetzner-lighthouse}.crt` in the Nix store; private key decrypts via agenix to `/run/agenix/nebula-host-key`

Deploy changes:

```bash
nix run .#deploy -- gateway
```

## Client Expectations

All roaming clients should:

- statically map the local lighthouse: `10.10.0.1 -> 192.168.20.105:4243`.
- statically map the public lighthouse/relay: `10.10.0.2 -> 178.156.171.212:4242`.
- list both lighthouses in `lighthouse.hosts`.
- enable relay use and include `10.10.0.2` in `relay.relays`.
- include `preferred_ranges: ["192.168.20.0/24"]`.

Local-only LAN nodes may use only the local lighthouse if roaming connectivity is unnecessary.

## Adding a New Machine

1. Pick a free Nebula IP in `10.10.0.0/24`.
2. Sign a cert/key with appropriate groups (`nix shell nixpkgs#nebula -c nebula-cert sign ...`).
3. Encrypt the private key before committing it.
4. For NixOS, register the encrypted host key in `nebula/pki/secrets.nix`, add the host's stem to `pkiStems` in `modules/nebula-client.nix`, and import `../../modules/nebula-client.nix` in the host config (no manual `/etc/nebula/` copy needed).
5. For manual/mobile clients, model the YAML on `modules/nebula-client.nix` (or `nebula/configs/phone.yaml.age`) using the current lighthouse mappings:
   - `10.10.0.1 -> 192.168.20.105:4243`
   - `10.10.0.2 -> 178.156.171.212:4242`
6. Start/restart Nebula and test connectivity.

## Testing Checklist

On `bee`:

```bash
systemctl status nebula@homelab.service nebula@lighthouse.service --no-pager -n 20
ss -ulnp | rg '4242|4243'
ping -c 3 10.10.0.2
```

On `bees`:

```bash
systemctl status nebula@homelab.service --no-pager -n 20
ping -c 3 10.10.0.1
ping -c 3 10.10.0.2
```

On a client:

```bash
ip addr show nebula.homelab || ip addr show nebula0
ping -c 3 10.10.0.1
ping -c 3 10.10.0.2
ping -c 3 10.10.0.6
```

Service checks:

- At home, internal services should use direct LAN underlay where possible.
- Away from home, `10.10.0.6` should remain reachable through direct NAT traversal or Hetzner relay.
- `*.internal.crussell.io` should resolve to/reach the service endpoint.

## Troubleshooting

On `bee`:

```bash
journalctl -u nebula@homelab.service --no-pager -n 100
journalctl -u nebula@lighthouse.service --no-pager -n 100
ss -ulnp | rg '4242|4243'
ip addr show nebula.homelab
```

On `bees`:

```bash
journalctl -u nebula@homelab.service --no-pager -n 100
ss -ulnp | rg '4242'
ip addr show nebula.homelab
```

On `gateway` (Hetzner):

```bash
journalctl -u nebula@homelab.service --no-pager -n 100
systemctl status nebula@homelab.service
ss -ulnp | rg '4242'
```

Useful indicators:

- If roaming clients can hit `10.10.0.2` but not `10.10.0.6`, verify relay settings and cert groups on Hetzner.
- If local discovery fails, verify UDP `4243` on `bee` and `nebula@lighthouse.service`.
- If LAN route to `192.168.20.0/24` fails through `10.10.0.6`, verify the service endpoint cert and `unsafe-networks` expectations.

## Security Notes

- **Overlay firewall (default-deny for the public VPS):** `modules/nebula-client.nix` allows the trusted inner mesh (`group: servers`, `host: thinkpad`, `host: phone`) plus ICMP, and isolates `hetzner-lighthouse` (`gateway`, the only internet-exposed host — note its cert shares `group: client`, so rules match `thinkpad`/`phone` by cert CN rather than `group: client`):
  - `bees` permits `hetzner-lighthouse` only on ICMP, `:8096` (Jellyfin), `:2283` (Immich), `:5173` (Kaneo), and `:443` (L7-restricted in `hosts/bees/caddy/Caddyfile` to `beszel.internal.crussell.io` and `nix-cache.internal.crussell.io`).
  - `bee` permits `hetzner-lighthouse` on ICMP only (no TCP/UDP ports).
  - `nas` permits only ICMP (`any`), SSH `:22`, and SMB `:445` from `servers`/`thinkpad`/`phone`.
  - `think` permits only ICMP, SSH `:22`, and Paseo `:6767` from `servers`/`phone`.
  - `gateway` permits only ICMP and SSH `:22` from `servers`/`thinkpad`/`phone` (underlay UDP `4242` lighthouse/relay traffic is outside the overlay firewall).
  - `homeassistant` (`hosts/homeassistant/addons/nebula/nebula.yaml`) permits `hetzner-lighthouse` only on ICMP and `:8123`.
- Never commit raw private keys (`*.key`).
- Treat `nebula/pki/ca.key.age` as critical infrastructure.
- Treat embedded mobile configs as sensitive; `phone.yaml` must remain encrypted as `phone.yaml.age`.
- Do not rewrite cert history unless intentionally rotating/revoking keys.
