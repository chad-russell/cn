#!/usr/bin/env bash
# scripts/deploy.sh — cn homelab manual deploy helper
#
# Usage (run from anywhere with SSH access to bees):
#   deploy.sh <host> [host2 ...]
#   deploy.sh bee
#   deploy.sh bee bees
#   deploy.sh gateway
#
# What it does:
#   1. Reads deployable hosts and Nebula addresses from `.#deployTargets`
#      (single source of truth in lib/host-meta.nix — no hardcoded IPs)
#   2. Warns about local commits ahead of origin/main
#   3. SSHes into bees (the deploy origin), fast-forwards ~/Code/cn to
#      origin/main, runs `nix run .#deploy -- <hosts>` fully detached so it
#      survives session drops
#   4. Tails the log on bees until done, reporting success/failure here

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CN_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
HOSTS=("$@")

for cmd in git jq nix ssh; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "ERROR: required command '$cmd' not found on PATH." >&2
        exit 1
    fi
done

TARGETS_JSON="$(nix eval --json "${CN_DIR}#deployTargets")"
mapfile -t VALID_HOSTS < <(printf '%s' "$TARGETS_JSON" | jq -r 'keys | sort[]')

BEES_SSH="$(printf '%s' "$TARGETS_JSON" | jq -r '.bees.target')"

# ── Validate args ─────────────────────────────────────────────────────────────
if [[ ${#HOSTS[@]} -eq 0 ]]; then
    echo "Usage: deploy.sh <host> [host2 ...]" >&2
    echo "Hosts: ${VALID_HOSTS[*]}" >&2
    exit 1
fi

for h in "${HOSTS[@]}"; do
    ok=0
    for v in "${VALID_HOSTS[@]}"; do [[ "$h" == "$v" ]] && ok=1; done
    if [[ $ok -eq 0 ]]; then
        echo "Unknown host: $h (valid: ${VALID_HOSTS[*]})" >&2
        exit 1
    fi
done

HOSTS_STR="${HOSTS[*]}"
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
LOG="/tmp/cn-deploy-${HOSTS_STR// /_}-${TIMESTAMP}.log"

echo "▶ cn deploy: [${HOSTS_STR}] — $(date)"

# ── Step 1: Check local checkout state (main is PR-only / branch-protected) ──
cd "$CN_DIR"
git fetch --quiet origin main 2>/dev/null || true
AHEAD=$(git rev-list --count "origin/main..HEAD" 2>/dev/null || echo 0)
if [[ "$AHEAD" -gt 0 ]]; then
    echo "  ⚠ local HEAD is $AHEAD commit(s) ahead of origin/main — bees deploys origin/main only." >&2
    echo "    Open and merge a PR first (main is branch-protected); deploying current origin/main." >&2
fi

# ── Step 2: Kick off detached deploy on bees ──────────────────────────────────
echo "  starting deploy on bees (${BEES_SSH}, log: bees:${LOG}) …"

# NB: args MUST be single-quoted inside the remote command string — ssh
# joins argv with spaces and the remote shell re-splits, so an unquoted
# "gateway bees" arrives as two words and HOSTS_STR=$2 silently keeps
# only "gateway" (multi-host deploys ran just the first host, false green).
ssh -o IdentitiesOnly=yes -o ConnectTimeout=10 "$BEES_SSH" "bash -s -- '$LOG' '$HOSTS_STR'" << 'REMOTE'
set -eu
LOG="$1"
HOSTS_STR="$2"
cd ~/Code/cn
git fetch --quiet origin main
if [[ $(git branch --show-current) != main ]] || ! git diff --quiet HEAD --; then
    echo 'ERROR: expected a clean main checkout on bees' >&2
    exit 1
fi
git merge --ff-only origin/main
if [[ $(git rev-parse HEAD) != "$(git rev-parse origin/main)" ]]; then
    echo 'ERROR: main on bees is ahead of origin/main' >&2
    exit 1
fi
# Detach fully — survives SSH disconnect and any session drop on bee
setsid nohup bash -c "nix run .#deploy -- ${HOSTS_STR} >'${LOG}' 2>&1; echo EXIT:\$? >>'${LOG}'" </dev/null >/dev/null 2>&1 &
echo "deploy started (pid $!)"
REMOTE

echo "  tailing log — Ctrl-C is safe, deploy continues on bees regardless"
echo ""

# ── Step 3: Tail log from bees until done ─────────────────────────────────────
LAST_LINE=0
DONE=0
for _ in $(seq 1 360); do   # max 30 min (360 × 5s)
    sleep 5
    OUTPUT=$(ssh -o IdentitiesOnly=yes -o ConnectTimeout=8 "$BEES_SSH" \
        "test -f '${LOG}' && tail -n +$((LAST_LINE + 1)) '${LOG}' || true" 2>/dev/null || true)
    if [[ -n "$OUTPUT" ]]; then
        echo "$OUTPUT"
        LINES=$(echo "$OUTPUT" | wc -l)
        LAST_LINE=$((LAST_LINE + LINES))
        # The remote wrapper appends `EXIT:<code>` once `nix run` returns.
        # Judge by that line, not by "All hosts deployed.": the final echo
        # only means the script reached its last statement, and its EXIT
        # trap can still make the overall exit non-zero.
        if echo "$OUTPUT" | grep -qE "^EXIT:[^0]|^error:|failed with exit code"; then
            echo ""
            echo "✗ deploy failed — full log on bees: ${LOG}" >&2
            exit 1
        fi
        if echo "$OUTPUT" | grep -q "^EXIT:0"; then
            DONE=1; break
        fi
    fi
done

if [[ $DONE -eq 0 ]]; then
    echo "✗ timed out waiting for deploy — check bees:${LOG}" >&2
    exit 1
fi

echo ""
echo "✓ All hosts deployed [${HOSTS_STR}]"
