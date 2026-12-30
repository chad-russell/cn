# Wrapper around `bubblebox check --json` that handles fingerprint-deduplicated
# Discord #infra alerting via `homelab-notify`.
{
  config,
  lib,
  pkgs,
  bubblebox,
}:
let
  hostname = config.networking.hostName;
  notifyBin = config.homelab.notifyBin or "/run/current-system/sw/bin/homelab-notify";
in
{
  name,
  system ? false,
  preSnippet ? "",
  profilePath,
  stateDirDefault,
  driftSource,
  driftFix,
  upgradeHint,
}:
pkgs.writeShellScript name ''
  set -euo pipefail

  ${preSnippet}

  if [ ! -r "${profilePath}" ]; then
    echo "==> ${profilePath} not linked — skipping"
    exit 0
  fi

  JQ="${pkgs.jq}/bin/jq"
  STATE_DIR="''${BUBBLEBOX_STATE_DIR:-${stateDirDefault}}"
  DRY_RUN=false
  JSON_MODE=false
  PASSTHROUGH=()

  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run)
        DRY_RUN=true
        PASSTHROUGH+=("$1")
        ;;
      --json)
        JSON_MODE=true
        ;;
      *)
        PASSTHROUGH+=("$1")
        ;;
    esac
    shift
  done

  json_out="$("${bubblebox}/bin/bubblebox" ${lib.optionalString system "--system "}check \
    --json \
    --host "${hostname}" \
    --state-dir "$STATE_DIR" \
    --drift-source "${driftSource}" \
    --drift-fix "${driftFix}" \
    --upgrade-hint "${upgradeHint}" \
    "''${PASSTHROUGH[@]}")"

  if [ "$JSON_MODE" = true ]; then
    printf '%s\n' "$json_out"
    exit 0
  fi

  skipped="$("$JQ" -r '.skipped_cache // false' <<<"$json_out")"
  if [ "$skipped" = "true" ]; then
    echo "==> bubblebox cache unreachable — skipping"
    exit 0
  fi

  notify_dedup() {
    local key="$1" fp="$2" severity="$3" title="$4" body="$5"
    local sf="$STATE_DIR/$key"
    if [ "$DRY_RUN" = true ]; then
      echo "==> DRY-RUN ALERT ($key): $title [severity=$severity fp=$fp]"
      printf '%s\n' "$body" | sed 's/^/    /'
      return 0
    fi
    mkdir -p "$STATE_DIR"
    if [ -r "$sf" ] && [ "$(cat "$sf")" = "$fp" ]; then
      echo "==> $key: alert already sent for fingerprint $fp"
      return 0
    fi
    if "${notifyBin}" --severity "$severity" "$title" "$body"; then
      printf '%s' "$fp" >"$sf"
    else
      echo "warn: failed to post Discord alert for $key" >&2
    fi
  }

  clear_state() {
    [ "$DRY_RUN" = true ] && return 0
    rm -f "$STATE_DIR/$1"
  }

  has_drift="$("$JQ" -r '.drift // false' <<<"$json_out")"
  if [ "$has_drift" = "true" ]; then
    drift_fp="$("$JQ" -r '(.alerts[] | select(.key == "drift") | .fingerprint) // .drift_fingerprint // "drift"' <<<"$json_out")"
    drift_title="$("$JQ" -r '(.alerts[] | select(.key == "drift") | .title) // "${hostname} bubblebox: drift detected"' <<<"$json_out")"
    echo "==> drift detected: $drift_title"
    notify_dedup drift "$drift_fp" warn "$drift_title" \
      "Source: ${driftSource}
  Fix: ${driftFix}"
  else
    echo "==> drift: clean"
    clear_state drift
  fi

  upd_count="$("$JQ" -r '.updates_available // 0' <<<"$json_out")"
  if [ "$upd_count" -gt 0 ]; then
    upd_fp="$("$JQ" -r '(.alerts[] | select(.key == "updates") | .fingerprint) // .updates_fingerprint // "updates"' <<<"$json_out")"
    upd_title="$("$JQ" -r '(.alerts[] | select(.key == "updates") | .title) // "${hostname} bubblebox: updates available"' <<<"$json_out")"
    upd_list="$("$JQ" -r '(.updates // []) | join(", ")' <<<"$json_out")"
    echo "==> updates ($upd_count): $upd_list"
    notify_dedup updates "$upd_fp" info "$upd_title" \
      "Packages: $upd_list
  Upgrade: ${upgradeHint}"
  else
    echo "==> updates: none"
    clear_state updates
  fi
''
