#!/run/current-system/sw/bin/bash
# pp-relogin.sh — refresh the hermes-bee pass-cli PAT session (2h lifetime).
# Env comes from /run/agenix/proton-pass-env (0440, group hermes).
set -euo pipefail

ENV_FILE="${PROTON_PASS_ENV_FILE:-/run/agenix/proton-pass-env}"
[ -r "$ENV_FILE" ] || { echo "pp-relogin: cannot read $ENV_FILE" >&2; exit 1; }
set -a; . "$ENV_FILE"; set +a

SESSION_DIR="${PROTON_PASS_SESSION_DIR:-/var/lib/hermes/.hermes/pass-cli-session}"
export PROTON_PASS_SESSION_DIR="$SESSION_DIR"
export PROTON_PASS_KEY_PROVIDER="${PROTON_PASS_KEY_PROVIDER:-env}"
mkdir -p "$SESSION_DIR" 2>/dev/null || true

pass-cli logout >/dev/null 2>&1 || true
pass-cli login >/dev/null
pass-cli info >&2
