---
name: homelab-health-monitoring
description: How the household health watchdog works — silent-when-healthy SSH checks every 30 minutes, alert classes, and how to add checks or test-run the script. Use when asked whether something is down, how monitoring/alerting works, or when adding a health check.
---

# Homelab health monitoring (the watchdog)

Silent script cron: pure bash SSHes into hosts, runs deterministic
checks, outputs NOTHING when healthy — output IS the alert. Critical
(🔴): reachability, failed units, critical services down, disk >90%,
SMART, btrfs errors, public URLs unreachable. Warning (🟡): disk >80%,
fail2ban inactive, Caddy TLS errors, low memory, high load, non-2xx/3xx
public URLs. Public-URL checks curl the real internet path from bee
(DNS → gateway Caddy → TLS → Nebula → backend) — currently
homeassistant/jellyfin/photos.crussell.io; 200–399 and 401/403 (auth
wall) stay silent.

Scheduling TODAY (verified 2026-09-15) is a hermes cron ("Homelab Health
Check", `*/30 * * * *`, `no_agent: true`; live script
`/var/lib/hermes/.hermes/scripts/homelab-health-check.sh`); snapshot
vendored beside this SKILL.md (`homelab-health-check.sh`) — update it
when the live script changes. Test-run `bash <snapshot>` (empty output =
healthy); `env -i HOME=/var/lib/hermes bash <script>` reproduces the
scheduler's minimal environment. Hermes decommissioning kills this
scheduling: landing spot is a nix systemd timer in cn `hosts/bee/`
(script vendored in-repo), delivery via Discord `#infra` webhook (`/run/agenix/discord-infra-webhook`) or an agenix
Telegram bot token — DECISION PENDING (Chad).

New checks: ssh to the host (`ssh_check`/`ssh_reachable`) → a command
that outputs only on problem → `alert "emoji **Issue**: description"`.
Monitoring ssh always uses `StrictHostKeyChecking=accept-new` (rebuilds
rotate host keys); schedulers (cron AND timers) run minimal PATHs, so
the script exports the NixOS system PATH up front or everything exits
127.

Outage runbooks (outages, power cuts, restic audits, pitfalls): the
`outage-triage` skill.

## Verify

```bash
bash <path-to-this-skill>/homelab-health-check.sh
# expect: NO output (healthy) or Telegram-formatted alert lines; read-only checks
```
