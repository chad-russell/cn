#!/usr/bin/env bash
# Homelab Health Check — runs every 30 min via Hermes cron (no_agent=True)
# Output is EMPTY when everything is healthy (silent watchdog pattern).
# When issues are found, output is the Telegram alert message.
# Exit non-zero only on script failure, not on finding issues.

set -euo pipefail

# Cron runs with a minimal PATH — restore the NixOS system paths so awk, ssh,
# curl, etc. are all resolvable. Without this, awk fails with "command not found".
export PATH="/run/current-system/sw/bin:/run/wrappers/bin:/nix/var/nix/profiles/default/bin:$PATH"

# ── Config ──────────────────────────────────────────────────────────────────
SSH_OPTS="-o ConnectTimeout=5 -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o IdentitiesOnly=yes"
DISK_WARN=80    # percent — warn threshold
DISK_CRIT=90    # percent — critical threshold
MEM_WARN=10     # percent available below which we warn
LOAD_MULT=2     # warn if load avg > cores × LOAD_MULT

ALERTS=()

alert() {
  ALERTS+=("$1")
}

# ── Helpers ─────────────────────────────────────────────────────────────────
ssh_check() {
  local host="$1" cmd="$2"
  timeout 15 ssh $SSH_OPTS "crussell@${host}" "$cmd" 2>/dev/null
}

ssh_reachable() {
  local host="$1"
  timeout 8 ssh $SSH_OPTS "crussell@${host}" 'true' 2>/dev/null
}

# ── Host definitions ────────────────────────────────────────────────────────
# Format: "ip|name|critical_services(comma-sep)"
HOSTS=(
  "10.10.0.6|bees|caddy immich-server postgresql jellyfin nebula@homelab beszel"
  "10.10.0.12|bee|hermes-agent hermes-serve nebula@homelab nebula@lighthouse"
  "10.10.0.3|nas|nebula@homelab smartd"
  "10.10.0.2|gateway|caddy nebula@homelab"
)

# ── Check 1: Host reachability over Nebula ──────────────────────────────────
declare -A REACHABLE
for entry in "${HOSTS[@]}"; do
  IFS='|' read -r ip name services <<< "$entry"
  if ssh_reachable "$ip"; then
    REACHABLE["$name"]=1
  else
    alert "🔴 **UNREACHABLE**: \`$name\` ($ip) — not responding over Nebula SSH"
  fi
done

# ── Check 2: Failed systemd units ───────────────────────────────────────────
for entry in "${HOSTS[@]}"; do
  IFS='|' read -r ip name services <<< "$entry"
  [[ -n "${REACHABLE[$name]:-}" ]] || continue
  failed=$(ssh_check "$ip" 'systemctl list-units --type=service --state=failed --plain --no-pager --no-legend 2>/dev/null | grep -v "^$"' || true)
  if [[ -n "$failed" ]]; then
    # Format failed units nicely
    failed_names=$(echo "$failed" | awk '{print "  • " $1}' | head -10)
    alert "🔴 **Failed units on \`$name\`**:\n$failed_names"
  fi
done

# ── Check 3: Critical services running ──────────────────────────────────────
# A probe returning nothing usually means the SSH command itself failed (timed
# out against a loaded host, connection churn) — NOT that the unit is down.
# Retry once; only report "unknown" if BOTH attempts fail, and label it as a
# probe failure, not a service-down (2026-09-08 false positive: nas under
# deploy-storm load, nebula@homelab reported "down" while active all along).
for entry in "${HOSTS[@]}"; do
  IFS='|' read -r ip name services <<< "$entry"
  [[ -n "${REACHABLE[$name]:-}" ]] || continue
  for svc in $services; do
    state=$(ssh_check "$ip" "systemctl is-active '$svc' 2>/dev/null" || echo "unknown")
    if [[ "$state" == "unknown" ]]; then
      sleep 2
      state=$(ssh_check "$ip" "systemctl is-active '$svc' 2>/dev/null" || echo "unknown")
    fi
    if [[ -z "$state" || "$state" == "unknown" ]]; then
      alert "🟡 **Probe failed**: \`$svc\` on \`$name\` — state undetermined (SSH probe failed twice; host under load?)"
    elif [[ "$state" != "active" ]]; then
      alert "🔴 **Service down**: \`$svc\` on \`$name\` (state: $state)"
    fi
  done
