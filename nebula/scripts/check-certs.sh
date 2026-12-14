#!/usr/bin/env bash
# Audit expiry dates for all Nebula certificates in nebula/pki/.
#
# Read-only: prints a sorted expiry table (soonest-expiring first) for every
# nebula/pki/*.crt file, including non-NixOS devices such as phone.crt and
# homeassistant.crt, and exits non-zero if any cert expires within the warning
# threshold.
#
# Usage:
#   nix develop -c ./nebula/scripts/check-certs.sh [--warn-days N] [--ca-warn-days N]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKI_DIR="${SCRIPT_DIR}/../pki"
WARN_DAYS=45
CA_WARN_DAYS=90

usage() {
  cat <<'EOF'
Usage: check-certs.sh [--warn-days N] [--ca-warn-days N] [--pki-dir DIR]

Audit expiry dates for all Nebula certificates (*.crt) in nebula/pki/.
Exits 0 when every certificate is above its threshold, 1 otherwise.

Options:
  --warn-days N      Host certificate warning threshold in days (default: 45)
  --ca-warn-days N   CA certificate warning threshold in days (default: 90)
  --pki-dir DIR      Directory containing *.crt files (default: nebula/pki)
  -h, --help         Show this help text
EOF
}

is_non_neg_int() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --warn-days)
      [[ $# -ge 2 ]] || { echo "ERROR: --warn-days requires a value" >&2; exit 2; }
      WARN_DAYS="$2"
      shift 2
      ;;
    --warn-days=*)
      WARN_DAYS="${1#*=}"
      shift
      ;;
    --ca-warn-days)
      [[ $# -ge 2 ]] || { echo "ERROR: --ca-warn-days requires a value" >&2; exit 2; }
      CA_WARN_DAYS="$2"
      shift 2
      ;;
    --ca-warn-days=*)
      CA_WARN_DAYS="${1#*=}"
      shift
      ;;
    --pki-dir)
      [[ $# -ge 2 ]] || { echo "ERROR: --pki-dir requires a value" >&2; exit 2; }
      PKI_DIR="$2"
      shift 2
      ;;
    --pki-dir=*)
      PKI_DIR="${1#*=}"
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

if ! is_non_neg_int "$WARN_DAYS"; then
  echo "ERROR: --warn-days must be a non-negative integer (got '$WARN_DAYS')" >&2
  exit 2
fi
if ! is_non_neg_int "$CA_WARN_DAYS"; then
  echo "ERROR: --ca-warn-days must be a non-negative integer (got '$CA_WARN_DAYS')" >&2
  exit 2
fi

for cmd in nebula-cert jq date sort; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    echo "Run inside a Nix dev shell: nix develop -c ./nebula/scripts/check-certs.sh" >&2
    exit 1
  fi
done

if [[ ! -d "$PKI_DIR" ]]; then
  echo "ERROR: PKI directory not found: $PKI_DIR" >&2
  exit 1
fi

shopt -s nullglob
cert_files=("$PKI_DIR"/*.crt)
shopt -u nullglob

if [[ ${#cert_files[@]} -eq 0 ]]; then
  echo "ERROR: no *.crt files found in $PKI_DIR" >&2
  exit 1
fi

now=$(date +%s)
failed=0
rows=()

for cert_path in "${cert_files[@]}"; do
  filename="$(basename "$cert_path")"
  if ! json=$(nebula-cert print -json -path "$cert_path" 2>/dev/null); then
    rows+=("-999999"$'\t'"$filename"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"ERROR")
    failed=1
    continue
  fi

  parsed=$(printf '%s\n' "$json" | jq -r '
    (if type == "array" then . else [.] end)[]
    | [
        (.details.name // "unknown"),
        (if .details.isCa then "ca" else "host" end),
        ((.details.networks // []) | if length > 0 then join(",") else "-" end),
        (.details.notAfter // "")
      ]
    | @tsv
  ' 2>/dev/null || true)

  if [[ -z "$parsed" ]]; then
    rows+=("-999999"$'\t'"$filename"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"ERROR")
    failed=1
    continue
  fi

  while IFS=$'\t' read -r name role ips not_after; do
    if [[ -z "$not_after" ]] || ! exp=$(date -d "$not_after" +%s 2>/dev/null); then
      rows+=("-999999"$'\t'"$filename"$'\t'"$name"$'\t'"$role"$'\t'"$ips"$'\t'"-"$'\t'"-"$'\t'"ERROR")
      failed=1
      continue
    fi

    days=$(( (exp - now) / 86400 ))
    exp_date=$(date -d "@$exp" +%Y-%m-%d)
    threshold="$WARN_DAYS"
    if [[ "$role" == "ca" ]]; then
      threshold="$CA_WARN_DAYS"
    fi

    if [[ "$exp" -le "$now" ]]; then
      status="EXPIRED"
      failed=1
    elif [[ "$days" -lt "$threshold" ]]; then
      status="WARN(<${threshold}d)"
      failed=1
    else
      status="OK"
    fi

    rows+=("${days}"$'\t'"$filename"$'\t'"$name"$'\t'"$role"$'\t'"$ips"$'\t'"$exp_date"$'\t'"${days}d"$'\t'"$status")
  done <<< "$parsed"
done

printf '%-24s %-20s %-5s %-15s %-12s %7s  %s\n' \
  "FILE" "NAME" "ROLE" "NETWORKS" "EXPIRES" "LEFT" "STATUS"
printf '%-24s %-20s %-5s %-15s %-12s %7s  %s\n' \
  "------------------------" "--------------------" "-----" "---------------" "------------" "-------" "------"

while IFS=$'\t' read -r _sort_key filename name role ips exp_date left status; do
  printf '%-24s %-20s %-5s %-15s %-12s %7s  %s\n' \
    "$filename" "$name" "$role" "$ips" "$exp_date" "$left" "$status"
done < <(printf '%s\n' "${rows[@]}" | sort -t $'\t' -k1,1n -k2,2)

if [[ "$failed" -ne 0 ]]; then
  echo "" >&2
  echo "ALERT: one or more Nebula certificates are expired, invalid, or within threshold (host <${WARN_DAYS}d, CA <${CA_WARN_DAYS}d)." >&2
  exit 1
fi
