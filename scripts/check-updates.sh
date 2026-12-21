#!/usr/bin/env bash
# Weekly upstream version check for non-flake pinned dependencies in cn,
# plus read-only drift checks for private toolkit flake inputs,
# bubblebox profile.lock digests, and the Gloo model catalog.
#
# Compares pinned versions in this repository (Nix packages, pinned flake tags,
# manually-pinned quadlet container images, and the HA Nebula add-on Dockerfile)
# against the latest upstream stable releases. Skips alphas/betas/RCs unless
# the current pin itself is a prerelease.
#
# Usage:
#   ./scripts/check-updates.sh [--notify-discord] [--notify-discord-env <file>]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

NOTIFY_DISCORD=0
DISCORD_ENV_FILE="/run/agenix/discord-infra-webhook"

usage() {
  cat <<'EOF'
Usage: scripts/check-updates.sh [--notify-discord] [--notify-discord-env <file>]

Checks non-flake pinned versions in cn against latest upstream stable releases,
private toolkit flake inputs against git.crussell.io main, bubblebox
profile.lock digests against the internal bubblebox cache, and the Gloo
models curated in lib/models.nix against Gloo's live catalog.

Options:
  --notify-discord             Post one concise Discord #infra notification
                               listing outdated components when at least one
                               update is available (silent when up to date).
                               Reads DISCORD_WEBHOOK_URL from
                               /run/agenix/discord-infra-webhook by default.
  --notify-discord-env <file>  Same as --notify-discord, sourcing
                               DISCORD_WEBHOOK_URL from <file>.
  -h, --help                   Show this help message and exit.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --notify-discord)
      NOTIFY_DISCORD=1
      shift
      ;;
    --notify-discord-env)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "ERROR: --notify-discord-env requires a file path argument." >&2
        exit 2
      fi
      NOTIFY_DISCORD=1
      DISCORD_ENV_FILE="$2"
      shift 2
      ;;
    --notify-discord-env=*)
      DISCORD_ENV_FILE="${1#--notify-discord-env=}"
      if [[ -z "$DISCORD_ENV_FILE" ]]; then
        echo "ERROR: --notify-discord-env requires a non-empty file path." >&2
        exit 2
      fi
      NOTIFY_DISCORD=1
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

for cmd in curl jq sed sort head awk tr; do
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

