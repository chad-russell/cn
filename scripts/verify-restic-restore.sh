#!/usr/bin/env bash
# sudo ./scripts/verify-restic-restore.sh [--repo nas|s3] [--snapshot ID]
set -euo pipefail
exec python3 -I "$(dirname "$0")/verify_restic_restore.py" "$@"
