#!/usr/bin/env bash
# End-to-end restic restore drill & SQLite integrity verification.
#
# Restores SQLite databases (along with any -wal/-shm siblings) from the latest
# restic snapshot into an ephemeral mode-0700 directory and runs
# `PRAGMA integrity_check` on every restored SQLite database.
#
# Usage (run as root on bees, bee, or think — needs /run/agenix/restic-*):
#   sudo ./scripts/verify-restic-restore.sh [--repo nas|s3] [--snapshot ID]
#   sudo ./scripts/verify-restic-restore.sh --repo s3 --notify-discord
#
# Options:
#   --repo nas|s3          Backup repo to verify (default: nas if /mnt/backups/<host>
#                          exists, otherwise s3)
#   --host NAME            Host repo subdirectory (default: local hostname)
#   --snapshot ID          Snapshot ID to restore (default: latest)
#   --s3-bucket BUCKET     S3 bucket name (default: crussell-restic-backups)
#   --s3-region REGION     S3 region (default: us-east-2)
#   --password-file PATH   Restic password file (default: /run/agenix/restic-password)
#   --s3-env-file PATH     S3 credentials env file (default: /run/agenix/restic-s3-credentials)
#   --notify-discord       Post a Discord #infra alert on failure (silent on pass)
#   -h, --help             Show this help text

set -euo pipefail

REPO_KIND=""
TARGET_HOST="$(hostname 2>/dev/null || cat /proc/sys/kernel/hostname)"
SNAPSHOT="latest"
S3_BUCKET="crussell-restic-backups"
S3_REGION="us-east-2"
PASSWORD_FILE="/run/agenix/restic-password"
S3_ENV_FILE="/run/agenix/restic-s3-credentials"
NOTIFY_DISCORD=0