done

# ── Check 4: Disk space on all hosts ────────────────────────────────────────
for entry in "${HOSTS[@]}"; do
  IFS='|' read -r ip name services <<< "$entry"
  disk_output=$(ssh_check "$ip" "df -h --output=target,pcent,size,used,avail -x tmpfs -x devtmpfs -x efivarfs 2>/dev/null" || true)
  if [[ -n "$disk_output" ]]; then
    while IFS= read -r line; do
      [[ "$line" == "" ]] && continue
      mountpoint=$(echo "$line" | awk '{print $1}')
      pct_raw=$(echo "$line" | awk '{print $2}' | tr -d '%')
      if [[ "$pct_raw" =~ ^[0-9]+$ ]]; then
        if (( pct_raw >= DISK_CRIT )); then
          avail=$(echo "$line" | awk '{print $5}')
          alert "🔴 **Disk CRITICAL**: \`$name\` \`$mountpoint\` at ${pct_raw}% (${avail} free)"
        elif (( pct_raw >= DISK_WARN )); then
          avail=$(echo "$line" | awk '{print $5}')
          alert "🟡 **Disk warning**: \`$name\` \`$mountpoint\` at ${pct_raw}% (${avail} free)"
        fi
      fi
    done <<< "$disk_output"
  fi
done

# ── Check 5: NAS-specific (SMART + btrfs) ───────────────────────────────────
if ssh_reachable "10.10.0.3"; then
  # SMART health for all disks
  for disk in sda sdb sdc sdd; do
    smart_result=$(ssh_check "10.10.0.3" "sudo smartctl -H /dev/$disk 2>/dev/null | grep -i 'result' | head -1" || true)
    if [[ -n "$smart_result" ]] && ! echo "$smart_result" | grep -qi "PASSED"; then
      alert "🔴 **SMART failure**: NAS \`/dev/$disk\` — $smart_result"
    fi
  done

  # btrfs device error stats
  for subvol in /pool/media /pool/backups /pool/photos; do
    btrfs_errors=$(ssh_check "10.10.0.3" "sudo btrfs device stats '$subvol' 2>/dev/null | grep -v '0$' | head -5" || true)
    if [[ -n "$btrfs_errors" ]]; then
      err_lines=$(echo "$btrfs_errors" | sed 's/^/  • /')
      alert "🔴 **btrfs errors** on NAS \`$subvol\`:\n$err_lines"
    fi
  done
fi

# ── Check 6: Gateway fail2ban ───────────────────────────────────────────────
if ssh_reachable "10.10.0.2"; then
  f2b_state=$(ssh_check "10.10.0.2" "systemctl is-active fail2ban 2>/dev/null" || echo "unknown")
  if [[ "$f2b_state" != "active" ]]; then
    alert "🟡 **fail2ban inactive** on gateway (public-facing host!)"
  fi
fi

# ── Check 7: Caddy cert expiry (gateway) ────────────────────────────────────
if ssh_reachable "10.10.0.2"; then
  cert_info=$(ssh_check "10.10.0.2" "caddy list-modules 2>/dev/null | head -1" || true)
  # Check if Caddy can reach ACME (proxy for cert health)
  caddy_state=$(ssh_check "10.10.0.2" "systemctl is-active caddy 2>/dev/null" || echo "unknown")
  # We already check caddy in critical services; this is for cert-specific issues
  caddy_errors=$(ssh_check "10.10.0.2" "journalctl -u caddy --since '2 hours ago' --no-pager 2>/dev/null | grep -iE 'error.*certificate|failed.*tls|expired' | tail -3" || true)
  if [[ -n "$caddy_errors" ]]; then
    alert "🟡 **Caddy TLS issue** on gateway:\n$(echo "$caddy_errors" | sed 's/^/  • /')"
  fi
