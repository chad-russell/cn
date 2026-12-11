# nas — NFS storage & RustFS server

Btrfs RAID1 storage server exporting NFS/SMB shares for media, photos, backups, and surveillance, plus the shared RustFS S3 instance. See [AGENTS.md](../../AGENTS.md) for fleet rules and [docs/service-map.md](../../docs/service-map.md) for the infrastructure map.

## Host Details

| Field | Value |
| --- | --- |
| **Role** | Primary storage server (NFS, SMB, shared RustFS S3) |
| **LAN IP** | `192.168.20.31` (primary `enp3s0` 2.5GbE; `enp2s0` DHCP fallback) |
| **Nebula IP** | `10.10.0.3` |
| **OS** | NixOS 26.11 |
| **Hardware** | UGREEN DXP4800 (Intel N100 4C/4T, 32 GB DDR5, 512 GB NVMe root, 4×12 TB SATA HDD Btrfs RAID1 `/pool`) |
| **Firewall** | TCP `2049` (NFS), `9000` (RustFS), plus Samba/WSDD/Avahi ports |
| **SSH** | `ssh -o IdentitiesOnly=yes crussell@10.10.0.3` (key-only; LAN fallback `192.168.20.31`) |
| **Deploy** | `nix run .#deploy -- nas` (run from `bees`) |

## Running Services & Ports

| Unit | Type | Bind / Port | Purpose & Operational Notes |
| --- | --- | --- | --- |
| `nebula@homelab.service` | system | `10.10.0.3` (UDP `4242`) | Nebula overlay client |
| `nfs-server.service` | system | TCP `2049` (`192.168.20.0/24`) | NFSv4 exports: `/pool/media` (`fsid=1`), `/pool/photos` (`fsid=2`), `/pool/backups` (`fsid=3`), `/pool/surveillance` (`fsid=4`); all `rw,no_subtree_check,no_root_squash` |
| `samba-smbd.service` + `samba-wsdd.service` + `avahi-daemon.service` | system | TCP `445` (LAN + Nebula) | Guest-accessible SMB shares (`media`, `photos`, `backups`, `surveillance`, `force user = crussell`) + mDNS/WSDD discovery |
| `rustfs.service` + `rustfs-bucket-init.service` | quadlet + oneshot | `10.10.0.3:9000` (Nebula-only) | Shared S3 object store on `/pool/rustfs` (UID/GID `10001:10001`, single path over Btrfs RAID1; console disabled); bootstraps `openobserve` bucket for central logs |
| `smartd.service` | system | local | Background SMART monitoring with ntfy push alerts (`homelab-alerts`), paired with daily `nas-disks` and `nas-pool-space` (<90%) freshness checks |
| Btrfs maintenance timers | system | scheduled | Monthly scrub + quarterly balance on `/pool` (`btrfs-maintenance.nix`) |
| `beszel-agent.service` | system | outbound WebSocket | Reports root + `/pool` + SMART health (`smartctl` via `CAP_SYS_ADMIN`, `CAP_SYS_RAWIO`) |
| `vector.service` | system | outbound (`10.10.0.6:5080`) | Journald → OpenObserve log shipper |

## Operations & Traps

- **Manual state after reinstall:** Both the age identity (`/home/crussell/.config/age/key.txt`) and Nebula certs (`/etc/nebula/{ca.crt,host.crt,host.key}`) must be placed by hand after `nixos-anywhere` before agenix-backed services (`rustfs`, `beszel-agent`, `vector`) can start ([secrets/README.md](../../secrets/README.md), [nebula/README.md](../../nebula/README.md)).
- **Mirrored S3 credentials:** `secrets/rustfs-env.age` (`RUSTFS_ACCESS_KEY`/`RUSTFS_SECRET_KEY`) is mirrored as `ZO_S3_*` in `secrets/openobserve-env.age` — rotate both files together and redeploy both `nas` and `bees`.
- **Single-path RustFS requirement:** `/pool/rustfs` must stay a single path on Btrfs RAID1 (RustFS refuses multi-directory erasure sets on a single physical filesystem).
- **NFS photos ownership contract:** `/pool/photos` is owned `immich(991):photos(985)` (dirs `2770` setgid, files `0640`). GID `985` is pinned identically in `hosts/nas/configuration.nix` and `hosts/bees/immich-native.nix`; `crussell` belongs to `photos` so SMB (`force user = crussell`) can read it.
- **Consumer mounts:** `bees` mounts `/mnt/media`, `/mnt/photos`, and `/mnt/backups` ([hosts/bees/README.md](../bees/README.md#storage)); `bee` mounts `/mnt/backups`.
- **Unplugged fallback NIC & WoL:** `systemd.network.wait-online.anyInterface = true` prevents boots/deploys from stalling on unplugged `enp2s0`. Both NICs are WoL-armed for `bee`'s `wol-watch.timer` — stop `wol-watch.timer` on `bee` before deliberate power-off.

## Shared RustFS vs a Per-Project Sidecar

Data gets the shared RustFS instance (`10.10.0.3:9000`) when **any** of these hold; otherwise it stays in a per-project sidecar or sandbox:

1. **Survival:** the data must outlive stack teardown or project retirement.
2. **Multiplicity:** more than one service, project, or machine consumes it.
3. **Operational weight:** it needs agenix creds, restic coverage, monitoring, or a TLS hostname.

A sidecar is right when the stack must stay hermetic (self-contained up/down, works offline), its creds are throwaway, and losing the volume costs an afternoon at most.

Open items for the shared instance:

- **No restic coverage for `/pool/rustfs`.** nas is the backup target and has no restic job; Btrfs RAID1 is the only protection. Revisit if the store grows beyond logs.
- **No per-service access keys.** OpenObserve uses the root pair (see the mirrored-credentials trap above). Mint per-service keys when a second consumer appears.

## Source Files

All paths are relative to `hosts/nas/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, networking, `photos` GID 985, SMART + `/pool` freshness checks, Beszel SMART capabilities
- `disk-config.nix` — NVMe root + 4×12 TB Btrfs RAID1 `/pool` layout (onboard eMMC UGOS Pro untouched)
- `nfs-exports.nix` — NFSv4 exports (`/pool/{media,photos,backups,surveillance}`)
- `samba.nix` — SMB shares, Avahi mDNS, and WSDD
- `rustfs.nix` + `rustfs.container` — shared RustFS S3 quadlet, bucket init, and health check
- `btrfs-maintenance.nix` — scheduled Btrfs scrub and balance
- **Shared modules (`modules/`):** `base-server.nix`, `nebula-client.nix`, `beszel-agent.nix`, `vector-log-shipper.nix`, `wol-enable.nix`, `freshness-checks.nix`