usage() {
  sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      [[ $# -ge 2 ]] || { echo "ERROR: --repo requires a value (nas|s3)" >&2; exit 2; }
      REPO_KIND="$2"
      shift 2
      ;;
    --repo=*)
      REPO_KIND="${1#*=}"
      shift
      ;;
    --host)
      [[ $# -ge 2 ]] || { echo "ERROR: --host requires a value" >&2; exit 2; }
      TARGET_HOST="$2"
      shift 2
      ;;
    --host=*)
      TARGET_HOST="${1#*=}"
      shift
      ;;
    --snapshot)
      [[ $# -ge 2 ]] || { echo "ERROR: --snapshot requires a value" >&2; exit 2; }
      SNAPSHOT="$2"
      shift 2
      ;;
    --snapshot=*)
      SNAPSHOT="${1#*=}"
      shift
      ;;
    --s3-bucket)
      [[ $# -ge 2 ]] || { echo "ERROR: --s3-bucket requires a value" >&2; exit 2; }
      S3_BUCKET="$2"
      shift 2
      ;;
    --s3-region)
      [[ $# -ge 2 ]] || { echo "ERROR: --s3-region requires a value" >&2; exit 2; }
      S3_REGION="$2"
      shift 2
      ;;
    --password-file)
      [[ $# -ge 2 ]] || { echo "ERROR: --password-file requires a value" >&2; exit 2; }
      PASSWORD_FILE="$2"
      shift 2
      ;;
    --s3-env-file)
      [[ $# -ge 2 ]] || { echo "ERROR: --s3-env-file requires a value" >&2; exit 2; }
      S3_ENV_FILE="$2"
      shift 2
      ;;
    --notify-discord)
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

for cmd in restic sqlite3 jq head stat; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    echo "Run via: nix develop -c sudo ./scripts/verify-restic-restore.sh (or ensure restic/sqlite3/jq are installed)" >&2
    exit 1
  fi
done

if [[ -z "$REPO_KIND" ]]; then
  if [[ -d "/mnt/backups/${TARGET_HOST}" ]]; then
    REPO_KIND="nas"
  else
    REPO_KIND="s3"
  fi
fi

if [[ ! -r "$PASSWORD_FILE" ]]; then
  echo "ERROR: restic password file not readable: $PASSWORD_FILE (run with sudo)" >&2
  exit 1
fi

case "$REPO_KIND" in
  nas)
    RESTIC_REPOSITORY="/mnt/backups/${TARGET_HOST}"
    ;;
  s3)
    RESTIC_REPOSITORY="s3:https://s3.${S3_REGION}.amazonaws.com/${S3_BUCKET}/${TARGET_HOST}"
    if [[ ! -r "$S3_ENV_FILE" ]]; then
      echo "ERROR: S3 credentials file not readable: $S3_ENV_FILE (run with sudo)" >&2
      exit 1
    fi
    set -a
    # shellcheck disable=SC1090
    source "$S3_ENV_FILE"
    set +a
    ;;
  *)
    echo "ERROR: --repo must be 'nas' or 's3' (got '$REPO_KIND')" >&2
    exit 2
    ;;
esac

export RESTIC_REPOSITORY
export RESTIC_PASSWORD_FILE="$PASSWORD_FILE"

notify_failure() {
  local msg="$1"
  if [[ "$NOTIFY_DISCORD" -eq 1 ]] && command -v homelab-notify >/dev/null 2>&1; then
    homelab-notify --severity error \
      "Restic restore drill FAILED on ${TARGET_HOST} (${REPO_KIND})" \
      "$msg" >/dev/null 2>&1 || true
  fi
}

echo "==> Resolving snapshot '${SNAPSHOT}' in ${REPO_KIND} repo (${RESTIC_REPOSITORY})..."
SNAP_JSON="$(restic snapshots --json 2>/dev/null)" || {
  notify_failure "Failed to list snapshots in ${REPO_KIND} repo"
  echo "ERROR: failed to query snapshots from ${RESTIC_REPOSITORY}" >&2
  exit 1
}

if [[ "$SNAPSHOT" == "latest" ]]; then
  SNAP_ID="$(printf '%s' "$SNAP_JSON" | jq -r 'sort_by(.time) | last | .short_id // empty')"
  SNAP_TIME="$(printf '%s' "$SNAP_JSON" | jq -r 'sort_by(.time) | last | .time // empty')"
else
  SNAP_ID="$(printf '%s' "$SNAP_JSON" | jq -r --arg s "$SNAPSHOT" '.[] | select(.id == $s or .short_id == $s) | .short_id' | head -n1)"
  SNAP_TIME="$(printf '%s' "$SNAP_JSON" | jq -r --arg s "$SNAPSHOT" '.[] | select(.id == $s or .short_id == $s) | .time' | head -n1)"
fi

if [[ -z "$SNAP_ID" ]]; then
  notify_failure "Snapshot '${SNAPSHOT}' not found in ${REPO_KIND} repo"
  echo "ERROR: snapshot '${SNAPSHOT}' not found in ${RESTIC_REPOSITORY}" >&2
  exit 1
fi
echo "    snapshot: ${SNAP_ID} (${SNAP_TIME})"

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/restic-restore-drill.XXXXXX")"
chmod 0700 "$WORKDIR"
cleanup() {
  rm -rf "$WORKDIR"
}
trap cleanup EXIT

echo "==> Discovering SQLite databases in snapshot ${SNAP_ID}..."
# Check the pipeline before consuming its output: restic can fail mid-listing.
if ! restic ls --json "$SNAP_ID" \
    | jq -r 'select(.struct_type == "node" and .type == "file")
             | .path | select(endswith(".db") or endswith(".sqlite") or endswith(".sqlite3"))' \
    | sort -u >"$WORKDIR/candidates"; then
  notify_failure "Failed to list databases in snapshot ${SNAP_ID}"
  echo "ERROR: failed to list databases in snapshot ${SNAP_ID}" >&2
  exit 1
fi
mapfile -t DB_CANDIDATES <"$WORKDIR/candidates"
if [[ ${#DB_CANDIDATES[@]} -eq 0 ]]; then
  notify_failure "No SQLite candidates in snapshot ${SNAP_ID}"
  echo "ERROR: no *.db/*.sqlite/*.sqlite3 files found in snapshot ${SNAP_ID}" >&2
  exit 1
fi
echo "    found ${#DB_CANDIDATES[@]} candidate file(s)"

declare -a INCLUDE_ARGS=()
for p in "${DB_CANDIDATES[@]}"; do
  INCLUDE_ARGS+=(--include "$p" --include "${p}-wal" --include "${p}-shm")
done

echo "==> Restoring candidate databases (+ WAL/SHM siblings) to ephemeral directory..."
if ! restic restore "$SNAP_ID" --target "$WORKDIR" "${INCLUDE_ARGS[@]}" >/dev/null; then
  notify_failure "restic restore failed for snapshot ${SNAP_ID}"
  echo "ERROR: restic restore failed for snapshot ${SNAP_ID}" >&2
  exit 1
fi

echo ""
printf '%-58s %10s %-5s %s\n' "DATABASE" "SIZE" "WAL" "INTEGRITY"
printf '%-58s %10s %-5s %s\n' "----------------------------------------------------------" "----------" "-----" "---------"

checked=0
skipped=0
failed=0
declare -a FAILURES=()

for rel in "${DB_CANDIDATES[@]}"; do
  restored="${WORKDIR}${rel}"
  if [[ ! -f "$restored" ]]; then
    continue
  fi

  # Only check genuine SQLite 3 files (magic header: "SQLite format 3\0").
  magic="$(head -c 15 "$restored" 2>/dev/null | tr -d '\0' || true)"
  if [[ "$magic" != "SQLite format 3" ]]; then
    skipped=$((skipped + 1))
    continue
  fi

  checked=$((checked + 1))
  size="$(stat -c%s "$restored")"
  wal="no"
  if [[ -f "${restored}-wal" && -s "${restored}-wal" ]]; then
    wal="yes"
  fi

  res="$(sqlite3 "$restored" "PRAGMA integrity_check;" 2>&1 || true)"
  if [[ "$res" == "ok" ]]; then
    printf '%-58s %10s %-5s %s\n' "$rel" "${size}B" "$wal" "OK"
  else
    failed=$((failed + 1))
    first_line="$(printf '%s' "$res" | head -n1)"
    FAILURES+=("${rel}: ${first_line}")
    printf '%-58s %10s %-5s %s\n' "$rel" "${size}B" "$wal" "FAIL (${first_line})"
  fi
done

echo ""
echo "Summary: snapshot=${SNAP_ID} repo=${REPO_KIND} checked=${checked} skipped_non_sqlite=${skipped} failed=${failed}"

if [[ "$checked" -eq 0 ]]; then
  notify_failure "Restored 0 valid SQLite databases from snapshot ${SNAP_ID}"
  echo "ERROR: 0 valid SQLite databases were checked (expected at least 1)" >&2
  exit 1
fi

if [[ "$failed" -gt 0 ]]; then
  fail_summary="$(printf '%s; ' "${FAILURES[@]}")"
  notify_failure "SQLite integrity_check failed (${failed}/${checked}) in snapshot ${SNAP_ID}: ${fail_summary%; }"
  echo "ERROR: ${failed} SQLite database(s) failed PRAGMA integrity_check" >&2
  exit 1
fi

echo "All ${checked} restored SQLite database(s) passed PRAGMA integrity_check."
