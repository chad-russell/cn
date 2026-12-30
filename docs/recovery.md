# Recover the homelab

**Start here if you have a local copy of `cn` and no working dashboard.**
Use a trusted laptop and a shell. The first checks work without Forgejo, CI or an agent.
Record the time of failure, the last known good change and what still works. Keep
logs private. Pause merges and deployment retries while investigating.

| Symptom | First step |
| --- | --- |
| Several home machines disappeared together | Check power, router and switch locally. [Reach the hosts](#reach-the-hosts) from the same LAN. |
| Internal sites fail together | Check `bees` and its Caddy. Public sites use a separate Caddy on `gateway`. |
| A single site fails or returns 502 | Look up its backend in the [service map](service-map.md) and [test each hop](#test-each-hop). |
| Files vanished or an app looks newly installed | Stop writes. [Check mounts](#check-storage-first) before importing, syncing or restoring anything. |
| Trouble began after a switch | [Check the generation and roll back](change-workflow.md#rollback) if compatible with the data. |
| Git, CI or an entire machine is gone | [Recover the dependencies](#recover-the-dependencies), then [stage the data](#restore-into-a-private-directory). |

## Reach the hosts

Use the first address over Nebula, the second if the overlay fails. `bee` and
`bees` are separate machines. Use port 22 for administration; gateway port 2222
is Forgejo's Git server. Run `ssh -o IdentitiesOnly=yes crussell@10.10.0.6`
for example, adding `-i` with the correct key path if needed.

| Runbook | SSH over Nebula | Fallback | What depends on it |
| --- | --- | --- | --- |
| [nas](../hosts/nas/README.md) | `crussell@10.10.0.3` | `192.168.20.31` | NFS photos, media and local backups |
| [bees](../hosts/bees/README.md) | `crussell@10.10.0.6` | `192.168.20.41` | Production apps, internal HTTPS, deployment runner, local caches |
| [bee](../hosts/bee/README.md) | `crussell@10.10.0.12` | `192.168.20.105` | Local lighthouse, Hermes and user containers |
| [gateway](../hosts/gateway/README.md) | `root@10.10.0.2` | `178.156.171.212` (public) or Hetzner console | Public HTTPS, remote lighthouse/relay and Forgejo |

If LAN works and Nebula fails, inspect `systemctl status nebula@homelab` and
[the overlay runbook](../nebula/README.md). Keep a working session and confirm
a second path or console before changing networking, SSH, Nebula or gateway
Caddy. Verify changed SSH fingerprints from the console. If you plan to leave
`nas` or `bees` powered off, pause `wol-watch.timer` on `bee` first and resume
it afterwards; it wakes both machines automatically.

## Test each hop

On the affected NixOS host (omit `sudo` as root):

```bash
cat /proc/sys/kernel/hostname
readlink -f /run/current-system
systemctl --failed --no-pager
df -h / /var
sudo journalctl -b -p err --no-pager -n 50
```

For a user service, also run `systemctl --user --failed` as `crussell`.
After an unexpected reboot inspect `sudo journalctl -b -1 -e`. On `bees`,
check `journalctl -u e610-link-watchdog` for a link failure or automatic reboot.

Example for photos: run the first request on `bees`, the second on `gateway`,
and the last on the client. A healthy Immich responds with `pong` in JSON.

```bash
curl -fsS --max-time 10 http://127.0.0.1:2283/api/server/ping
curl -fsS --max-time 10 http://10.10.0.6:2283/api/server/ping
curl -fsS --max-time 10 https://photos.crussell.io/api/server/ping
```

If local fails, check storage and `sudo journalctl -b -u immich-server -n 80`.
If only the second fails, inspect the overlay, listening address and firewall.
If both backends work, check public DNS, TLS and `journalctl -u caddy` on the
gateway. For an internal name, run the proxy-side checks on `bees` instead.

## Check storage first

On `nas`, verify that `/pool/photos`, `/pool/media` and `/pool/backups` are
the expected Btrfs subvolumes (`findmnt -M /pool/photos` etc.). Check
`sudo btrfs device stats /pool/photos` and `systemctl status nfs-server`.
If devices are missing or errors are increasing, preserve the disks and get
storage help before attempting repairs. **The NAS install configuration includes
the data pool. Do not run the install app to repair a failed OS disk.**

On `bees`, trigger each automount and check the actual NFS source. On `bee`
only check `/mnt/backups`. An `autofs` entry alone is insufficient.

```bash
for share in photos media backups; do
  timeout 10 ls -A "/mnt/$share/" >/dev/null || break
  findmnt -M "/mnt/$share" -t nfs,nfs4 -o SOURCE,TARGET,FSTYPE || break
done
```

Expect `192.168.20.31:/pool/` followed by the share name. If the source is
wrong or a command fails, keep writers stopped. For accidental deletions on
a healthy pool, inspect [NAS snapshots](../hosts/nas/README.md#inspecting-snapshots)
and copy the file to a separate location first.

## Recover the dependencies

1. **Regain independent access.** Use LAN or the provider console. If an old
   NixOS generation still boots, try that before reinstalling. Keep a copy of
   working state and keys. Avoid garbage collection, pruning and disk formatting.
2. **Find a trusted `cn` revision.** Check `git status -sb` and `git log -1`
   in a surviving clone. The GitHub push mirror is `chad-russell/cn`; verify
   its revision against a known good commit. A clone contains encrypted secrets
   and configuration. A cold build may still need the private `preview` input
   or Bubblebox release from Forgejo. Preserve surviving Nix stores.
3. **Restore the services you need first.** For remote access or private build
   inputs, recover `gateway` and [Forgejo](forgejo-backup/README.md). The dump
   can come from `bees` or its S3 repository even if the NAS is gone. For local
   data recovery, bring up the NAS before its clients, or stage from S3. Restore
   `bees` for apps, caches and deployment, then `bee` for user services. Keep
   automatic jobs and clients away from empty replacement databases.
4. **If replacing a NixOS host**, check disk IDs against the disk configuration
   and keep console access. A new SSH host key cannot decrypt the old ciphertext.
   Follow [host rekeying](../secrets/README.md#reinstalling-a-host) for both
   agenix and Nebula. Have the replacement public key and re-encrypted secrets
   ready before relying on the first activation or remote login. Never boot
   two machines with the same overlay identity. Follow the separate
   [think reinstall](../hosts/think/README.md#reinstall) or [HAOS procedure](../hosts/homeassistant/README.md)
   for those devices.

## What can be restored

| Source | Recovery material | Important limits |
| --- | --- | --- |
| [bees](../hosts/bees/backup.nix) | NAS + S3: selected app state, volumes, Forgejo ZIPs, `/mnt/photos` including DB dumps | Recover Immich and Kaneo from logical SQL dumps. Live PostgreSQL data is excluded. Thumbnails and encoded video can be regenerated. |
| [bee](../hosts/bee/backup.nix) | NAS + S3: Hermes state, brain, artifacts, selected app directories and rootless volumes | Hermes checkpoints and container image layers are excluded. Check [agent paths](../modules/agent-backups.nix) for both servers. |
| [think](../hosts/think/backup/README.md) | S3: `/home/crussell` with [exclusions](../hosts/think/backup/excludes) | System state such as host keys and Wi-Fi profiles needs separate recovery. |
| [nas](../hosts/nas/README.md) | Local snapshots of media, photos and backups | RAID and snapshots share the pool. This repo declares no off-site copy of the full media or surveillance shares. |
| [gateway](forgejo-backup/README.md) | Forgejo dumps pulled to `/var/lib/forgejo-dumps` on `bees` | Check the ZIP date inside the snapshot. Other VPS state needs separate review. |
| [Home Assistant](../hosts/homeassistant/README.md) | HAOS backups managed separately | Confirm where the backup and its encryption key are held. |

[Restic policy](../modules/restic-backup.nix): daily backups, 30 daily copies
plus 12 monthly on S3, weekly checks sampling 5% of data. Actual coverage depends
on successful runs and mounted paths. A recent snapshot can contain an old dump.

## Restore into a private directory

On the **source host** (`bee`, `bees` or `think`), the installed wrapper selects
the local host's repository and credentials. The example recovers one Forgejo ZIP
on `bees`. For NAS use `restic-homelab-nas` after checking the mount. For a lost
host use [independent access](#when-the-source-host-is-gone) first.

```bash
# In a root shell on bees, using Bash. Stop on any error.
set -euo pipefail
umask 077
repo=/run/current-system/sw/bin/restic-homelab-s3
"$repo" snapshots --latest 5
read -rp 'Snapshot ID from before the incident: ' snap
"$repo" ls "$snap" /var/lib/forgejo-dumps
read -rp 'Exact ZIP path shown above, starting with /: ' file
[[ $file =~ ^/var/lib/forgejo-dumps/forgejo-dump-[0-9]+\.zip$ ]] || exit 1
df -h /var/tmp
stage=$(mktemp -d /var/tmp/cn-restore.XXXXXXXX)
printf 'Private staging directory: %s\n' "$stage"
"$repo" restore "$snap" --target "$stage" --include "$file" --dry-run -vv
read -rp 'Only the expected file and enough free space? Type yes: ' answer
[[ $answer == yes ]] || exit 1
"$repo" restore "$snap" --target "$stage" --include "$file" --verify
test -s "$stage$file"
```

For another app, change the listing, selection and validation to match the
inventory above. Include the whole SQLite database directory so `-wal` and
`-shm` come from the same snapshot. Never restore directly over `/`. Keep
staged data private, verify ownership and contents, and preserve the old state
before stopping writers and switching over. See [Forgejo](forgejo-backup/README.md),
[Immich](immich/README.md) and [Kaneo](kaneo/README.md#backups) for application steps.

### When the source host is gone

On a trusted Linux recovery machine with `age`, `restic`, Bash, a verified
checkout and the offline admin age identity, open a **fresh shell** at the repo
root. The example uses the `bees` S3 repository. Use the same host name in both
the password filename and repository URL. Keep tracing off and use a private
RAM-backed directory; the restore itself may need a large encrypted disk.

```bash
set -euo pipefail
umask 077
host=bees
identity="$HOME/.config/age/key.txt"
keys=$(mktemp -d /dev/shm/cn-keys.XXXXXXXX)
trap 'rm -f "$keys/password" "$keys/aws"; rmdir "$keys"' EXIT
age -d -i "$identity" -o "$keys/password" "./secrets/restic-password-$host.age"
age -d -i "$identity" -o "$keys/aws" secrets/restic-s3-credentials.age
# Only source the trusted, verified credential file; it runs as shell code.
set -a
source "$keys/aws"
set +a
export RESTIC_PASSWORD_FILE="$keys/password"
export RESTIC_REPOSITORY="s3:https://s3.us-east-2.amazonaws.com/crussell-restic-backups/$host"
repo=$(command -v restic)
"$repo" snapshots --no-cache --latest 5
```

Continue in that shell at the snapshot ID prompt above. Choose an appropriate
staging volume. Exit the shell after recovery to clear the environment and
remove temporary credentials. If the list is empty or authentication fails,
check the repository, host name and key version. **Never initialize a replacement
repository at that path during recovery.**

## Before returning to service

- Check real data: open an original photo, a known document or a recent Git
  commit. Confirm login and both local and proxied access. Save the snapshot ID,
  dump timestamp and any known gap. Retain the previous copy until verified.
- Recheck failed units, mounts and `systemctl list-timers 'restic-*'`. Resume
  paused jobs and confirm the next backup includes the recovered paths. Reconcile
  any temporary configuration with `main` before allowing unattended deployments.
- Remove sensitive staging copies after verification. Keep a brief incident
  record outside the failed system, without secrets or raw logs.

## Prepare while healthy

Keep an encrypted, independently accessible recovery kit. Record its location
and authorized contacts outside Git. Test access from a second trusted device.

- [ ] Current clone or Git bundle, these docs, a known good commit ID, NixOS
  rescue media, `age`, `restic` and local network access instructions.
- [ ] Admin age identity and SSH login key, their passphrases, verified host
  fingerprints, disk unlock material and console access. A copy inside the
  backup it unlocks cannot bootstrap recovery.
- [ ] Password manager emergency access and MFA recovery for Hetzner, AWS/S3,
  DNS, GitHub and Forgejo. Confirm HAOS backup location and recovery key.
- [ ] Periodically restore a small file to scratch, open it and record the date.
  Repeat after credential rotation. On a backed-up host with `restic` and Python
  3.11+ available to root, `sudo ./scripts/verify-restic-restore.sh --repo s3`
  also tests SQLite recovery. Allow space for all candidate databases; test
  PostgreSQL dumps and Forgejo separately.
