---
name: outage-triage
description: The diagnostic ladder for homelab outages — all *.internal.crussell.io down, multi-host failures, power cuts, 502s with healthy backends — plus restic backup audit discipline. Use when something internal (or a whole service family) is unreachable, after a power cut, or when a 502 appears.
---

# Outage triage — when *.internal is down

**All \*.internal.crussell.io down at once → suspect bees.** The Route53
wildcard fronts bees Caddy (10.10.0.6); DNS keeps resolving while bees
is dead — a resolving name proves nothing. Ladder, from bee: `getent
hosts <name>` → `curl -sk -o /dev/null -w '%{http_code}' --max-time 10
https://<name>/` (000 + timeout = host/network down; any HTTP code =
Caddy answering, so route/backend) → curl a backend direct → ping bees
on BOTH IPs (Nebula 10.10.0.6, LAN 192.168.20.41) → `ip neigh show
192.168.20.41` (INCOMPLETE = no ARP reply) → ssh nas (10.10.0.3, same
L2) as a second vantage point.

**ARP-dead from two vantages = physical power-cycle required** — but not
necessarily hung. Confirmed root cause (Aug 2026): Intel E610 NIC
firmware recovery under load — host stays up, network-dead (`Lost
carrier` in `journalctl -b -1`); coincident GPU load is the bug's
documented trigger, so demand kernel-log evidence before blaming the
GPU. Both E610 ports share the chip — the spare is NOT a fallback.
Root-cause fix flashed 2026-08-21 (both ports NVM 1.61); watchdog kept
as insurance: check `journalctl -u e610-link-watchdog` on bees FIRST —
the host may have already self-rebooted (2-min probes; 5 fails → link
bounce, 10 → one reboot per episode). Evidence survives waiting
(persistent journald; btrfs tolerates hard cuts) — run a bounded
ping-loop watcher meanwhile.

**Multi-host outages = shared power.** 2+ always-on hosts dying in one
window → suspect power strip/UPS/circuit FIRST; timestamp the deaths
from bee's kernel journal (`journalctl -k --since -12h | grep 'nfs:
server … not responding'`). Survivors run degraded-but-fine; there is
no remote power path for this class — say so with evidence.

**Power-cut recovery** (validated 2026-09-08, bees+nas ~5h): confirm the
class (journals just STOP; journald "corrupted or uncleanly shut down";
`last -x` shows `crash`), then per host `systemctl --failed` (system +
user), `btrfs device stats` (eyeball it — `grep -v ': 0$'` false-
positives on header lines), root scrubs, NAS SMART; containers return
ASYNC, recheck after ~5 min. **Postgres: don't trust a green service** —
`REINDEX DATABASE <db>;` per DB; clean ctid scan but failing REINDEX =
orphaned toast pointer → `VACUUM (FULL, ANALYZE) <table>;` then REINDEX;
after glibc bumps `ALTER DATABASE <db> REFRESH COLLATION VERSION;`. All
hosts share ONE circuit; bee + HAOS auto-recover (BIOS auto-power-on),
bees + nas need hands-on BIOS flips; WoL watchers (`modules/
wol-enable.nix`, `hosts/bee/wol-watch.nix`) wake a deliberately-off
host ~6 min later — stop `wol-watch.timer` first.

**`state: unknown` is ALWAYS a probe failure** (the SSH command itself
failed — e.g. 2026-09-08's sshd MaxStartups storm from deploy
machinery), never evidence about the unit. The live script retries once,
downgrades double failures to 🟡, skips UNREACHABLE-flagged hosts.
Lone-unknown ladder: unit actually active → `journalctl -b 0 | grep
"drop connection"` → concurrent deploys in the window.

**"502 but the backend is up"** (published container ports dark
cross-host; host-networked services and local curls fine): cause
`net.ipv4.ip_forward=0` — nixpkgs stopped setting it and NixOS re-applies
0 on EVERY switch. Fix = the declared sysctl `boot.kernel.sysctl.
"net.ipv4.conf.all.forwarding" = true` on every podman host, never a
runtime `sysctl -w`. Post-fleet-deploy 502 → check forwarding on the
backend host before blaming the service.

## Restic audits — verify contents, not exit codes

A "successful" job can back up a STALE file forever. Architecture
(`modules/restic-backup.nix` + per-host `hosts/<h>/backup.nix`): two
repos daily (NAS `/mnt/backups/<host>` keep-30; S3 keep-30 +
keep-monthly-12), weekly `restic check --read-data-subset=5%`, failure →
Discord `#infra`; bees has a freshness watchdog (S3 snapshot >36h → alert). The
restic binary is not on the SSH-shell PATH — take it from the unit's
`ExecStart` (`systemctl show restic-backups-homelab-s3.service -p
ExecStart`); the include list is readable from `ExecStartPre`
(`*-staticPaths`); `--one-file-system` is on — check `findmnt <path>` or
a separate mount snapshots an empty dir. Confirm a path landed: `restic
-r <repo> snapshots --latest 1 --json` then `restic ls latest /path`.
**Immich DB: the NixOS pg_dump job, NOT Immich's built-in** (built-in
silently died twice while restic kept "succeeding"); originals live in
`/mnt/photos/upload` — an empty `library/` is normal, not breakage.

## Pitfalls that generalize

"Corrupted migrations: previously executed migration X is missing" =
accidental version downgrade, not corruption — restore the newer
version, never edit the DB. Check for unmerged worker branches before
deploying any host from main (worker-only topology changes are silently
reverted). Time-correlate failures against generation activations
(journalctl onset, `ls -lt /nix/var/nix/profiles/system-*-link`, `nix
store diff-closures`); rollback = set the profile to the old gen, then
run its `switch-to-configuration switch`. A `nixos-version` snapshot
date equal to the release's EOL date = final snapshot of a dead release
— fresh flake.lock aux inputs do NOT unfreeze an EOL nixpkgs pin; order
fleet upgrades gateway → nas → bees → bee LAST (a bee switch kills the
agent's own session). `bc` is not installed; a failed one-shot pages
every tick until `systemctl reset-failed <unit>`; parsing
`systemctl list-units` needs `--plain --no-legend --no-pager`;
`systemctl cat` shows the unit, not the ExecStart script — read the
store path. smartctl on NAS needs sudo; thinkpad is never an alert
target. Root ops from agent shells: the `homelab-ops` skill's privilege
paths.

Watchdog mechanics: the `homelab-health-monitoring` skill.
