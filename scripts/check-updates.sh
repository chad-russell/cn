#!/usr/bin/env bash
# Weekly upstream version check for non-flake pinned dependencies in cn.
#
# Compares pinned versions in this repository (Nix packages, pinned flake tags,
# and manually-pinned quadlet container images) against the latest upstream
# stable releases. Skips alphas/betas/RCs unless the current pin itself is a
# prerelease (e.g. dsh).
#
# Usage:
#   ./scripts/check-updates.sh [--notify-ntfy <url>]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

NTFY_URL=""

usage() {
  cat <<'EOF'
Usage: scripts/check-updates.sh [--notify-ntfy <url>]

Checks all non-flake pinned versions in cn against latest upstream stable
releases and prints a summary table.

Options:
  --notify-ntfy <url>  Post one concise ntfy notification listing outdated
                       components when at least one update is available
                       (silent when everything is up to date).
  -h, --help           Show this help message and exit.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --notify-ntfy)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "ERROR: --notify-ntfy requires a URL argument." >&2
        exit 2
      fi
      NTFY_URL="$2"
      shift 2
      ;;
    --notify-ntfy=*)
      NTFY_URL="${1#--notify-ntfy=}"
      if [[ -z "$NTFY_URL" ]]; then
        echo "ERROR: --notify-ntfy requires a non-empty URL." >&2
        exit 2
      fi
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

for cmd in curl jq sed sort head; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    exit 1
  fi
done

strip_v() {
  local v="$1"
  printf '%s\n' "${v#[vV]}"
}

is_prerelease() {
  local v="${1,,}"
  [[ "$v" =~ (^|[-._])(alpha|beta|rc|pre|dev|nightly|canary)([0-9._-]*)$ ]]
}

