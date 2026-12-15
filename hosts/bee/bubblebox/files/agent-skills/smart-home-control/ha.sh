#!/run/current-system/sw/bin/bash
# ha.sh — Home Assistant REST API wrapper (vendored into the dsh
# smart-home-control skill from /var/lib/hermes/.hermes/scripts/ha.sh).
# ONLY CHANGE vs the hermes original: pp-read.sh is resolved relative to
# this script's own directory instead of the hard-coded hermes path.
# Token: Glen Proton Pass vault item "Home Assistant (copied)" (note field),
# fetched fresh per call via pp-read.sh (audited). No token on disk, in git,
# or in the gateway process env.
# Usage: ha.sh METHOD API_PATH [JSON_BODY]
#   ha.sh GET /api/config
#   ha.sh GET /api/states/light.0xa4c138ba6deb0ca2
#   ha.sh POST /api/services/light/turn_off '{"entity_id":"light.x"}'
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

METHOD="${1:?usage: ha.sh METHOD API_PATH [JSON_BODY]}"
API_PATH="${2:?missing API_PATH, e.g. /api/states}"
BODY="${3:-}"
HA_URL="${HA_URL:-http://10.10.0.51:8123}"

TOKEN="$(bash "$SCRIPT_DIR/pp-read.sh" \
  'pass://Glen/Home Assistant (copied)/note' \
  "HA API $METHOD $API_PATH via ha.sh wrapper" | tr -d '[:space:]')"
[ ${#TOKEN} -gt 50 ] || { echo "ha.sh: token looks wrong (len ${#TOKEN})" >&2; exit 1; }

if [ -n "$BODY" ]; then
  exec curl -sS -m 15 -X "$METHOD" \
    -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' \
    -d "$BODY" "$HA_URL$API_PATH"
else
  exec curl -sS -m 15 -X "$METHOD" \
    -H "Authorization: Bearer $TOKEN" \
    "$HA_URL$API_PATH"
fi