major_only() {
  local v
  v="$(strip_v "$1")"
  v="${v%%-*}"
  if [[ "$v" =~ ^([0-9]+) ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    printf '%s\n' "$v"
  fi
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
    # unmarked RCs (e.g. v1.3.0-rc1) or sub-package releases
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

# Fetch latest matching Docker Hub tag.
# Spec format: "<repo>|<tag_regex>" or "<repo>|<tag_regex>|<name_filter>".
fetch_dockerhub_latest() {
  local spec="$1"
  local repo tag_regex name_filter="" url body ver

  IFS='|' read -r repo tag_regex name_filter <<<"$spec"
  [[ -n "$repo" && -n "$tag_regex" ]] || return 1

  url="https://hub.docker.com/v2/repositories/${repo}/tags?page_size=100"
  if [[ -n "$name_filter" ]]; then
    url="${url}&name=${name_filter}"
  fi

  body="$(fetch_json "$url")" || return 1
  ver="$(printf '%s' "$body" | jq -r --arg re "$tag_regex" '
    .results[]?.name // empty
    | select(test($re))
  ' 2>/dev/null | pick_highest_version)" || return 1

  [[ -n "$ver" ]] || return 1
  printf '%s\n' "$ver"
}

# Locate a quadlet container file under hosts/bees/, supporting flat
# (hosts/bees/<file>), one-level nested (hosts/bees/*/<file>), and
# system-bubblebox (hosts/bees/system-bubblebox/quadlets/<file>) layouts.
find_bees_container() {
  local filename="$1"
  if [[ -f "hosts/bees/system-bubblebox/quadlets/${filename}" ]]; then
    printf 'hosts/bees/system-bubblebox/quadlets/%s\n' "$filename"
    return 0
  fi
  if [[ -f "hosts/bees/${filename}" ]]; then
    printf 'hosts/bees/%s\n' "$filename"
    return 0
  fi
  local candidate
  for candidate in hosts/bees/*/"${filename}"; do
    if [[ -f "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 0
}

extract_nix_version() {
  local file="${1:-}"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE 's/^[[:space:]]*version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' "$file" | head -n1
}

extract_flake_tag() {
  local file="${1:-}"
  local repo="$2"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE "s|.*github:${repo}/([^\"[:space:];}]+).*|\1|p" "$file" | head -n1
}

extract_container_tag() {
  local file="${1:-}"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE 's|^Image=[^:]+:([^[:space:]@]+).*|\1|p' "$file" | head -n1
}

extract_container_comment_version() {
  local file="${1:-}"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE 's/^#[[:space:]]*Image:.*\([^0-9]*([0-9]+\.[0-9]+(\.[0-9]+)?(-((rc|beta|alpha)[0-9.]*))?).*/\1/p' "$file" | head -n1
}

extract_caddy_plugin_version() {
  local file="${1:-}"
  local mod="$2"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE "s|.*\"${mod}@([^\"]+)\".*|\1|p" "$file" | head -n1
}

extract_dockerfile_from_tag() {
  local file="${1:-}"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE 's/^[[:space:]]*FROM[[:space:]]+[^[:space:]:]+:([^[:space:]@]+).*/\1/p' "$file" | head -n1
}

extract_dockerfile_env() {
  local file="${1:-}"
  local var="$2"
  [[ -n "$file" && -f "$file" ]] || return 0
  sed -nE "s/^[[:space:]]*ENV[[:space:]]+${var}=([^[:space:]]+).*/\1/p" "$file" | head -n1
}

declare -a ROW_COMPONENTS=()
declare -a ROW_PINNED=()
declare -a ROW_LATEST=()
declare -a ROW_STATUS=()
declare -a OUTDATED_LINES=()

declare -a TK_INPUTS=()
declare -a TK_LOCKED=()
declare -a TK_REMOTE=()
declare -a TK_STATUS=()
TOOLKIT_SKIPPED_REASON=""

declare -a BB_PROFILES=()
declare -a BB_PKGS=()
declare -a BB_STALE=()
declare -a BB_STATUS=()
declare -a BB_STALE_DETAILS=()
BUBBLEBOX_SKIPPED_REASON=""
declare -A BUBBLEBOX_INDEX_CACHE=()

declare -a GLOO_IDS=()
declare -a GLOO_STATUS=()
declare -a GLOO_DETAILS=()
GLOO_SKIPPED_REASON=""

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
    dockerhub)
      latest_raw="$(fetch_dockerhub_latest "$source_ref" || true)"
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

  case "$compare_mode" in
    major)
      cmp_pinned="$(major_only "$pinned")"
      cmp_latest="$(major_only "$latest")"
      ;;
    major_minor)
      cmp_pinned="$(major_minor "$pinned")"
      cmp_latest="$(major_minor "$latest")"
      ;;
    *)
      cmp_pinned="$pinned"
      cmp_latest="$latest"
      ;;
  esac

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

