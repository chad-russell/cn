#!/usr/bin/env bash
# Weekly read-only drift report. Pass --notify-discord to alert on updates.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 -B -m scripts.updates "$@"
