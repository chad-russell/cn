# backup/ — restic excludes for think

This directory holds one live file: `excludes`, the list of what think's
restic backup skips. The backup itself is NixOS config,
[`services.homelab-backup`](../backup.nix) via the [shared module](../../../modules/restic-backup.nix).

## What runs

S3-only restic backup of `/home/crussell`: a daily backup plus forget/prune
(`--keep-daily 30 --keep-monthly 12`), and a weekly integrity check that
reads 5% of the repo. Failures notify Discord `#infra`.

- Units: `restic-backups-homelab-s3.service` / `.timer`,
  `restic-checks-homelab-s3.service` / `.timer`.
- Repository: `s3:https://s3.us-east-2.amazonaws.com/crussell-restic-backups/think`
  (built from bucket, region and host name in the shared module).
- Credentials: agenix, `secrets/restic-password-think.age` and
  `secrets/restic-s3-credentials.age`, decrypted to `/run/agenix/`.
- System identity: `/etc/ssh/ssh_host_ed25519_key`. User Bubblebox secrets
  use `~/.config/age/key.txt`, the admin age key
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
sudo systemctl start restic-backups-homelab-s3.service
sudo journalctl -u restic-backups-homelab-s3.service -n 50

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

The NixOS wrapper selects the same repository and credentials as the system unit:

```bash
sudo /run/current-system/sw/bin/restic-homelab-s3 snapshots --latest 5
```

For a restore, [stage a copy](../../../docs/recovery.md#restore-into-a-private-directory)
of the needed paths under `/home/crussell`. For a lost laptop, use the
[independent recovery procedure](../../../docs/recovery.md#when-the-source-host-is-gone)
with `host=think`. See [reinstall](../README.md#reinstall) for SSH host keys,
Nebula rekeying, Wi-Fi and Bluetooth state.
