#!/usr/bin/env bash
# logs-query.sh — query the homelab central log store (OpenObserve).
#
# Usage:
#   logs-query.sh 'SELECT ...' [minutes]      # minutes = time window, default 30
#   logs-query.sh --raw 'SELECT ...' 60       # print raw JSON response
#
# SQL runs against stream "default" (org "default"). Time window is always
# applied — _timestamp is epoch MICROseconds and must be bounded or queries
# scan everything. Fields: _timestamp, host, unit, container, level, message.
#
# Auth: OpenObserve root creds from agenix openobserve-env.age. Read from
# the local /run/agenix (every NixOS host has it for the vector shipper;
# root-readable, fetched via sudo), falling back to bees over SSH.
set -euo pipefail

raw=0
if [ "${1:-}" = "--raw" ]; then raw=1; shift; fi
SQL="${1:?usage: logs-query.sh [--raw] 'SELECT …' [minutes]}"
MINS="${2:-30}"

# --- creds (never echoed) ---
get_creds() {
  if [ -f /run/agenix/openobserve-env ] && sudo -n grep -q '^ZO_ROOT_USER_EMAIL=' /run/agenix/openobserve-env 2>/dev/null; then
    sudo -n grep -E '^ZO_ROOT_USER_(EMAIL|PASSWORD)=' /run/agenix/openobserve-env
  else
    ssh -o IdentitiesOnly=yes -o ConnectTimeout=8 crussell@10.10.0.6 \
      '/run/wrappers/bin/sudo grep -E "^ZO_ROOT_USER_(EMAIL|PASSWORD)=" /run/agenix/openobserve-env'
  fi
}
creds=$(get_creds)
U=$(echo "$creds" | grep '^ZO_ROOT_USER_EMAIL=' | cut -d= -f2-)
P=$(echo "$creds" | grep '^ZO_ROOT_USER_PASSWORD=' | cut -d= -f2-)
[ -n "$U" ] && [ -n "$P" ] || { echo "could not read openobserve creds" >&2; exit 1; }

# --- window (epoch microseconds) ---
now_us=$(( $(date +%s) * 1000000 ))
ago_us=$(( now_us - MINS * 60 * 1000000 ))

body=$(jq -n --arg sql "$SQL" --argjson st "$ago_us" --argjson et "$now_us" \
  '{query: {sql: $sql, start_time: $st, end_time: $et, from: 0, size: 300}}')

resp=$(curl -s --max-time 20 -u "$U:$P" \
  -H 'Content-Type: application/json' \
  -d "$body" https://logs.internal.crussell.io/api/default/_search)

if [ "$raw" = "1" ]; then
  echo "$resp" | jq .
  exit 0
fi

# terse by default: one line per hit; "N hits" to stderr for scripting
echo "$resp" | jq -r '.hits[]? | "\(.host // "-") \(.unit // "-")\(.container // "" | if . != "" then " cnt=\(.)" else "" end) [\(.level // "?")] \(.message // "")"'
echo "$resp" | jq -r '"\(.hits | length) hits (window: '"$MINS"'m)"' >&2