fi

# ── Check 8: Bees memory pressure ───────────────────────────────────────────
if ssh_reachable "10.10.0.6"; then
  mem_avail_pct=$(ssh_check "10.10.0.6" "free -h | awk '/Mem/ {print \$7}'" || true)
  mem_total=$(ssh_check "10.10.0.6" "free -h | awk '/Mem/ {print \$2}'" || true)
  # Use numeric check via /proc/meminfo for accuracy
  mem_info=$(ssh_check "10.10.0.6" "awk '/MemAvailable/ {printf \"%d\", \$2/1024/1024}' /proc/meminfo && echo 'G avail of' && awk '/MemTotal/ {printf \"%d\", \$2/1024/1024}' /proc/meminfo && echo 'G total'" || true)
  mem_avail_gb=$(ssh_check "10.10.0.6" "awk '/MemAvailable/ {printf \"%.1f\", \$2/1048576}' /proc/meminfo" || echo "0")
  if (( $(awk "BEGIN{print ($mem_avail_gb < $MEM_WARN)}" || echo 0) )); then
    alert "🟡 **Low memory** on bees: ${mem_avail_gb}G available"
  fi
fi

# ── Check 9: Bees load average ──────────────────────────────────────────────
if ssh_reachable "10.10.0.6"; then
  cores=$(ssh_check "10.10.0.6" "nproc" || echo "1")
  load5=$(ssh_check "10.10.0.6" "awk '{print \$2}' /proc/loadavg" || echo "0")
  threshold=$(( cores * LOAD_MULT ))
  if (( $(awk "BEGIN{print ($load5 > $threshold)}" || echo 0) )); then
    alert "🟡 **High load** on bees: ${load5} (${cores} cores, threshold ${threshold})"
  fi
fi

# ── Check 10: Hermes health (bee, local) ────────────────────────────────────
if ! systemctl is-active --quiet hermes-agent.service 2>/dev/null; then
  alert "🔴 **Hermes Agent Gateway** is DOWN on bee"
fi
if ! systemctl is-active --quiet hermes-serve.service 2>/dev/null; then
  alert "🟡 **Hermes Serve** is DOWN on bee"
fi

# ── Check 11: Public URL health (from bee, via internet) ────────────────────
# Verifies that public services are actually serving, not just that the
# backend process is up. Catches Caddy/TLS/Nebula tunnel issues that a
# local process check would miss.
PUBLIC_URLS=(
  "https://homeassistant.crussell.io|Home Assistant"
  "https://jellyfin.crussell.io|Jellyfin"
  "https://photos.crussell.io|Immich Photos"
)
for entry in "${PUBLIC_URLS[@]}"; do
  IFS='|' read -r url label <<< "$entry"
  http_code=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 8 --max-time 15 -L "$url" 2>/dev/null || echo "000")
  # 200-399 = OK (including redirects), 401/403 = OK (auth wall), anything else = alert
  if [[ "$http_code" == "000" ]]; then
    alert "🔴 **$label** unreachable: $url (connection failed)"
  elif [[ ! "$http_code" =~ ^[234] ]]; then
    alert "🟡 **$label** returning HTTP $http_code: $url"
  fi
done

# ── Check 12: Thinkpad reachability ─────────────────────────────────────────
# Thinkpad is a laptop — may be asleep. Don't alert, just skip.
# (Intentionally no check here — kept as comment for clarity.)

# ── Output ──────────────────────────────────────────────────────────────────
if [[ ${#ALERTS[@]} -gt 0 ]]; then
  echo "🚨 **Homelab Health Check** — $(date '+%b %d %H:%M')"
  echo ""
  for a in "${ALERTS[@]}"; do
    echo -e "$a"
    echo ""
  done
  echo "_$(date '+%Y-%m-%d %H:%M:%S %Z') · ${#ALERTS[@]} issue(s)_"
  # Exit 0 so no_agent delivers the output; non-empty stdout = message sent
fi

exit 0
