#!/run/current-system/sw/bin/bash
# pp-read.sh — read a secret from the "Glen" Proton Pass vault as the
# hermes-bee agent identity.
# Env comes from /run/agenix/proton-pass-env (0440, group hermes — deployable
# secret in cn repo); nothing needs to be inherited from the gateway process.
# Usage: pp-read.sh 'pass://Glen/<item>/<field>' 'reason (audited)'
set -euo pipefail

REF="${1:?usage: pp-read.sh pass://Glen/item/field reason}"
REASON="${2:?a reason is mandatory - it lands in the audit log}"
ENV_FILE="${PROTON_PASS_ENV_FILE:-/run/agenix/proton-pass-env}"

[ -r "$ENV_FILE" ] || { echo "pp-read: cannot read $ENV_FILE (need hermes group + deploy)" >&2; exit 1; }
set -a; . "$ENV_FILE"; set +a

SESSION_DIR="${PROTON_PASS_SESSION_DIR:-/var/lib/hermes/.hermes/pass-cli-session}"
export PROTON_PASS_SESSION_DIR="$SESSION_DIR"
export PROTON_PASS_KEY_PROVIDER="${PROTON_PASS_KEY_PROVIDER:-env}"
export PROTON_PASS_AGENT_REASON="$REASON"
mkdir -p "$SESSION_DIR" 2>/dev/null || true

# PAT sessions last 2h; if expired (or none yet), log in with the stored
# agent token. Login is idempotent and takes ~1s.
if ! pass-cli info >/dev/null 2>&1; then
  pass-cli login >/dev/null 2>&1
fi

exec pass-cli item view "$REF"
