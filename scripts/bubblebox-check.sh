#!/usr/bin/env bash
# bubblebox-check.sh — shared read-only drift + update check for bubblebox hosts.
#
# Installed onto PATH as `bubblebox-check` by modules/bubblebox-host.nix on all
# hosts with `services.homelab-bubblebox.enable = true` (bee, bees, think).
#
# Used in two ways:
#   1. Directly (servers via `server-bubblebox-check.service` in
#      modules/bubblebox-host.nix): runs `bb_run_check "$@"` and exits.
#   2. Sourced (laptop wrapper
#      hosts/think/bubblebox/files/.local/bin/thinkpad-bubblebox-check):
#      imports `bb_run_check`, `bb_notify`, `bb_clear_state`, and `BB` so
#      host-specific extra checks reuse the exact same STATE_DIR, NTFY, and
#      fingerprint-deduplicated alerting helpers.
#
# Two read-only questions, both via `bubblebox plan --json` (no pulls, no store
# writes, no systemctl — it never mutates the machine):
#   1. DRIFT   `plan`           — does the live system match profile.toml + lock?
#   2. UPDATES `plan --refresh` — has CI published newer builds than the lock pins?
#
# Alert model (silent when healthy):
#   - cache unreachable → silent skip (sets BB_SKIPPED_CACHE=true)
#   - nothing to do → silent (clears previous state so recurrences alert again)
#   - drift / updates / plan failure → ONE ntfy ping per distinct fingerprint
set -euo pipefail

BB="${BUBBLEBOX_BIN:-}"
CACHE="${BUBBLEBOX_CACHE:-https://bubblebox.internal.crussell.io}"
NTFY="${BUBBLEBOX_NTFY:-https://ntfy.internal.crussell.io/homelab-alerts}"
STATE_DIR="${BUBBLEBOX_STATE_DIR:-$HOME/.local/state/bubblebox-check}"
HOST_LABEL="${BUBBLEBOX_HOST:-}"
DRIFT_SOURCE="profile.toml + lock"
DRIFT_FIX="bubblebox apply"
UPGRADE_HINT="bubblebox apply --refresh"
CACHE_SKIP_NOTE=""
DRY_RUN="${BUBBLEBOX_DRY_RUN:-false}"
NO_HEALTHY=false
BB_SKIPPED_CACHE=false

bb_usage() {
  cat <<'EOF'
Usage: bubblebox-check [OPTIONS]

Read-only bubblebox drift (`plan`) and update (`plan --refresh`) check with
fingerprint-deduplicated ntfy alerting.

Options:
  --bubblebox PATH       Path to bubblebox binary (default: auto-detect)
  --cache URL            Cache base URL (default: https://bubblebox.internal.crussell.io)
  --ntfy URL             ntfy topic URL (default: https://ntfy.internal.crussell.io/homelab-alerts)
  --state-dir DIR        Directory for alert fingerprint state
  --host LABEL           Host label for alert titles (default: uname -n)
  --drift-source TEXT    Profile source label in drift alert body
  --drift-fix TEXT       Remediation command in drift alert body
  --upgrade-hint TEXT    Upgrade instructions in updates alert body
  --cache-skip-note TEXT Optional parenthetical note when cache is unreachable
  --no-healthy           Omit final `==> healthy` banner (for wrappers with extra checks)
  --dry-run              Log alerts instead of posting to ntfy or writing state files
  -h, --help             Show this help message
EOF
}

bb_resolve_bin() {
  if [ -n "$BB" ]; then
    return 0
  fi
  if [ -x "/run/current-system/sw/bin/bubblebox" ]; then
    BB="/run/current-system/sw/bin/bubblebox"
  elif command -v bubblebox >/dev/null 2>&1; then
    BB="$(command -v bubblebox)"
  else
    BB="$HOME/.local/bin/bubblebox"
  fi
}

bb_need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "missing dependency: $1" >&2
    exit 1
  }
}