check_toolkit_drift() {
  local -a inputs=(preview)

  if [[ ! -f flake.lock ]]; then
    TOOLKIT_SKIPPED_REASON="flake.lock not found"
    return 0
  fi
  if ! command -v git >/dev/null 2>&1 || ! command -v ssh >/dev/null 2>&1; then
    TOOLKIT_SKIPPED_REASON="git or ssh not available"
    return 0
  fi

  local probe_out="" probe_rc=0
  probe_out="$(ssh -o BatchMode=yes -o ConnectTimeout=5 -p 2222 -T git@git.crussell.io 2>&1)" || probe_rc=$?
  if [[ "$probe_rc" -ne 0 && "$probe_out" != *"successfully authenticated"* ]]; then
    TOOLKIT_SKIPPED_REASON="SSH to git.crussell.io:2222 unreachable"
    return 0
  fi

  local input locked_rev remote_rev locked_short remote_short status
  for input in "${inputs[@]}"; do
    TOTAL_COUNT=$((TOTAL_COUNT + 1))
    locked_rev="$(jq -r --arg k "$input" '.nodes[.nodes.root.inputs[$k]].locked.rev // empty' flake.lock 2>/dev/null || true)"
    if [[ -z "$locked_rev" ]]; then
      TK_INPUTS+=("$input")
      TK_LOCKED+=("?")
      TK_REMOTE+=("-")
      TK_STATUS+=("parse error")
      continue
    fi
    locked_short="${locked_rev:0:12}"

    remote_rev="$(
      GIT_TERMINAL_PROMPT=0 \
      GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=5" \
        git ls-remote "ssh://git@git.crussell.io:2222/chad/${input}.git" refs/heads/main 2>/dev/null \
        | awk '{print $1}' | head -n1 || true
    )"

    if [[ -z "$remote_rev" ]]; then
      UNREACHABLE_COUNT=$((UNREACHABLE_COUNT + 1))
      TK_INPUTS+=("$input")
      TK_LOCKED+=("$locked_short")
      TK_REMOTE+=("-")
      TK_STATUS+=("unreachable")
      continue
    fi
    remote_short="${remote_rev:0:12}"

    if [[ "$locked_rev" != "$remote_rev" ]]; then
      status="update available"
      UPDATES_COUNT=$((UPDATES_COUNT + 1))
      OUTDATED_LINES+=("- toolkit/${input}: ${locked_short} -> ${remote_short}")
    else
      status="up to date"
    fi

    TK_INPUTS+=("$input")
    TK_LOCKED+=("$locked_short")
    TK_REMOTE+=("$remote_short")
    TK_STATUS+=("$status")
  done
}

# Parse cache-origin [[package]] entries from a bubblebox profile.lock into:
#   <name>\t<digest>\t<cache_url>
# Skips non-cache origins (e.g. kind = "import" OCI imports), which are not
# indexed under ${cache_url}/index/<pkg>.
extract_profile_lock_packages() {
  local file="$1"
  local default_url="$2"
  awk -v default_url="$default_url" '
    function flush() {
      if (in_pkg && name != "" && digest != "" && (kind == "" || kind == "cache")) {
        u = (url != "" ? url : default_url)
        sub(/\/+$/, "", u)
        print name "\t" digest "\t" u
      }
      name = ""
      digest = ""
      kind = ""
      url = ""
    }
    /^[[:space:]]*\[\[package\]\][[:space:]]*$/ {
      flush()
      in_pkg = 1
      next
    }
    /^[[:space:]]*\[package\.origin\][[:space:]]*$/ {
      next
    }
    /^[[:space:]]*\[/ {
      flush()
      in_pkg = 0
      next
    }
    in_pkg {
      if (match($0, /^[[:space:]]*name[[:space:]]*=[[:space:]]*"([^"]+)"/, m)) {
        name = m[1]
      } else if (match($0, /^[[:space:]]*digest[[:space:]]*=[[:space:]]*"([^"]+)"/, m)) {
        digest = m[1]
      } else if (match($0, /^[[:space:]]*kind[[:space:]]*=[[:space:]]*"([^"]+)"/, m)) {
        kind = m[1]
      } else if (match($0, /^[[:space:]]*url[[:space:]]*=[[:space:]]*"([^"]+)"/, m)) {
        url = m[1]
      }
    }
    END {
      flush()
    }
  ' "$file"
}

fetch_bubblebox_index_digest() {
  local cache_url="$1"
  local pkg_name="$2"
  local key="${cache_url}|${pkg_name}"

  if [[ -v "BUBBLEBOX_INDEX_CACHE[$key]" ]]; then
    printf '%s\n' "${BUBBLEBOX_INDEX_CACHE[$key]}"
    return 0
  fi

  local body digest
  if body="$(curl -fsSL --connect-timeout 5 --max-time 10 -H "User-Agent: cn-check-updates" "${cache_url}/index/${pkg_name}" 2>/dev/null)"; then
    digest="$(printf '%s' "$body" | tr -d '[:space:]')"
    if [[ "$digest" =~ ^[0-9a-fA-F]{64}$ ]]; then
      BUBBLEBOX_INDEX_CACHE["$key"]="$digest"
      printf '%s\n' "$digest"
      return 0
    fi
  fi

  BUBBLEBOX_INDEX_CACHE["$key"]=""
  return 1
}

