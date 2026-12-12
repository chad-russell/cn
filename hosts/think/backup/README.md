# backup/ — restic excludes for think

This directory holds one live file: `excludes`, the list of what think's
restic backup skips. The backup itself is NixOS config,
[`services.restic.backups.think`](../backup.nix).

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
2. **`/home/crussell/<path>`**: a literal home-relative path, root-anchored
   to the backup target (`/home/crussell`). Use this for location-specific
   directories where a bare basename would be too broad.

Nothing to re-run after an edit: commit, merge, and apply on the laptop
([hosts/think/README.md](../README.md), "Applying changes").

## Manual operations

```bash
# run a backup right now
sudo systemctl start restic-backups-think.service
sudo journalctl -u restic-backups-think.service -f

# the timers
systemctl list-timers 'restic-*'
```

Ad-hoc restic against the same repo is available directly as `crussell` via
bubblebox (`hosts/think/bubblebox/files/.config/bubblebox/entrypoints/restic.toml`
injects `restic-s3-credentials` via `secret_env` and binds
`restic-password-think` read-only from `$XDG_RUNTIME_DIR/bubblebox/secrets/`):

```bash
restic snapshots
restic ls latest
restic stats --mode raw-data
```

If you prefer to run the system unit's root-only binary and `/var/cache/restic-backups-think`
cache directly:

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
  [hosts/think/README.md](../README.md), "Disk layout".