# bb_notify <key> <fingerprint> <title> <tags> <body> — once per fingerprint.
bb_notify() {
  local key="$1" fp="$2" title="$3" tags="$4" body="$5" f="$STATE_DIR/$1"
  if [ "$(cat "$f" 2>/dev/null || true)" = "$fp" ]; then
    echo "==> ${key}: already alerted for this state — silent"
    return 0
  fi
  if [ "$DRY_RUN" = true ]; then
    echo "==> DRY-RUN ALERT (${key}): ${title} [tags=${tags} fp=${fp}]"
    printf '%s\n' "$body" | sed 's/^/    /'
    return 0
  fi
  echo "==> ALERT (${key}): ${title}"
  curl -fsS -H "Title: ${title}" -H "Tags: ${tags}" -d "${body}" "$NTFY" >/dev/null
  echo "$fp" >"$f"
}

# A cleared condition forgets its fingerprint, so a recurrence pings again.
bb_clear_state() {
  if [ "$DRY_RUN" = true ]; then
    return 0
  fi
  rm -f "$STATE_DIR/$1"
}

# bb_plan_json <args...> → JSON on stdout; non-zero + stderr text on failure.
bb_plan_json() {
  local out rc=0
  out=$("$BB" -q plan --json "$@" 2>"$STATE_DIR/.stderr") || rc=$?
  # plan exits 1 when inputs are unresolved but still prints the report.
  if [ -n "$out" ] && jq -e . >/dev/null 2>&1 <<<"$out"; then
    printf '%s' "$out"
    return 0
  fi
  cat "$STATE_DIR/.stderr" >&2
  return "${rc:-1}"
}

# Human summary of a plan report (one line per section that has content).
bb_summarize() {
  jq -r '
    [ (if (.packages.update|length)>0 then "update: " + ([.packages.update[].name]|join(" ")) else empty end),
      (if (.packages.add|length)>0    then "add: "    + ([.packages.add[].name]|join(" "))    else empty end),
      (if (.packages.remove|length)>0 then "remove: " + ([.packages.remove[].name]|join(" ")) else empty end),
      (if (.unresolved|length)>0      then "UNRESOLVED: " + ([.unresolved[].package]|join(" ")) else empty end),
      (if ([.files[]|select(.action!="keep")]|length)>0 then "files: " + ([.files[]|select(.action!="keep")|"\(.action) \(.dst)"]|join(", ")) else empty end),
      (if ([.units.files[]|select(.action!="keep")]|length)>0 then "units: " + ([.units.files[]|select(.action!="keep")|"\(.action) \(.dst)"]|join(", ")) else empty end),
      (if (.units.enable|length)>0 then "enable: " + (.units.enable|join(" ")) else empty end),
      (if (.wrappers.add|length)>0 then "wrappers+: " + (.wrappers.add|join(" ")) else empty end),
      (if (.wrappers.remove|length)>0 then "wrappers-: " + (.wrappers.remove|join(" ")) else empty end)
    ] | join("\n")'
}

bb_fingerprint() {
  jq -cS '{packages, unresolved, files: [.files[]|select(.action!="keep")], units, wrappers}' | sha256sum | cut -c1-16
}

bb_parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --bubblebox)
        BB="${2:?missing value for --bubblebox}"
        shift 2
        ;;
      --cache)
        CACHE="${2:?missing value for --cache}"
        shift 2
        ;;
      --ntfy)
        NTFY="${2:?missing value for --ntfy}"
        shift 2
        ;;
      --state-dir)
        STATE_DIR="${2:?missing value for --state-dir}"
        shift 2
        ;;
      --host)
        HOST_LABEL="${2:?missing value for --host}"
        shift 2
        ;;
      --drift-source)
        DRIFT_SOURCE="${2:?missing value for --drift-source}"
        shift 2
        ;;
      --drift-fix)
        DRIFT_FIX="${2:?missing value for --drift-fix}"
        shift 2
        ;;
      --upgrade-hint)
        UPGRADE_HINT="${2:?missing value for --upgrade-hint}"
        shift 2
        ;;
      --cache-skip-note)
        CACHE_SKIP_NOTE="${2:?missing value for --cache-skip-note}"
        shift 2
        ;;
      --no-healthy)
        NO_HEALTHY=true
        shift
        ;;
      --dry-run)
        DRY_RUN=true
        shift
        ;;
      -h | --help)
        bb_usage
        exit 0
        ;;
      *)
        echo "bubblebox-check: unknown option: $1" >&2
        bb_usage >&2
        exit 2
        ;;
    esac
  done
}

