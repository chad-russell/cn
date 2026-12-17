#!/usr/bin/env bash
# Renew Nebula host certificates in nebula/pki/ using the encrypted CA key.
#
# Dry-run by default: prints the renewal plan (preserving each cert's networks,
# groups, and unsafeNetworks) without modifying any files. Pass --apply to
# decrypt ca.key.age into a mode-0700 temp dir, re-sign the selected host
# cert(s) with fresh keypairs, verify against ca.crt, encrypt each private key
# to the recipients in nebula/pki/secrets.nix, and atomically replace the repo
# files. Plaintext keys never touch nebula/pki/.
#
# Usage:
#   nix develop -c ./nebula/scripts/renew-certs.sh [options]
#
# Examples:
#   nix develop -c ./nebula/scripts/renew-certs.sh
#   nix develop -c ./nebula/scripts/renew-certs.sh --only bees --name bees --groups servers
#   nix develop -c ./nebula/scripts/renew-certs.sh --apply

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKI_DIR="${SCRIPT_DIR}/../pki"
IDENTITY="${HOME}/.ssh/id_ed25519"
DURATION="8760h"
APPLY=0
OVERRIDE_NAME=""
OVERRIDE_GROUPS=""
declare -a ONLY_STEMS=()

usage() {
  cat <<'EOF'
Usage: renew-certs.sh [options]

Renew one or more Nebula host certificates in nebula/pki/.
Runs in dry-run mode by default; pass --apply to actually re-sign and write files.

Options:
  --apply              Actually decrypt ca.key.age, re-sign, and overwrite files
  --only STEM          Renew only nebula/pki/<STEM>.crt (repeatable)
  --name NAME          Override cert CN (only valid with a single --only STEM)
  --groups GROUPS      Override comma-separated groups (only valid with a single --only STEM)
  --duration DUR       Validity duration passed to nebula-cert sign (default: 8760h)
  --identity PATH      SSH/age identity file to decrypt ca.key.age (default: ~/.ssh/id_ed25519)
  --pki-dir DIR        PKI directory (default: nebula/pki)
  -h, --help           Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply)
      APPLY=1
      shift
      ;;
    --only)
      [[ $# -ge 2 ]] || { echo "ERROR: --only requires a value" >&2; exit 2; }
      ONLY_STEMS+=("${2%.crt}")
      shift 2
      ;;
    --only=*)
      ONLY_STEMS+=("${1#*=}")
      shift
      ;;
    --name)
      [[ $# -ge 2 ]] || { echo "ERROR: --name requires a value" >&2; exit 2; }
      OVERRIDE_NAME="$2"
      shift 2
      ;;
    --name=*)
      OVERRIDE_NAME="${1#*=}"
      shift
      ;;
    --groups)
      [[ $# -ge 2 ]] || { echo "ERROR: --groups requires a value" >&2; exit 2; }
      OVERRIDE_GROUPS="$2"
      shift 2
      ;;
    --groups=*)
      OVERRIDE_GROUPS="${1#*=}"
      shift
      ;;
    --duration)
      [[ $# -ge 2 ]] || { echo "ERROR: --duration requires a value" >&2; exit 2; }
      DURATION="$2"
      shift 2
      ;;
    --duration=*)
      DURATION="${1#*=}"
      shift
      ;;
    --identity)
      [[ $# -ge 2 ]] || { echo "ERROR: --identity requires a value" >&2; exit 2; }
      IDENTITY="$2"
      shift 2
      ;;
    --identity=*)
      IDENTITY="${1#*=}"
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

if [[ -n "$OVERRIDE_NAME" || -n "$OVERRIDE_GROUPS" ]] && [[ ${#ONLY_STEMS[@]} -ne 1 ]]; then
  echo "ERROR: --name and --groups require exactly one --only <stem>" >&2
  exit 2
fi

for cmd in age jq nebula-cert nix; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    echo "Run inside a Nix dev shell: nix develop -c ./nebula/scripts/renew-certs.sh" >&2
    exit 1
  fi
done

CA_CRT="${PKI_DIR}/ca.crt"
CA_KEY_AGE="${PKI_DIR}/ca.key.age"
SECRETS_NIX="${PKI_DIR}/secrets.nix"

for req in "$CA_CRT" "$CA_KEY_AGE" "$SECRETS_NIX"; do
  if [[ ! -f "$req" ]]; then
    echo "ERROR: required PKI file missing: $req" >&2
    exit 1
  fi
done

RECIPIENTS_JSON="$(nix eval --json --impure --expr "import ${SECRETS_NIX}")"

declare -a TARGETS=()
if [[ ${#ONLY_STEMS[@]} -gt 0 ]]; then
  for stem in "${ONLY_STEMS[@]}"; do
    if [[ "$stem" == "ca" ]]; then
      echo "ERROR: refusing to renew CA cert with host renewal script" >&2
      exit 2
    fi
    crt="${PKI_DIR}/${stem}.crt"
    if [[ ! -f "$crt" ]]; then
      echo "ERROR: certificate not found: $crt" >&2
      exit 1
    fi
    TARGETS+=("$crt")
  done
else
  shopt -s nullglob
  for crt in "${PKI_DIR}"/*.crt; do
    [[ "$(basename "$crt")" == "ca.crt" ]] && continue
    TARGETS+=("$crt")
  done
  shopt -u nullglob
fi

if [[ ${#TARGETS[@]} -eq 0 ]]; then
  echo "ERROR: no host certificates selected in $PKI_DIR" >&2
  exit 1
fi

WORKDIR=""
cleanup() {
  if [[ -n "$WORKDIR" && -d "$WORKDIR" ]]; then
    rm -rf "$WORKDIR"
  fi
}
trap cleanup EXIT

if [[ "$APPLY" -eq 1 ]]; then
  if [[ ! -r "$IDENTITY" ]]; then
    echo "ERROR: age/SSH identity not readable: $IDENTITY" >&2
    exit 1
  fi
  WORKDIR="$(mktemp -d)"
  chmod 0700 "$WORKDIR"
  age -d -i "$IDENTITY" -o "${WORKDIR}/ca.key" "$CA_KEY_AGE"
  chmod 0600 "${WORKDIR}/ca.key"
fi

if [[ "$APPLY" -eq 0 ]]; then
  echo "DRY RUN — no files will be modified (pass --apply to execute)"
  echo "Duration: ${DURATION}"
  echo ""
fi

printf '%-20s %-20s %-15s %-22s %-18s\n' "FILE" "NAME" "NETWORKS" "GROUPS" "UNSAFE_NETWORKS"
printf '%-20s %-20s %-15s %-22s %-18s\n' "--------------------" "--------------------" "---------------" "----------------------" "------------------"

declare -a RENEWED_STEMS=()

for crt in "${TARGETS[@]}"; do
  stem="$(basename "$crt" .crt)"
  json="$(nebula-cert print -json -path "$crt")"

  is_ca="$(printf '%s\n' "$json" | jq -r '(if type == "array" then .[0] else . end).details.isCa // false')"
  if [[ "$is_ca" == "true" ]]; then
    echo "SKIP: $crt is a CA certificate" >&2
    continue
  fi

  name="$(printf '%s\n' "$json" | jq -r '(if type == "array" then .[0] else . end).details.name')"
  networks="$(printf '%s\n' "$json" | jq -r '((if type == "array" then .[0] else . end).details.networks // []) | join(",")')"
  groups="$(printf '%s\n' "$json" | jq -r '((if type == "array" then .[0] else . end).details.groups // []) | join(",")')"
  unsafe="$(printf '%s\n' "$json" | jq -r '((if type == "array" then .[0] else . end).details.unsafeNetworks // []) | join(",")')"

  [[ -n "$OVERRIDE_NAME" ]] && name="$OVERRIDE_NAME"
  [[ -n "$OVERRIDE_GROUPS" ]] && groups="$OVERRIDE_GROUPS"

  if [[ -z "$name" || -z "$networks" ]]; then
    echo "ERROR: could not parse name/networks from $crt" >&2
    exit 1
  fi

  printf '%-20s %-20s %-15s %-22s %-18s\n' \
    "${stem}.crt" "$name" "$networks" "${groups:--}" "${unsafe:--}"

  if [[ "$APPLY" -eq 1 ]]; then
    out_crt="${WORKDIR}/${stem}.crt"
    out_key="${WORKDIR}/${stem}.key"
    out_age="${WORKDIR}/${stem}.key.age"

    sign_args=(
      -ca-crt "$CA_CRT"
      -ca-key "${WORKDIR}/ca.key"
      -name "$name"
      -networks "$networks"
      -duration "$DURATION"
      -out-crt "$out_crt"
      -out-key "$out_key"
    )
    [[ -n "$groups" ]] && sign_args+=(-groups "$groups")
    [[ -n "$unsafe" ]] && sign_args+=(-unsafe-networks "$unsafe")

    mapfile -t key_recipients < <(
      printf '%s' "$RECIPIENTS_JSON" | jq -r --arg k "${stem}.key.age" '.[$k].publicKeys[]? // empty'
    )
    if [[ ${#key_recipients[@]} -eq 0 ]]; then
      echo "ERROR: no recipients found for ${stem}.key.age in $SECRETS_NIX" >&2
      exit 1
    fi
    age_args=()
    for r in "${key_recipients[@]}"; do
      age_args+=(-r "$r")
    done

    nebula-cert sign "${sign_args[@]}"
    nebula-cert verify -ca "$CA_CRT" -crt "$out_crt"
    age "${age_args[@]}" -o "$out_age" "$out_key"
    rm -f "$out_key"

    mv "$out_crt" "${PKI_DIR}/${stem}.crt"
    mv "$out_age" "${PKI_DIR}/${stem}.key.age"
    RENEWED_STEMS+=("$stem")
  fi
done

if [[ "$APPLY" -eq 1 ]]; then
  echo ""
  echo "Renewed ${#RENEWED_STEMS[@]} certificate(s): ${RENEWED_STEMS[*]}"
  echo ""
  echo "Next steps:"
  echo "  1. Verify repo PKI: nix develop -c ./nebula/scripts/check-certs.sh && nix develop -c ./scripts/check-repo.sh"
  echo "  2. Commit and open a PR — NixOS hosts (bee, bees, nas, gateway) roll out automatically via agenix + deploy.yml; rebuild think locally with \`sudo nixos-rebuild switch --flake .#think\`"
  echo "  3. Non-NixOS clients (manual update):"
  echo "     - phone: update nebula/configs/phone.yaml.age and re-import on mobile"
  echo "     - homeassistant: update HAOS Nebula add-on config (hosts/homeassistant/README.md)"
fi
