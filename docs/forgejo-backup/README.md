# Forgejo Backup & Restore Runbook (git.crussell.io)

The [2026-09-09 drill](#restore-drill-log-2026-09-09-executed) checked a dump
copy and SQL import. A complete replacement gateway still needs a rehearsal.

## Architecture

```
gateway (VPS)                      bees (restic-covered)         backups
┌─────────────────────────┐   rsync  ┌──────────────────────┐    ┌─────┐
│ forgejo-dump-bounded    │ ───────► │ /var/lib/forgejo-dumps│ ─► │ NAS │
│ 03:30 `forgejo dump`    │  04:45   │ (root-owned zips,     │    │ S3  │
│ → /var/lib/forgejo/     │  pull    │  restic allowlisted)  │    └─────┘
│   dump-temp/ (retain 3) │          │ restic-backups-homelab│
└─────────────────────────┘          │ -{nas,s3} daily       │
                                     └──────────────────────┘
```

- **Gateway never holds backup credentials** — it only creates dumps; bees
  pulls them (rsync over Nebula, ssh as crussell's key → root@10.10.0.2).
- Source modules: `hosts/gateway/forgejo-dump-bounded.nix` (dump side),
  `hosts/bees/forgejo-backup-pull.nix` (pull side), allowlist entry in
  `hosts/bees/backup.nix`.
- The NixOS forgejo module's built-in `dump.enable` timer is OFF (replaced —
  it has no retention control and would double-dump nightly).

## Contents of a dump zip

Expect `repos/` (bare repos), `data/` (attachments, avatars, Actions data),
`custom/` and `forgejo-db.sql`. Check each archive before using it. Treat the
ZIP, extracted files and database as sensitive. Never print config or SQL.

## Emergency restore (VPS lost / state corrupted)

First pause `forgejo-dump-pull.timer` on `bees` and check the matching
service has finished. The pull uses `rsync --delete`; an empty replacement
source can erase the local mirror. Preserve a separate copy of the surviving
ZIPs. Pick the newest known good archive in `/var/lib/forgejo-dumps/` on
`bees`, or [stage one from Restic](../recovery.md#restore-into-a-private-directory).

### Check a copy before cutover

Use a trusted archive and a private working directory outside the live tree.
Run in Bash with `unzip`, `sqlite3` and `git` installed. For an isolated drill,
stop here. Compare the commit and repository count to a known good reference.

```bash
set -euo pipefail
umask 077
read -rp 'Absolute path to trusted ZIP: ' dump
work=$(mktemp -d /var/tmp/forgejo-drill.XXXXXXXX)
printf 'Working directory: %s\n' "$work"
unzip -tq "$dump"
unzip -q "$dump" -d "$work/archive"
cd "$work/archive"
git --git-dir=repos/chad/cn.git log -1 --format='%H %ci' refs/heads/main
sqlite3 -batch -bail "$work/restored.db" < forgejo-db.sql
sqlite3 -batch -bail "$work/restored.db" 'PRAGMA integrity_check; SELECT count(*) FROM repository;'
for key in secret_key internal_token oauth2_jwt_secret; do
  test -s "custom/conf/$key" || { echo "Missing instance file: $key" >&2; exit 1; }
done
```

Require `ok`, a plausible count and all three original instance files.
NixOS regenerates `custom/conf/app.ini` at startup from settings and separate
credentials. If a file is missing, recover the original from the old gateway or
another protected copy before proceeding. New keys may break encrypted data or
authentication. Do not rely on an archived `app.ini` alone.

### Cut over on gateway

1. On a replacement, follow [host rekeying](../../secrets/README.md#reinstalling-a-host).
   Transfer only the verified recovery material securely. Use a compatible
   Forgejo version, keep clients and runners disconnected, pause
   `forgejo-dump-bounded.timer` and wait for any dump to finish. Stop
   `forgejo.service`. Preserve an independent copy of `/var/lib/forgejo`
   including its original keys, database and journals.
2. Move the old `repositories`, `data` and `custom` directories aside together.
   Keep the NixOS-managed parent and `conf` directory. Populate **fresh**
   directories under `/var/lib/forgejo` using this mapping:

   | Verified source | Destination |
   | --- | --- |
   | `archive/repos/` contents | `repositories/` |
   | `archive/custom/` contents, including original `conf/` credentials | `custom/` |
   | `archive/data/` contents except `forgejo.db` and its journals, WAL and SHM | `data/` |
   | `restored.db` from the SQL import | `data/forgejo.db` |

3. Ensure the restored directories and files belong to `forgejo:forgejo` and
   credential files are private. Start `forgejo.service` and inspect its journal
   for migration errors. Check `curl -fsS http://127.0.0.1:3000/api/v1/version`,
   then HTTPS, login with MFA, attachments and an authenticated read from a client:
   `git ls-remote ssh://git@git.crussell.io:2222/chad/cn.git refs/heads/main`.
   Verify any changed host fingerprint independently. Update the pinned gateway
   SSH key in `hosts/bees/forgejo-backup-pull.nix` if needed.
4. If checks fail, stop Forgejo and preserve the failed restore separately;
   return to the saved state as a unit if viable. On success, confirm a new
   bounded dump before resuming pulls, timers, runners and Git writes. Verify
   the next `bees` snapshot contains it. Remove sensitive working copies.

## Monitoring

- `forgejo-dump-bounded.service` / `forgejo-dump-pull.service` both have
  `onFailure → alert-failure@` (Discord `#infra`).
- `freshness-forgejo-dumps.timer` (daily, declared in
  `forgejo-backup-pull.nix`): newest `forgejo-dump-*.zip` on bees must be
  < 40h old → Discord `#infra` otherwise. This covers BOTH legs — a silently-dead
  gateway dump or a dead pull timer both leave stale zips on bees — so no
  gateway-side freshness check is needed (landed 2026-09-09; was the
  deliberate MVP follow-up noted here earlier).

## Restore drill log (2026-09-09, executed)

- Copy of `forgejo-dump-1788967921.zip` (27.9 MB) → `/var/tmp/forgejo-restore-drill/`
- `unzip -l`: 367 files — repos/chad/{cn.git,smoke.git}, data/, custom/, forgejo-db.sql (225 KB)
- `unzip` → bare repos readable: `git --git-dir repos/chad/cn.git log --oneline -3`
  showed the three same-day commits (d923083/901c5d4/5bdb2e6) — dump is current.
- `sqlite3 restore-test.db < forgejo-db.sql` → clean import, no errors:
  `repository` = 2 rows (cn, smoke), `user` = 1 row (chad).
- Drill dir cleaned up afterward.

## Design notes / gotchas learned

- forgejo 15.0.7 `dump` has **no `--output`** flag — it's `--file/-f` (bit me
  on first run; fixed in commit 901c5d4).
- `rsync -a` copies gateway's numeric forgejo uid/gid → maps to `prowlarr` on
  bees; pull uses `--no-owner --no-group` so dumps land root-owned (d923083).
- Timer schedule: gateway dumps 03:30, bees pulls 04:45 (+10m jitter);
  Restic runs `daily` with up to 1h jitter. The pull and backups run
  independently. Compare timestamps in the same time zone and check the actual
  ZIP in the snapshot before estimating data loss.
- root@bees has no ssh key; the pull unit uses `ssh -i
  /home/crussell/.ssh/id_ed25519` (already an authorized root key on
  gateway — same key deploys use). Gateway's host key is pinned in
  `programs.ssh.knownHosts` on bees (no TOFU).
