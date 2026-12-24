#!/usr/bin/env bash
# Automated bubblebox profile.lock refresher for .forgejo/workflows/update-bubblebox.yml.
#
# Resolves every cache-origin [[package]] entry across all committed
# profile.lock files against the signed bees bubblebox cache
# (https://bubblebox.internal.crussell.io), verifies each target descriptor
# (.cfs) exists before locking, updates changed digests + created_at + canonical
# generation id in place (leaving kind="import" packages, dotfiles, units,
# secrets, dirs, quadlets, and flatpaks untouched), validates via check-repo.sh
# and nix flake check, commits as Glen, opens a Forgejo PR, and notifies
# Discord #infra via homelab-notify.
#
# Usage:
#   ./scripts/bump-bubblebox-locks.sh [--dry-run] [--branch-prefix P]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

DRY_RUN=0
BRANCH_PREFIX="bubbleboxbot/weekly"

usage() {
  cat <<'EOF'
Usage: bump-bubblebox-locks.sh [--dry-run] [--branch-prefix P]

Refreshes stale cache-origin package digests across all bubblebox profile.lock
files, validates the repo + flake, and opens a Forgejo PR as Glen.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --branch-prefix)
      BRANCH_PREFIX="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

for cmd in python3 git curl jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    exit 1
  fi
done

notify_discord() {
  local severity="$1"
  local title="$2"
  local body="$3"
  local notify_bin
  notify_bin="$(command -v homelab-notify 2>/dev/null || echo /run/current-system/sw/bin/homelab-notify)"
  if [[ -x "$notify_bin" ]]; then
    "$notify_bin" --severity "$severity" "$title" "$body" >/dev/null 2>&1 || true
  fi
}

SUMMARY_FILE="$(mktemp)"
trap 'rm -f "$SUMMARY_FILE"' EXIT

python3 -B -m scripts.updates.refresh "$DRY_RUN" "$SUMMARY_FILE"

CHANGED_PROFILES_COUNT="$(jq -r '.changed_profiles | length' "$SUMMARY_FILE")"
if [[ "$CHANGED_PROFILES_COUNT" -eq 0 ]]; then
  echo "All bubblebox profile.lock files already current — nothing to do."
  exit 0
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "Dry-run complete (${CHANGED_PROFILES_COUNT} profile(s) would update)."
  exit 0
fi

echo "==> Validating repo hygiene checks..."
nix develop -c ./scripts/check-repo.sh

echo "==> Validating flake check (builds every host)..."
nix flake check

PKG_LIST="$(jq -r '.changed_packages | if length <= 4 then join(", ") else (.[0:4] | join(", ")) + ", +" + ((length - 4) | tostring) + " more" end' "$SUMMARY_FILE")"
DIFF_MD="$(jq -r '.diff_lines | join("\n")' "$SUMMARY_FILE")"
mapfile -t CHANGED_FILES < <(jq -r '.changed_profiles[]' "$SUMMARY_FILE")

BRANCH="${BRANCH_PREFIX}-$(date -u +%Y%m%d)"
TITLE="bubblebox: refresh profile.lock digests (${PKG_LIST})"
BODY="$(printf 'Automated weekly bubblebox `profile.lock` refresh against `https://bubblebox.internal.crussell.io`, validated by `scripts/check-repo.sh` and `nix flake check`.\n\nUpdated profiles:\n%s\n\nMerging rolls out server/system profiles via `deploy.yml` (`server-bubblebox-apply` / `bubblebox-system-apply`); apply `think` with `cjust bubblebox-apply`.\n' "$DIFF_MD")"

PR_TOKEN=""
USE_GLEN_TOKEN="false"
if [[ -r /run/agenix/forgejo-token ]]; then
  set -a
  # shellcheck disable=SC1091
  . /run/agenix/forgejo-token
  set +a
  if [[ -n "${FORGEJO_TOKEN:-}" ]]; then
    PR_TOKEN="$FORGEJO_TOKEN"
    USE_GLEN_TOKEN="true"
  fi
fi
if [[ -z "$PR_TOKEN" ]]; then
  PR_TOKEN="${FALLBACK_TOKEN:-}"
fi

git config user.name "Glen"
git config user.email "glen@noreply.git.crussell.io"
git add "${CHANGED_FILES[@]}"
git commit -m "$TITLE" -m "$(printf 'Updated profiles:\n%s\n' "$DIFF_MD")"
if [[ "$USE_GLEN_TOKEN" == "true" ]]; then
  git -c credential.helper='!f() { echo "username=glen"; echo "password=$FORGEJO_TOKEN"; }; f' \
    push "https://git.crussell.io/chad/cn.git" "HEAD:refs/heads/${BRANCH}"
else
  git push origin "HEAD:refs/heads/${BRANCH}"
fi

PAYLOAD="$(jq -n \
  --arg base "main" \
  --arg head "$BRANCH" \
  --arg title "$TITLE" \
  --arg body "$BODY" \
  '{base: $base, head: $head, title: $title, body: $body}')"

if PR_RESP="$(curl -fsS -X POST "https://git.crussell.io/api/v1/repos/chad/cn/pulls" \
     -H "Authorization: token ${PR_TOKEN}" \
     -H "Content-Type: application/json" \
     -d "$PAYLOAD")"; then
  PR_URL="$(printf '%s' "$PR_RESP" | jq -r '.html_url // empty')"
  echo "Opened PR: ${PR_URL:-<unknown>}"
  if [[ -n "$PR_URL" ]]; then
    notify_discord info "bubblebox lock bump PR ready" "Validated and PR opened (\`${BRANCH}\`): ${PKG_LIST} — ${PR_URL}"
  else
    notify_discord info "bubblebox lock bump PR ready" "Validated and PR opened (\`${BRANCH}\`): ${PKG_LIST}"
  fi
else
  echo "PR creation failed; branch ${BRANCH} pushed for manual PR creation" >&2
  notify_discord warn "bubblebox lock bump branch ready" "Validated and pushed as \`${BRANCH}\` (${PKG_LIST}) — PR API call failed, open manually."
fi