major_minor() {
  local v
  v="$(strip_v "$1")"
  v="${v%%-*}"
  if [[ "$v" =~ ^([0-9]+\.[0-9]+) ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    printf '%s\n' "$v"
  fi
}

# Compare two SemVer-like version strings (ignoring leading 'v').
# Prints -1 if a < b, 0 if a == b, 1 if a > b.
semver_cmp() {
  local a b a_base b_base a_pre b_pre
  a="$(strip_v "$1")"
  b="$(strip_v "$2")"

  if [[ "$a" == "$b" ]]; then
    printf '0\n'
    return 0
  fi

  if [[ "$a" == *-* ]]; then
    a_base="${a%%-*}"
    a_pre="${a#*-}"
  else
    a_base="$a"
    a_pre=""
  fi

  if [[ "$b" == *-* ]]; then
    b_base="${b%%-*}"
    b_pre="${b#*-}"
  else
    b_base="$b"
    b_pre=""
  fi

  local -a a_parts b_parts
  IFS='.' read -r -a a_parts <<<"$a_base"
  IFS='.' read -r -a b_parts <<<"$b_base"

  local max_len="${#a_parts[@]}"
  if (( ${#b_parts[@]} > max_len )); then
    max_len="${#b_parts[@]}"
  fi

  local i av bv
  for (( i = 0; i < max_len; i++ )); do
    av="${a_parts[i]:-0}"
    bv="${b_parts[i]:-0}"
    if [[ "$av" =~ ^[0-9]+$ && "$bv" =~ ^[0-9]+$ ]]; then
      if (( 10#$av < 10#$bv )); then
        printf -- '-1\n'
        return 0
      elif (( 10#$av > 10#$bv )); then
        printf '1\n'
        return 0
      fi
    else
      if [[ "$av" < "$bv" ]]; then
        printf -- '-1\n'
        return 0
      elif [[ "$av" > "$bv" ]]; then
        printf '1\n'
        return 0
      fi
    fi
  done

  # Base versions match: stable > prerelease (SemVer precedence).
  if [[ -z "$a_pre" && -z "$b_pre" ]]; then
    printf '0\n'
  elif [[ -n "$a_pre" && -z "$b_pre" ]]; then
    printf -- '-1\n'
  elif [[ -z "$a_pre" && -n "$b_pre" ]]; then
    printf '1\n'
  elif [[ "$a_pre" == "$b_pre" ]]; then
    printf '0\n'
  else
    local first
    first="$(printf '%s\n%s\n' "$a_pre" "$b_pre" | sort -V | head -n1)"
    if [[ "$first" == "$a_pre" ]]; then
      printf -- '-1\n'
    else
      printf '1\n'
    fi
  fi
}

pick_highest_version() {
  local best="" candidate cmp
  while IFS= read -r candidate; do
    [[ -n "$candidate" ]] || continue
    if [[ -z "$best" ]]; then
      best="$candidate"
    else
      cmp="$(semver_cmp "$best" "$candidate")"
      if [[ "$cmp" == "-1" ]]; then
        best="$candidate"
      fi
    fi
  done
  printf '%s\n' "$best"
}

fetch_json() {
  local url="$1"
  shift
  curl -fsSL \
    --connect-timeout 10 \
    --max-time 20 \
    --retry 2 \
    --retry-delay 1 \
    -H "User-Agent: cn-check-updates" \
    "$@" \
    "$url" 2>/dev/null
}

fetch_npm_latest() {
  local pkg="$1"
  local allow_pre="$2"
  local body ver

  body="$(fetch_json "https://registry.npmjs.org/${pkg}/latest")" || return 1
  ver="$(printf '%s' "$body" | jq -r '.version // empty' 2>/dev/null)" || return 1
  [[ -n "$ver" ]] || return 1

  if [[ "$allow_pre" != "true" ]] && is_prerelease "$ver"; then
    body="$(fetch_json "https://registry.npmjs.org/${pkg}")" || return 1
    ver="$(printf '%s' "$body" | jq -r '
      (.versions // {}) | keys[]
      | select(test("^[0-9]+(\\.[0-9]+)+$"))
    ' 2>/dev/null | pick_highest_version)" || return 1
    [[ -n "$ver" ]] || return 1
  fi

  printf '%s\n' "$ver"
}

fetch_forgejo_latest() {
  local repo="$1"
  local allow_pre="$2"
  local body ver

  body="$(fetch_json "https://git.crussell.io/api/v1/repos/${repo}/releases?limit=10")" || return 1
  if [[ "$allow_pre" == "true" ]]; then
    ver="$(printf '%s' "$body" | jq -r '
      .[]
      | select((.draft // false) == false)
      | .tag_name // empty
      | select(test("^v?[0-9]+(\\.[0-9]+)+([-._]?(rc|beta|alpha)[0-9._-]*)?$"; "i"))
    ' 2>/dev/null | pick_highest_version)" || return 1
  else
    ver="$(printf '%s' "$body" | jq -r '
      .[]
      | select((.draft // false) == false and (.prerelease // false) == false)
      | .tag_name // empty
      | select(test("^v?[0-9]+(\\.[0-9]+)+$"))
    ' 2>/dev/null | pick_highest_version)" || return 1
  fi

  [[ -n "$ver" ]] || return 1
  printf '%s\n' "$ver"
}

fetch_github_latest() {
  local repo="$1"
  local allow_pre="$2"
  local -a gh_headers=(-H "Accept: application/vnd.github+json")
  # Never reuse GITHUB_TOKEN here: on Forgejo Actions it holds a Forgejo token,
  # not a GitHub.com token. Only use an explicit GH_API_TOKEN if provided.
  if [[ -n "${GH_API_TOKEN:-}" ]]; then
    gh_headers+=(-H "Authorization: Bearer ${GH_API_TOKEN}")
  fi

  local body ver
  if [[ "$allow_pre" != "true" ]]; then
    # Fast path: /releases/latest handles repos with many canary/prerelease
    # tags (e.g. hermes-agent) in a single API call. Validate the tag shape so
    # unmarked RCs (e.g. openobserve v1.3.0-rc1) or sub-package releases
    # (e.g. kaneo cli-v0.2.0) fall through to the filtered release list.
    if body="$(fetch_json "https://api.github.com/repos/${repo}/releases/latest" "${gh_headers[@]}")"; then
      ver="$(printf '%s' "$body" | jq -r '
        select((.draft // false) == false and (.prerelease // false) == false)
        | .tag_name // empty
        | select(test("^v?[0-9]+(\\.[0-9]+)+$"))
      ' 2>/dev/null || true)"
      if [[ -n "$ver" ]]; then
        printf '%s\n' "$ver"
        return 0
      fi
    fi
  fi

  body="$(fetch_json "https://api.github.com/repos/${repo}/releases?per_page=30" "${gh_headers[@]}")" || return 1
  if [[ "$allow_pre" == "true" ]]; then
    ver="$(printf '%s' "$body" | jq -r '
      .[]
      | select((.draft // false) == false)
      | .tag_name // empty
      | select(test("^v?[0-9]+(\\.[0-9]+)+([-._]?(rc|beta|alpha)[0-9._-]*)?$"; "i"))
    ' 2>/dev/null | pick_highest_version)" || return 1
  else
    ver="$(printf '%s' "$body" | jq -r '
      .[]
      | select((.draft // false) == false and (.prerelease // false) == false)
      | .tag_name // empty
      | select(test("^v?[0-9]+(\\.[0-9]+)+$"))
    ' 2>/dev/null | pick_highest_version)" || return 1
  fi

  [[ -n "$ver" ]] || return 1
  printf '%s\n' "$ver"
}

extract_nix_version() {
  local file="$1"
  sed -nE 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$file" | head -n1
}

extract_flake_tag() {
  local file="$1"
  local repo="$2"
  sed -nE "s|.*github:${repo}/([^\"[:space:];}]+).*|\1|p" "$file" | head -n1
}

extract_container_tag() {
  local file="$1"
  sed -nE 's|^Image=[^:]+:([^[:space:]@]+).*|\1|p' "$file" | head -n1
}

extract_container_comment_version() {
  local file="$1"
  sed -nE 's/^#[[:space:]]*Image:.*\([^0-9]*([0-9]+\.[0-9]+(\.[0-9]+)?(-((rc|beta|alpha)[0-9.]*))?).*/\1/p' "$file" | head -n1
}

declare -a ROW_COMPONENTS=()
declare -a ROW_PINNED=()
declare -a ROW_LATEST=()
declare -a ROW_STATUS=()
declare -a OUTDATED_LINES=()

TOTAL_COUNT=0
UPDATES_COUNT=0
UNREACHABLE_COUNT=0

add_row() {
  ROW_COMPONENTS+=("$1")
  ROW_PINNED+=("$2")
  ROW_LATEST+=("$3")
  ROW_STATUS+=("$4")
}

check_component() {
  local name="$1"
  local pinned_raw="$2"
  local source_type="$3"
  local source_ref="$4"
  local compare_mode="${5:-full}"

  TOTAL_COUNT=$((TOTAL_COUNT + 1))

  if [[ -z "$pinned_raw" ]]; then
    echo "WARN: failed to parse pinned version for ${name}" >&2
    add_row "$name" "?" "-" "parse error"
    return 0
  fi

  local pinned allow_pre="false"
  pinned="$(strip_v "$pinned_raw")"
  if is_prerelease "$pinned"; then
    allow_pre="true"
  fi

  local latest_raw=""
  case "$source_type" in
    npm)
      latest_raw="$(fetch_npm_latest "$source_ref" "$allow_pre" || true)"
      ;;
    forgejo)
      latest_raw="$(fetch_forgejo_latest "$source_ref" "$allow_pre" || true)"
      ;;
    github)
      latest_raw="$(fetch_github_latest "$source_ref" "$allow_pre" || true)"
      ;;
    *)
      echo "ERROR: unknown source type: $source_type" >&2
      return 1
      ;;
  esac

  if [[ -z "$latest_raw" ]]; then
    UNREACHABLE_COUNT=$((UNREACHABLE_COUNT + 1))
    add_row "$name" "$pinned" "-" "unreachable"
    return 0
  fi

  local latest cmp_pinned cmp_latest cmp status
  latest="$(strip_v "$latest_raw")"

  if [[ "$compare_mode" == "major_minor" ]]; then
    cmp_pinned="$(major_minor "$pinned")"
    cmp_latest="$(major_minor "$latest")"
  else
    cmp_pinned="$pinned"
    cmp_latest="$latest"
  fi

  cmp="$(semver_cmp "$cmp_pinned" "$cmp_latest")"
  if [[ "$cmp" == "-1" ]]; then
    status="update available"
    UPDATES_COUNT=$((UPDATES_COUNT + 1))
    OUTDATED_LINES+=("- ${name}: ${pinned} -> ${latest}")
  else
    status="up to date"
  fi

  add_row "$name" "$pinned" "$latest" "$status"
}

check_component "dsh" \
  "$(extract_nix_version pkgs/dsh/default.nix)" \
  npm "@deepseek-ai/dsh"

check_component "bubblebox" \
  "$(extract_nix_version pkgs/bubblebox/default.nix)" \
  forgejo "chad/bubblebox"

check_component "hermes-agent" \
  "$(extract_flake_tag flake.nix NousResearch/hermes-agent)" \
  github "NousResearch/hermes-agent"

check_component "immich" \
  "$(extract_container_tag hosts/bees/immich-server.container)" \
  github "immich-app/immich"

check_component "kaneo" \
  "$(extract_container_tag hosts/bees/kaneo.container)" \
  github "usekaneo/kaneo"

check_component "jellyfin" \
  "$(extract_container_tag hosts/bees/jellyfin.container)" \
  github "jellyfin/jellyfin" \
  major_minor

check_component "zot" \
  "$(extract_container_tag hosts/bees/zot.container)" \
  github "project-zot/zot"

check_component "openobserve" \
  "$(extract_container_comment_version hosts/bees/openobserve.container)" \
  github "openobserve/openobserve"

check_component "rustfs" \
  "$(extract_container_comment_version hosts/nas/rustfs.container)" \
  github "rustfs/rustfs"

# Compute column widths for a clean aligned Markdown table.
w_comp=9   # Component
w_pin=6    # Pinned
w_lat=6    # Latest
w_stat=6   # Status

for (( i = 0; i < ${#ROW_COMPONENTS[@]}; i++ )); do
  (( ${#ROW_COMPONENTS[i]} > w_comp )) && w_comp=${#ROW_COMPONENTS[i]}
  (( ${#ROW_PINNED[i]} > w_pin )) && w_pin=${#ROW_PINNED[i]}
  (( ${#ROW_LATEST[i]} > w_lat )) && w_lat=${#ROW_LATEST[i]}
  (( ${#ROW_STATUS[i]} > w_stat )) && w_stat=${#ROW_STATUS[i]}
done

repeat_dash() {
  local n="$1"
  printf '%*s' "$n" '' | tr ' ' '-'
}

printf '| %-*s | %-*s | %-*s | %-*s |\n' \
  "$w_comp" "Component" \
  "$w_pin" "Pinned" \
  "$w_lat" "Latest" \
  "$w_stat" "Status"
printf '| %s | %s | %s | %s |\n' \
  "$(repeat_dash "$w_comp")" \
  "$(repeat_dash "$w_pin")" \
  "$(repeat_dash "$w_lat")" \
  "$(repeat_dash "$w_stat")"

for (( i = 0; i < ${#ROW_COMPONENTS[@]}; i++ )); do
  printf '| %-*s | %-*s | %-*s | %-*s |\n' \
    "$w_comp" "${ROW_COMPONENTS[i]}" \
    "$w_pin" "${ROW_PINNED[i]}" \
    "$w_lat" "${ROW_LATEST[i]}" \
    "$w_stat" "${ROW_STATUS[i]}"
done

printf '\nSummary: %d checked, %d updates available, %d unreachable\n' \
  "$TOTAL_COUNT" "$UPDATES_COUNT" "$UNREACHABLE_COUNT"

if [[ -n "$NTFY_URL" && "$UPDATES_COUNT" -gt 0 ]]; then
  title_noun="updates"
  if [[ "$UPDATES_COUNT" -eq 1 ]]; then
    title_noun="update"
  fi
  body="$(printf '%s\n' "${OUTDATED_LINES[@]}")"
  curl -fsS \
    --connect-timeout 10 \
    --max-time 20 \
    -H "Title: cn: ${UPDATES_COUNT} upstream ${title_noun} available" \
    -H "Tags: package" \
    -H "Click: https://git.crussell.io/chad/cn/actions" \
    -d "$body" \
    "$NTFY_URL" >/dev/null
fi

if (( UNREACHABLE_COUNT == TOTAL_COUNT )); then
  echo "ERROR: all ${TOTAL_COUNT} upstream checks were unreachable." >&2
  exit 1
fi
