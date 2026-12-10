# backup/ — restic excludes for think

This directory holds one live file: `excludes`, the list of what think's
restic backup skips. The backup itself is NixOS config,
[`services.restic.backups.think`](../../think/backup.nix).

Until 2026-12-10 a container-based backup lived here too (image, quadlet
timers, credential seeding, a `restic.sh` wrapper). It was Bluefin-only and
is in git history.

## What runs

S3-only restic backup of `/home/crussell`: a daily backup plus forget/prune
(`--keep-daily 30 --keep-monthly 12`), and a weekly integrity check that
reads 5% of the repo. Failures notify the `homelab-backups` ntfy topic.

- Units: `restic-backups-think.service` / `.timer`,
  `restic-backups-think-check.service` / `.timer`.
- Repository: `s3:https://s3.us-east-2.amazonaws.com/crussell-restic-backups/think`
  (defined once, in `backup.nix`).
- Credentials: agenix, `secrets/restic-password-think.age` and
  `secrets/restic-s3-credentials.age`, decrypted to `/run/agenix/`.
- Identity: `~/.config/age/key.txt`, the fleet age key
  ([secrets/README.md](../../../secrets/README.md)).

**S3-only by design.** The laptop roams, and NFS-to-NAS is fragile off the home
network. S3 works over any internet connection and matches the policy that
everything important lives offsite. The NAS hosts (bees/bee) keep the local-copy
tier; think does not. `~/Code`, `~/.config`, `~/.ssh`, Flatpak app data
(`~/.var/app`: logins, profiles, Bottles prefixes) and the like ship to S3;
caches, build artifacts, container storage, the trash, Steam game installs and
VM images are excluded via `excludes`.

## Editing `excludes`

Two reliable forms; the file's header has the details:

1. **Bare basename** (no slash): matched against the last path component of
   every node, anywhere in the tree. The catchall for caches and build
   artifacts.
2. **`/data/<path>`**: a home-relative path, root-anchored.

`/data` is a historical prefix. The Bluefin-era container bound home at
`/data`, and the first NixOS backup kept the file byte-identical by having
`backup.nix` rewrite `/data/` into the real home path at build time. Keep
writing anchored patterns with it; the comment in `backup.nix` explains why
the rewrite exists.

Nothing to re-run after an edit: commit, merge, and apply on the laptop
([hosts/think/README.md](../../think/README.md), "Applying changes").

## Manual operations

```bash
# run a backup right now
sudo systemctl start restic-backups-think.service
sudo journalctl -u restic-backups-think.service -f

# the timers
systemctl list-timers 'restic-*'
```

Ad-hoc restic against the same repo. `restic` is not on the system `PATH`
and the credentials are root-only, so this takes the binary from the backup
unit, the credentials from the unit's own environment file, and the unit's
cache directory (without the last, restic warns and runs slower):

```bash
R=$(systemctl show -p ExecStart --value restic-backups-think.service \
  | sed -n 1p | sed -E 's/^.*path=([^ ;]+).*$/\1/')
sudo systemd-run --pipe --wait --collect --quiet \
  -p EnvironmentFile=/run/agenix/restic-s3-credentials \
  -p Environment="RESTIC_REPOSITORY=s3:https://s3.us-east-2.amazonaws.com/crussell-restic-backups/think RESTIC_PASSWORD_FILE=/run/agenix/restic-password RESTIC_CACHE_DIR=/var/cache/restic-backups-think" \
  "$R" snapshots
```

The last word is any restic subcommand: `snapshots`, `ls latest`,
`stats --mode raw-data`, `forget <snapshot-id> --prune`. For a restore, make
the target first and pass it more arguments (`"$R" restore --target
/var/tmp/restore latest`); restic will not create the target itself.

## Notes

- The restic cache is `/var/cache/restic-backups-think` (the unit sets
  `RESTIC_CACHE_DIR`; a transient unit has no `$HOME`, hence passing it).
  Deleting it only slows the next run.
- Not in the backup, and not in the repo either: the Nebula certs in
  `/etc/nebula`, the NetworkManager profiles, the SSH host keys and the
  Bluetooth pairings. They are hand-placed state, listed in
  [hosts/think/README.md](../../think/README.md), "Disk layout".