bb_run_check() {
  bb_parse_args "$@"
  bb_resolve_bin

  if [ -z "$HOST_LABEL" ]; then
    HOST_LABEL="$(uname -n)"
  fi

  bb_need curl
  bb_need jq
  bb_need sha256sum
  [ -x "$BB" ] || {
    echo "missing bubblebox engine at $BB" >&2
    exit 1
  }

  mkdir -p "$STATE_DIR"

  BB_SKIPPED_CACHE=false
  if ! curl -fsS --max-time 10 -o /dev/null "${CACHE}/index/rg"; then
    BB_SKIPPED_CACHE=true
  fi
  if [ "$BB_SKIPPED_CACHE" = true ]; then
    if [ -n "$CACHE_SKIP_NOTE" ]; then
      echo "==> cache ${CACHE} unreachable — skipping (${CACHE_SKIP_NOTE})"
    else
      echo "==> cache ${CACHE} unreachable — skipping"
    fi
    return 0
  fi

  # ---- 1. drift: live system vs profile + lock -----------------------------
  local drift s body err
  if drift=$(bb_plan_json); then
    if [ "$(jq -r .changes <<<"$drift")" = true ] || [ "$(jq '.unresolved|length' <<<"$drift")" != 0 ]; then
      s=$(bb_summarize <<<"$drift")
      echo "==> drift:"
      printf '%s\n' "$s" | sed 's/^/    /'
      body="$(printf 'Live state differs from %s:\n%s\nFix: %s' "$DRIFT_SOURCE" "$s" "$DRIFT_FIX")"
      bb_notify drift "$(bb_fingerprint <<<"$drift")" "${HOST_LABEL} bubblebox: system drifted from profile" "warning" "$body"
    else
      echo "==> drift: none (at generation $(jq -r '.current_generation[0:12]' <<<"$drift"))"
      bb_clear_state drift
    fi
  else
    err=$(tail -3 "$STATE_DIR/.stderr")
    body="$(printf 'bubblebox plan errored:\n%s' "$err")"
    bb_notify plan-error "$(sha256sum <<<"$err" | cut -c1-16)" "${HOST_LABEL} bubblebox: plan failed" "x" "$body"
    exit 1
  fi
  bb_clear_state plan-error

  # ---- 2. updates: has CI published newer builds than the lock pins? -------
  local upd n upd_fp
  if upd=$(bb_plan_json --refresh); then
    n=$(jq '(.packages.update|length) + (.packages.add|length)' <<<"$upd")
    if [ "$n" != 0 ]; then
      s=$(jq -r '[.packages.update[].name, .packages.add[].name] | join(" ")' <<<"$upd")
      echo "==> updates (${n}): ${s}"
      upd_fp="$(jq -cS '{update: [.packages.update[] | {name, to}], add: [.packages.add[].name]}' <<<"$upd" | sha256sum | cut -c1-16)"
      body="$(printf 'New CI builds: %s\nTake them: %s' "$s" "$UPGRADE_HINT")"
      bb_notify updates "$upd_fp" "${HOST_LABEL} bubblebox: ${n} update(s) available" "package" "$body"
    else
      echo "==> updates: none"
      bb_clear_state updates
    fi
  else
    echo "==> plan --refresh failed (non-fatal; drift check above passed):"
    sed 's/^/    /' "$STATE_DIR/.stderr"
  fi

  if [ "$NO_HEALTHY" != true ]; then
    echo "==> healthy"
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  bb_run_check "$@"
fi
