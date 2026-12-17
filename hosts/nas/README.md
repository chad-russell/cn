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
| Btrfs maintenance timers | system | scheduled | Daily read-only `/pool` snapshots (`btrfs-snapshots.timer`, 14 kept for `@media`/`@photos`/`@backups`), monthly scrub, and quarterly balance (`btrfs-maintenance.nix`) |
| `beszel-agent.service` | system | outbound WebSocket | Reports root + `/pool` + SMART health (`smartctl` via `CAP_SYS_ADMIN`, `CAP_SYS_RAWIO`) |

## Operations & Traps

- **Manual state after reinstall:** After `nixos-anywhere`, paste the reinstalled host's new `/etc/ssh/ssh_host_ed25519_key.pub` into `secrets/secrets.nix` and `nebula/pki/secrets.nix`, re-encrypt `beszel-agent-env.age`, `discord-infra-webhook.age`, and `nas.key.age`, and deploy — no manual `/etc/nebula/` or `~/.config/age/key.txt` copy is needed ([secrets/README.md](../../secrets/README.md), [nebula/README.md](../../nebula/README.md)).
- **NFS photos ownership contract:** `/pool/photos` is owned `immich(991):photos(985)` (dirs `2770` setgid, files `0640`). GID `985` is pinned identically in `hosts/nas/configuration.nix` and `hosts/bees/immich.nix`; `crussell` belongs to `photos` so SMB (`force user = crussell`) can read it.
- **Consumer mounts:** `bees` mounts `/mnt/media`, `/mnt/photos`, and `/mnt/backups` ([hosts/bees/README.md](../bees/README.md#storage)); `bee` mounts `/mnt/backups`.
- **Unplugged fallback NIC & WoL:** `systemd.network.wait-online.anyInterface = true` prevents boots/deploys from stalling on unplugged `enp2s0`. Both NICs are WoL-armed for `bee`'s `wol-watch.timer` — stop `wol-watch.timer` on `bee` before deliberate power-off.

## Btrfs Snapshots & Rollback (`/pool`)

### How it works

`hosts/nas/btrfs-maintenance.nix` enables `modules/btrfs-snapshots.nix` against the 4-disk RAID1 pool (`mountPoint = "/pool/media"`, resolved dynamically via `findmnt` so snapshots survive drive replacements):

- **Schedule:** `btrfs-snapshots.timer` runs daily (persistent, 30 min jitter) and alerts Discord `#infra` via `alert-failure@btrfs-snapshots.service` if any snapshot or prune fails.
- **Covered subvolumes:** `@media`, `@photos`, and `@backups` (14 daily read-only snapshots retained per subvolume). `@surveillance` and `@scratch` are intentionally excluded because they are `nodatacow`/disposable.
- **Storage location:** Snapshots live on the pool's top-level subvolume (`subvolid=5`) under `.snapshots/<subvol>/<YYYY-MM-DD_HHMMSS>`, NOT inside `/pool/<name>`, so NFS/SMB clients cannot see or delete them.
- **Disk usage:** Snapshots are copy-on-write and consume zero extra space until data changes or is deleted. Deleted files stay allocated until the last snapshot referencing them expires (up to 14 days) or is manually removed with `sudo btrfs subvolume delete`.

### Inspecting snapshots

Mount the pool's top-level subvolume (`subvolid=5`) temporarily:

```bash
ssh -o IdentitiesOnly=yes crussell@10.10.0.3
POOL_DEV="$(findmnt -n -o SOURCE -T /pool/media | cut -d'[' -f1)"
sudo mkdir -p /mnt/pool-top
sudo mount -o subvolid=5 "$POOL_DEV" /mnt/pool-top

# List available snapshots
sudo ls -la /mnt/pool-top/.snapshots/@photos
sudo ls -la /mnt/pool-top/.snapshots/@media
sudo ls -la /mnt/pool-top/.snapshots/@backups
```

Unmount when done:

```bash
sudo umount /mnt/pool-top && sudo rmdir /mnt/pool-top
```

### Recovering specific files or directories (non-destructive)

For accidental deletions or bad edits, copy files straight out of the read-only snapshot into the live subvolume using `--reflink=auto` (instant, zero extra disk space on the same btrfs filesystem):

```bash
sudo cp -a --reflink=auto \
  "/mnt/pool-top/.snapshots/@photos/2026-12-16_000512/library/path/to/file" \
  "/pool/photos/library/path/to/file"
```

For a whole directory tree, use `rsync -aH --info=progress2` from the snapshot path into `/pool/<name>/...`.

### Rolling back an entire subvolume

If a whole subvolume needs to be rewound (e.g., a bad bulk sync or corruption on `@photos`):

1. **Stop consumers** so nothing writes during the swap (on `bees`: `sudo systemctl stop immich-server.service`; on `nas`: `sudo systemctl stop nfs-server.service samba-smbd.service`).
2. **Mount the pool top-level** as shown above (`/mnt/pool-top`), then unmount the live subvolume on `nas`:
   ```bash
   sudo umount /pool/photos
   ```
3. **Move the broken subvolume aside and promote a writable copy of the snapshot:**
   ```bash
   sudo mv /mnt/pool-top/@photos /mnt/pool-top/@photos.broken
   sudo btrfs subvolume snapshot \
     /mnt/pool-top/.snapshots/@photos/<YYYY-MM-DD_HHMMSS> \
     /mnt/pool-top/@photos
   ```
4. **Remount and restart services:**
   ```bash
   sudo mount /pool/photos
   sudo systemctl start nfs-server.service samba-smbd.service
   sudo umount /mnt/pool-top && sudo rmdir /mnt/pool-top
   ```
   Then restart consumers on `bees` (e.g. `sudo systemctl start immich-server.service`) and verify data integrity.
5. **Reclaim space once confirmed:** remount `subvolid=5` and delete the old subvolume:
   ```bash
   sudo btrfs subvolume delete /mnt/pool-top/@photos.broken
   ```

## Source Files

All paths are relative to `hosts/nas/`; `configuration.nix` imports each host module.

- `configuration.nix` — host config, networking, `photos` GID 985, SMART + `/pool` freshness checks, Beszel SMART capabilities
- `disk-config.nix` — NVMe root + 4×12 TB Btrfs RAID1 `/pool` layout (onboard eMMC UGOS Pro untouched)
- `nfs-exports.nix` — NFSv4 exports (`/pool/{media,photos,backups,surveillance}`)
- `samba.nix` — SMB shares, Avahi mDNS, and WSDD
- `btrfs-maintenance.nix` — daily `/pool` read-only Btrfs snapshots (`@media`, `@photos`, `@backups`), monthly scrub, and quarterly balance
- **Shared modules (`modules/`):** `base-server.nix`, `btrfs-snapshots.nix`, `nebula-client.nix`, `beszel-agent.nix`, `wol-enable.nix`, `freshness-checks.nix`
