#!/usr/bin/env bash
# On bees: sudo -E ./scripts/verify-immich.sh [--json] [--record] [--mode upload]
# Set IMMICH_API_KEY or IMMICH_EMAIL + IMMICH_PASSWORD for authenticated checks.
# Defaults to read-only. Upload mode creates and removes test data.
set -euo pipefail
exec python3 -I "$(dirname "$0")/verify_immich.py" "$@"
