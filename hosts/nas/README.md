# nas — NFS storage server

Btrfs RAID1 storage server exporting NFS/SMB shares for media, photos, backups, and surveillance. See [AGENTS.md](../../AGENTS.md) for fleet rules and [docs/service-map.md](../../docs/service-map.md) for the infrastructure map.

## Host Details

| Field | Value |
| --- | --- |
| **Role** | Primary storage server (NFS, SMB) |
| **LAN IP** | `192.168.20.31` (primary `enp3s0` 2.5GbE; `enp2s0` DHCP fallback) |
| **Nebula IP** | `10.10.0.3` |
| **OS** | NixOS 26.11 |
| **Hardware** | UGREEN DXP4800 (Intel N100 4C/4T, 32 GB DDR5, 512 GB NVMe root, 4×12 TB SATA HDD Btrfs RAID1 `/pool`) |
| **Firewall** | TCP `2049` (NFS), plus Samba/WSDD/Avahi ports |
| **SSH** | `ssh -o IdentitiesOnly=yes crussell@10.10.0.3` (key-only; LAN fallback `192.168.20.31`) |
| **Deploy** | `nix run .#deploy -- nas` (run from `bees`) |

## Running Services & Ports

| Unit | Type | Bind / Port | Purpose & Operational Notes |
| --- | --- | --- | --- |
| `nebula@homelab.service` | system | `10.10.0.3` (UDP `4242`) | Nebula overlay client |
| `nfs-server.service` | system | TCP `2049` (per-host LAN IPs) | NFSv4 exports scoped to exact consumers (`lib/host-meta.nix`): `/pool/media` (`fsid=1`), `/pool/photos` (`fsid=2`), `/pool/surveillance` (`fsid=4`, `root_squash`) to `bees` (`192.168.20.41`); `/pool/backups` (`fsid=3`) to `bees` + `bee` (`192.168.20.105`) |
| `samba-smbd.service` + `samba-wsdd.service` + `avahi-daemon.service` | system | TCP `445` (LAN + Nebula) | Guest-accessible SMB shares (`media`, `photos`, `backups`, `surveillance`, `force user = crussell`) + mDNS/WSDD discovery |
| `smartd.service` | system | local | Background SMART monitoring with Discord `#infra` push alerts, paired with daily `nas-disks` and `nas-pool-space` (<90%) freshness checks |
| Btrfs maintenance timers | system | scheduled | Monthly scrub + quarterly balance on `/pool` (`btrfs-maintenance.nix`) |
| `beszel-agent.service` | system | outbound WebSocket | Reports root + `/pool` + SMART health (`smartctl` via `CAP_SYS_ADMIN`, `CAP_SYS_RAWIO`) |

## Operations & Traps

- **Manual state after reinstall:** Nebula certs (`/etc/nebula/{ca.crt,host.crt,host.key}`) must be placed by hand after `nixos-anywhere` ([nebula/README.md](../../nebula/README.md)). For agenix (`beszel-agent`), paste the reinstalled host's new `/etc/ssh/ssh_host_ed25519_key.pub` into `secrets/secrets.nix`, re-encrypt `beszel-agent-env.age`, and deploy — no manual `~/.config/age/key.txt` copy is needed ([secrets/README.md](../../secrets/README.md)).
- **NFS photos ownership contract:** `/pool/photos` is owned `immich(991):photos(985)` (dirs `2770` setgid, files `0640`). GID `985` is pinned identically in `hosts/nas/configuration.nix` and `hosts/bees/immich.nix`; `crussell` belongs to `photos` so SMB (`force user = crussell`) can read it.
- **Consumer mounts:** `bees` mounts `/mnt/media`, `/mnt/photos`, and `/mnt/backups` ([hosts/bees/README.md](../bees/README.md#storage)); `bee` mounts `/mnt/backups`.
- **Unplugged fallback NIC & WoL:** `systemd.network.wait-online.anyInterface = true` prevents boots/deploys from stalling on unplugged `enp2s0`. Both NICs are WoL-armed for `bee`'s `wol-watch.timer` — stop `wol-watch.timer` on `bee` before deliberate power-off.

## Source Files

All paths are relative to `hosts/nas/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, networking, `photos` GID 985, SMART + `/pool` freshness checks, Beszel SMART capabilities
- `disk-config.nix` — NVMe root + 4×12 TB Btrfs RAID1 `/pool` layout (onboard eMMC UGOS Pro untouched)
- `nfs-exports.nix` — NFSv4 exports (`/pool/{media,photos,backups,surveillance}`)
- `samba.nix` — SMB shares, Avahi mDNS, and WSDD
- `btrfs-maintenance.nix` — scheduled Btrfs scrub and balance
- **Shared modules (`modules/`):** `base-server.nix`, `nebula-client.nix`, `beszel-agent.nix`, `wol-enable.nix`, `freshness-checks.nix`
