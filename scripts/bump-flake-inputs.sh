#!/usr/bin/env bash
# Shared flake input bump helper for .forgejo/workflows/update-flake.yml and
# .forgejo/workflows/update-toolkit.yml.
#
# Updates the requested flake inputs, validates every host toplevel via
# `nix flake check`, commits flake.lock as Glen, pushes a dated branch, opens
# a Forgejo PR, and notifies Discord #infra.
#
# Usage:
#   ./scripts/bump-flake-inputs.sh \
#     --branch-prefix flakebot/weekly \
#     --title-prefix "flake.lock: weekly bump" \
#     --notify-label "flake bump" \
#     --body-intro "Automated weekly flake input bump..." \
#     --inputs "nixpkgs nixpkgs-unstable disko agenix llm-agents paseo"

set -euo pipefail

BRANCH_PREFIX=""
TITLE_PREFIX=""
NOTIFY_LABEL=""
BODY_INTRO=""
INPUTS_STR=""
PREFER_NIXPKGS_SUMMARY=0

usage() {
  cat <<'EOF'
Usage: bump-flake-inputs.sh --branch-prefix P --title-prefix T --notify-label L --body-intro B --inputs "a b ..." [--prefer-nixpkgs-summary]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --branch-prefix)
      BRANCH_PREFIX="$2"
      shift 2
      ;;
    --title-prefix)
      TITLE_PREFIX="$2"
      shift 2
      ;;
    --notify-label)
      NOTIFY_LABEL="$2"
      shift 2
      ;;
    --body-intro)
      BODY_INTRO="$2"
      shift 2
      ;;
    --inputs)
      INPUTS_STR="$2"
      shift 2
      ;;
    --prefer-nixpkgs-summary)
      PREFER_NIXPKGS_SUMMARY=1
      shift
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

if [[ -z "$BRANCH_PREFIX" || -z "$TITLE_PREFIX" || -z "$NOTIFY_LABEL" || -z "$BODY_INTRO" || -z "$INPUTS_STR" ]]; then
  echo "ERROR: missing required options" >&2
  usage >&2
  exit 2
fi

read -r -a INPUTS <<<"$INPUTS_STR"
if [[ ${#INPUTS[@]} -eq 0 ]]; then
  echo "ERROR: --inputs must specify at least one flake input" >&2
  exit 2
fi

read_revs_json() {
  local args=()
  local name
  for name in "${INPUTS[@]}"; do
    args+=("$name")
  done
  jq -n --slurpfile lock flake.lock --args '
    ($lock[0]) as $l
    | reduce $ARGS.positional[] as $k ({};
        .[$k] = (($l.nodes[$l.nodes.root.inputs[$k]].locked.rev // "") | .[0:12])
      )
  ' -- "${args[@]}"
}

notify_discord() {
  local severity="$1"
  local title="$2"
  local body="$3"
  local notify_bin
  notify_bin="$(command -v homelab-notify 2>/dev/null || echo /run/current-system/sw/bin/homelab-notify)"
  if [[ -x "$notify_bin" ]]; then
    "$notify_bin" --severity "$severity" "$title" "$body" >/dev/null 2>&1 || true
    return 0
  fi
  if [[ -z "${DISCORD_WEBHOOK_URL:-}" && -r /run/agenix/discord-infra-webhook ]]; then
    set -a
    # shellcheck disable=SC1091
    . /run/agenix/discord-infra-webhook
    set +a
  fi
  [[ -n "${DISCORD_WEBHOOK_URL:-}" ]] || return 0
  curl -fsS --max-time 15 -X POST -H 'Content-Type: application/json' \
    --data-binary "$(jq -cn --arg c "**${title}** — ${body}" '{content: $c}')" \
    "$DISCORD_WEBHOOK_URL" >/dev/null || true
}

OLD_JSON="$(read_revs_json)"

nix flake update "${INPUTS[@]}"

if git diff --quiet flake.lock; then
  echo "All tracked flake inputs already current — nothing to do"
  exit 0
fi

NEW_JSON="$(read_revs_json)"

NL=$'\n'
DIFF_LINES=""
CHANGED_NAMES=""
CHANGED_COUNT=0
SINGLE_SUMMARY=""
for name in "${INPUTS[@]}"; do
  old="$(printf '%s' "$OLD_JSON" | jq -r --arg k "$name" '.[$k]')"
  new="$(printf '%s' "$NEW_JSON" | jq -r --arg k "$name" '.[$k]')"
  if [[ "$old" != "$new" ]]; then
    DIFF_LINES="${DIFF_LINES:+${DIFF_LINES}${NL}}- ${name}: ${old} -> ${new}"
    CHANGED_NAMES="${CHANGED_NAMES:+${CHANGED_NAMES}, }${name}"
    CHANGED_COUNT=$((CHANGED_COUNT + 1))
    SINGLE_SUMMARY="${name} ${old} -> ${new}"
  fi
done

if [[ -z "$DIFF_LINES" ]]; then
  DIFF_LINES="- transitive inputs updated (see flake.lock diff)"
  SUMMARY="transitive inputs"
elif [[ "$PREFER_NIXPKGS_SUMMARY" -eq 1 ]]; then
  old_np="$(printf '%s' "$OLD_JSON" | jq -r '.nixpkgs // ""')"
  new_np="$(printf '%s' "$NEW_JSON" | jq -r '.nixpkgs // ""')"
  if [[ -n "$old_np" && "$old_np" != "$new_np" ]]; then
    SUMMARY="nixpkgs ${old_np} -> ${new_np}"
  elif [[ "$CHANGED_COUNT" -eq 1 ]]; then
    SUMMARY="$SINGLE_SUMMARY"
  else
    SUMMARY="$CHANGED_NAMES"
  fi
elif [[ "$CHANGED_COUNT" -eq 1 ]]; then
  SUMMARY="$SINGLE_SUMMARY"
else
  SUMMARY="$CHANGED_NAMES"
fi

printf '%s\n' "$DIFF_LINES"

echo "==> Validating flake check (builds every host)..."
nix flake check

BRANCH="${BRANCH_PREFIX}-$(date -u +%Y%m%d)"
TITLE="${TITLE_PREFIX} (${SUMMARY})"
BODY="$(printf '%s\n\nUpdated inputs:\n%s\n' "$BODY_INTRO" "$DIFF_LINES")"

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
git add flake.lock
git commit -m "$TITLE" -m "$(printf 'Updated inputs:\n%s\n' "$DIFF_LINES")"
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
    notify_discord info "${NOTIFY_LABEL} PR ready" "Validated and PR opened (\`${BRANCH}\`): ${SUMMARY} — ${PR_URL}"
  else
    notify_discord info "${NOTIFY_LABEL} PR ready" "Validated and PR opened (\`${BRANCH}\`): ${SUMMARY}"
  fi
else
  echo "PR creation failed; branch ${BRANCH} pushed for manual PR creation" >&2
  notify_discord warn "${NOTIFY_LABEL} branch ready" "Validated and pushed as \`${BRANCH}\` (${SUMMARY}) — PR API call failed, open manually."
fi
