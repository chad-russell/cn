# nas — NFS storage server

Btrfs-backed NFS storage for media, photos, and backups, plus the shared RustFS S3 instance. The root [AGENTS.md](../../AGENTS.md) holds the rules, the machine registry, and the change workflow; this runbook covers only this host.

## Host Details

- **LAN IP:** `192.168.20.31`
- **Nebula IP:** `10.10.0.3`
- **OS:** NixOS 26.05
- **Hardware:** UGREEN DXP4800; Btrfs RAID1 with scheduled maintenance
- **Storage pool:** `/pool` — `media`, `photos`, `backups`, exported over NFS
- **SSH:** `ssh -o IdentitiesOnly=yes crussell@10.10.0.3` (deployed as crussell with sudo)

## Source Files

All paths are relative to `hosts/nas/`; `configuration.nix` imports each module.

- `configuration.nix` — host config
- `disk-config.nix` — nas disk layout (UGREEN DXP4800)
- `nfs-exports.nix` — NFS exports
- `samba.nix`
- `rustfs.nix` + `rustfs.container` — shared RustFS S3 object store (`10.10.0.3:9000`)
- `btrfs-maintenance.nix`

## Notes

- bees mounts `/mnt/media`, `/mnt/photos`, and `/mnt/backups` from here (see [hosts/bees/README.md](../bees/README.md#storage)).
- OpenObserve keeps its parquet logs in this host's RustFS instance; its S3 credentials are mirrored in two secret files that must be rotated together ([secrets/README.md](../../secrets/README.md)).
- The Beszel agent reports `/pool` as an extra filesystem.
- Like `gateway`, this host needs the age identity placed by hand after a reinstall before agenix-backed services (such as the Beszel agent) work ([secrets/README.md](../../secrets/README.md)).

Deploy with `nix run .#deploy -- nas` from the deploy origin (`bees`).