check_bubblebox_locks() {
  local default_cache="https://bubblebox.internal.crussell.io"
  local -a lock_files=(
    "hosts/server-bubblebox/profile.lock"
    "hosts/bee/bubblebox/profile.lock"
    "hosts/bees/bubblebox/profile.lock"
    "hosts/think/bubblebox/profile.lock"
    "hosts/system-bubblebox/profile.lock"
    "hosts/bees/system-bubblebox/profile.lock"
  )

  if ! curl -sS --connect-timeout 5 --max-time 10 -o /dev/null "${default_cache}/" 2>/dev/null; then
    BUBBLEBOX_SKIPPED_REASON="${default_cache} unreachable"
    return 0
  fi

  local lock_file label pkg_count stale_count err_count
  local pkg_name locked_digest cache_url latest_digest stale_list status
  local -a stale_names=()

  for lock_file in "${lock_files[@]}"; do
    [[ -f "$lock_file" ]] || continue
    TOTAL_COUNT=$((TOTAL_COUNT + 1))

    label="${lock_file#hosts/}"
    label="${label%/profile.lock}"

    pkg_count=0
    stale_count=0
    err_count=0
    stale_names=()

    while IFS=$'\t' read -r pkg_name locked_digest cache_url; do
      [[ -n "$pkg_name" ]] || continue
      pkg_count=$((pkg_count + 1))
      latest_digest="$(fetch_bubblebox_index_digest "$cache_url" "$pkg_name" || true)"
      if [[ -z "$latest_digest" ]]; then
        err_count=$((err_count + 1))
      elif [[ "${locked_digest,,}" != "${latest_digest,,}" ]]; then
        stale_count=$((stale_count + 1))
        stale_names+=("$pkg_name")
        BB_STALE_DETAILS+=("  - ${label}/${pkg_name}: ${locked_digest:0:12} -> ${latest_digest:0:12}")
      fi
    done < <(extract_profile_lock_packages "$lock_file" "$default_cache")

    if (( stale_count > 0 )); then
      if (( ${#stale_names[@]} <= 5 )); then
        stale_list="$(IFS=', '; printf '%s' "${stale_names[*]}")"
      else
        stale_list="$(IFS=', '; printf '%s' "${stale_names[*]:0:5}"), +$((${#stale_names[@]} - 5)) more"
      fi
      status="stale (${stale_list})"
      UPDATES_COUNT=$((UPDATES_COUNT + 1))
      OUTDATED_LINES+=("- bubblebox (${label}): ${stale_count} stale (${stale_list})")
    elif (( err_count > 0 )); then
      status="${err_count} index errors"
      UNREACHABLE_COUNT=$((UNREACHABLE_COUNT + 1))
    else
      status="up to date"
    fi

    BB_PROFILES+=("$lock_file")
    BB_PKGS+=("$pkg_count")
    BB_STALE+=("$stale_count")
    BB_STATUS+=("$status")
  done
}

# ── 4. Gloo model catalog freshness ────────────────────────────────────
# lib/models.nix is the one curated Gloo list behind both Hermes and
# OpenCode, so a model Gloo retires, deprecates, or re-prices is a cn
# change. Gloo publishes its catalog unauthenticated; no API key is read.
# Each curated model is compared with the catalog on price (input, output,
# cache read/write), limits, vision, reasoning, and effort levels.
GLOO_CATALOG_URL="https://platform.ai.gloo.com/platform/v2/models"

check_gloo_catalog() {
  local models_json catalog_json rows id status detail

  if [[ ! -f lib/models.nix ]]; then
    GLOO_SKIPPED_REASON="lib/models.nix not found"
    return 0
  fi
  if ! command -v nix >/dev/null 2>&1; then
    GLOO_SKIPPED_REASON="nix not available"
    return 0
  fi
  if ! models_json="$(nix eval --impure --json --expr '(import ./lib/models.nix).glooModels' 2>/dev/null)"; then
    GLOO_SKIPPED_REASON="nix eval failed on lib/models.nix"
    return 0
  fi
  if ! catalog_json="$(fetch_json "$GLOO_CATALOG_URL")"; then
    GLOO_SKIPPED_REASON="${GLOO_CATALOG_URL} unreachable"
    TOTAL_COUNT=$((TOTAL_COUNT + 1))
    UNREACHABLE_COUNT=$((UNREACHABLE_COUNT + 1))
    return 0
  fi

  # One TSV row per curated model: id <TAB> status <TAB> detail.
  if ! rows="$(jq -r --argjson models "$models_json" '
    def absdiff(a; b): (a - b) | if . < 0 then -. else . end;
    def near(a; b): absdiff(a; b) < 0.0000005;
    def price: .rate_per_1m_tokens | tonumber;
    def cache_write_rate: (.pricing.cache_write // {}) | (.["5m"] // .default // null)
      | if . == null then 0 else .rate_per_1m_tokens | tonumber end;
    .data as $catalog
    | $models[]
    | . as $m
    | ($catalog | map(select(.id == $m.id)) | first) as $c
    | if $c == null then
        { id: $m.id, status: "retired", detail: "no longer in the Gloo catalog" }
      elif $c.is_deprecated then
        { id: $m.id, status: "deprecated", detail: "Gloo routes it to \($c.replacement_model // "nothing")" }
      else
        ([
           (if near($m.cost.input; $c.pricing.input | price) then empty
            else "input $\($m.cost.input) -> $\($c.pricing.input | price)" end),
           (if near($m.cost.output; $c.pricing.output | price) then empty
            else "output $\($m.cost.output) -> $\($c.pricing.output | price)" end),
           (if near($m.cost.cacheRead; $c.pricing.cache_read | price) then empty
            else "cache read $\($m.cost.cacheRead) -> $\($c.pricing.cache_read | price)" end),
           (if near($m.cost.cacheWrite // 0; $c | cache_write_rate) then empty
            else "cache write $\($m.cost.cacheWrite // 0) -> $\($c | cache_write_rate)" end),
           (if $m.contextWindow == $c.context_window then empty
            else "context \($m.contextWindow) -> \($c.context_window)" end),
           (if $m.maxTokens == $c.max_output_tokens then empty
            else "max output \($m.maxTokens) -> \($c.max_output_tokens)" end),
           (if $m.vision == $c.supports_vision then empty
            else "vision \($m.vision) -> \($c.supports_vision)" end),
           (if $m.reasoning == $c.supports_reasoning then empty
            else "reasoning \($m.reasoning) -> \($c.supports_reasoning)" end),
           (if $m.effortLevels == (($c.reasoning // {}).effort_levels // []) then empty
            else "effort levels \($m.effortLevels | join("/")) -> \(($c.reasoning // {}).effort_levels // [] | join("/"))" end)
         ] | join("; ")) as $drift
        | { id: $m.id, status: (if $drift == "" then "up to date" else "metadata drift" end), detail: $drift }
      end
    | [.id, .status, .detail] | @tsv
  ' <<<"$catalog_json")"; then
    GLOO_SKIPPED_REASON="could not compare lib/models.nix with the catalog"
    return 0
  fi

  while IFS=$'\t' read -r id status detail; do
    [[ -n "$id" ]] || continue
    TOTAL_COUNT=$((TOTAL_COUNT + 1))
    GLOO_IDS+=("$id")
    GLOO_STATUS+=("$status")
    GLOO_DETAILS+=("$detail")
    if [[ "$status" != "up to date" ]]; then
      UPDATES_COUNT=$((UPDATES_COUNT + 1))
      OUTDATED_LINES+=("- gloo ${id#gloo-}: ${status} (${detail})")
    fi
  done <<<"$rows"
}

repeat_dash() {
  local n="$1"
  printf '%*s' "$n" '' | tr ' ' '-'
}

print_table4() {
  local h1="$1" h2="$2" h3="$3" h4="$4"
  local -n c1="$5" c2="$6" c3="$7" c4="$8"

  local w1=${#h1} w2=${#h2} w3=${#h3} w4=${#h4} i
  for (( i = 0; i < ${#c1[@]}; i++ )); do
    (( ${#c1[i]} > w1 )) && w1=${#c1[i]}
    (( ${#c2[i]} > w2 )) && w2=${#c2[i]}
    (( ${#c3[i]} > w3 )) && w3=${#c3[i]}
    (( ${#c4[i]} > w4 )) && w4=${#c4[i]}
  done

  printf '| %-*s | %-*s | %-*s | %-*s |\n' "$w1" "$h1" "$w2" "$h2" "$w3" "$h3" "$w4" "$h4"
  printf '| %s | %s | %s | %s |\n' \
    "$(repeat_dash "$w1")" \
    "$(repeat_dash "$w2")" \
    "$(repeat_dash "$w3")" \
    "$(repeat_dash "$w4")"

  for (( i = 0; i < ${#c1[@]}; i++ )); do
    printf '| %-*s | %-*s | %-*s | %-*s |\n' \
      "$w1" "${c1[i]}" \
      "$w2" "${c2[i]}" \
      "$w3" "${c3[i]}" \
      "$w4" "${c4[i]}"
  done
}

print_table3() {
  local h1="$1" h2="$2" h3="$3"
  local -n c1="$4" c2="$5" c3="$6"

  local w1=${#h1} w2=${#h2} w3=${#h3} i
  for (( i = 0; i < ${#c1[@]}; i++ )); do
    (( ${#c1[i]} > w1 )) && w1=${#c1[i]}
    (( ${#c2[i]} > w2 )) && w2=${#c2[i]}
    (( ${#c3[i]} > w3 )) && w3=${#c3[i]}
  done

  printf '| %-*s | %-*s | %-*s |\n' "$w1" "$h1" "$w2" "$h2" "$w3" "$h3"
  printf '| %s | %s | %s |\n' \
    "$(repeat_dash "$w1")" \
    "$(repeat_dash "$w2")" \
    "$(repeat_dash "$w3")"

  for (( i = 0; i < ${#c1[@]}; i++ )); do
    printf '| %-*s | %-*s | %-*s |\n' \
      "$w1" "${c1[i]}" \
      "$w2" "${c2[i]}" \
      "$w3" "${c3[i]}"
  done
}

# ── 1. Upstream pinned versions ─────────────────────────────────────────
check_component "bubblebox" \
  "$(extract_nix_version pkgs/bubblebox/default.nix)" \
  forgejo "chad/bubblebox"

check_component "hermes-agent" \
  "$(extract_flake_tag flake.nix NousResearch/hermes-agent)" \
  github "NousResearch/hermes-agent"

check_component "immich" \
  "$(extract_container_tag "$(find_bees_container immich-server.container)")" \
  github "immich-app/immich"

check_component "kaneo" \
  "$(extract_container_tag "$(find_bees_container kaneo.container)")" \
  github "usekaneo/kaneo"

check_component "kaneo-postgres" \
  "$(extract_container_tag "$(find_bees_container kaneo-postgres.container)")" \
  dockerhub "library/postgres|^[0-9]+-alpine$|-alpine" \
  major

check_component "jellyfin" \
  "$(extract_container_tag "$(find_bees_container jellyfin.container)")" \
  github "jellyfin/jellyfin" \
  major_minor

check_component "zot" \
  "$(extract_container_tag "$(find_bees_container zot.container)")" \
  github "project-zot/zot"

check_component "caddy-dns-route53" \
  "$(extract_caddy_plugin_version hosts/bees/caddy.nix github.com/caddy-dns/route53)" \
  github "caddy-dns/route53"

check_component "ha-nebula-alpine" \
  "$(extract_dockerfile_from_tag hosts/homeassistant/addons/nebula/Dockerfile)" \
  dockerhub "library/alpine|^[0-9]+\\.[0-9]+$"

check_component "ha-nebula" \
  "$(extract_dockerfile_env hosts/homeassistant/addons/nebula/Dockerfile NEBULA_VERSION)" \
  github "slackhq/nebula"

# ── 2. Private toolkit flake drift (read-only) ──────────────────────────
check_toolkit_drift

# ── 3. Bubblebox profile.lock freshness (read-only) ─────────────────────
check_bubblebox_locks

# ── 4. Gloo model catalog freshness (read-only) ─────────────────────────
check_gloo_catalog

# ── Render output ───────────────────────────────────────────────────────
print_table4 "Component" "Pinned" "Latest" "Status" \
  ROW_COMPONENTS ROW_PINNED ROW_LATEST ROW_STATUS

printf '\n### Private toolkit flake drift\n\n'
if [[ -n "$TOOLKIT_SKIPPED_REASON" ]]; then
  printf 'Skipped: %s\n' "$TOOLKIT_SKIPPED_REASON"
else
  print_table4 "Input" "Locked" "Main" "Status" \
    TK_INPUTS TK_LOCKED TK_REMOTE TK_STATUS
fi

printf '\n### Bubblebox profile.lock freshness\n\n'
if [[ -n "$BUBBLEBOX_SKIPPED_REASON" ]]; then
  printf 'Skipped: %s\n' "$BUBBLEBOX_SKIPPED_REASON"
else
  print_table4 "Profile" "Packages" "Stale" "Status" \
    BB_PROFILES BB_PKGS BB_STALE BB_STATUS
  if (( ${#BB_STALE_DETAILS[@]} > 0 )); then
    printf '\nStale bubblebox packages:\n'
    printf '%s\n' "${BB_STALE_DETAILS[@]}"
  fi
fi

printf '\n### Gloo model catalog (lib/models.nix)\n\n'
if [[ -n "$GLOO_SKIPPED_REASON" ]]; then
  printf 'Skipped: %s\n' "$GLOO_SKIPPED_REASON"
else
  print_table3 "Model" "Live status" "Detail" \
    GLOO_IDS GLOO_STATUS GLOO_DETAILS
fi

printf '\nSummary: %d checked, %d updates available, %d unreachable\n' \
  "$TOTAL_COUNT" "$UPDATES_COUNT" "$UNREACHABLE_COUNT"

if [[ "$NOTIFY_DISCORD" -eq 1 && "$UPDATES_COUNT" -gt 0 ]]; then
  title_noun="updates"
  if [[ "$UPDATES_COUNT" -eq 1 ]]; then
    title_noun="update"
  fi
  title="cn: ${UPDATES_COUNT} upstream ${title_noun} available"
  body="$(printf '%s\n' "${OUTDATED_LINES[@]}")"$'\n<https://git.crussell.io/chad/cn/actions>'
  notify_bin="$(command -v homelab-notify 2>/dev/null || echo /run/current-system/sw/bin/homelab-notify)"
  if [[ -x "$notify_bin" ]]; then
    "$notify_bin" --severity info --env-file "$DISCORD_ENV_FILE" "$title" "$body"
  else
    if [[ -z "${DISCORD_WEBHOOK_URL:-}" && -r "$DISCORD_ENV_FILE" ]]; then
      set -a
      # shellcheck disable=SC1090
      . "$DISCORD_ENV_FILE"
      set +a
    fi
    if [[ -z "${DISCORD_WEBHOOK_URL:-}" ]]; then
      echo "ERROR: DISCORD_WEBHOOK_URL not set (checked ${DISCORD_ENV_FILE})." >&2
      exit 1
    fi
    content="$(printf '📦 **%s**\n%s' "$title" "$body")"
    payload="$(jq -cn --arg c "$content" \
      '{content: ($c | if length > 1990 then .[0:1987] + "..." else . end)}')"
    curl -fsS \
      --connect-timeout 10 \
      --max-time 20 \
      -X POST \
      -H 'Content-Type: application/json' \
      --data-binary "$payload" \
      "$DISCORD_WEBHOOK_URL" >/dev/null
  fi
fi

if (( TOTAL_COUNT > 0 && UNREACHABLE_COUNT == TOTAL_COUNT )); then
  echo "ERROR: all ${TOTAL_COUNT} checks were unreachable." >&2
  exit 1
fi
