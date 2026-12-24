#!/usr/bin/env bash
# Automated repository hygiene checks (run by .forgejo/workflows/ci.yml).
# Run locally: nix develop -c ./scripts/check-repo.sh
# Structural checks live in scripts/repo_checks/; this shell drives the external tools.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

for cmd in git just nebula-cert python3 shellcheck; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    echo "Run via: nix develop -c ./scripts/check-repo.sh" >&2
    exit 1
  fi
done

echo "==> Running structural repo hygiene checks..."
python3 -B -m scripts.repo_checks

echo "==> Testing repo checks against temporary fixtures..."
python3 -B -m unittest scripts.tests.test_repo_checks

echo "==> Running Python syntax check (py_compile) on tracked *.py files..."
mapfile -t py_files < <(git ls-files '*.py')
if [[ ${#py_files[@]} -gt 0 ]]; then
  py_cache_dir="$(mktemp -d)"
  trap 'rm -rf "$py_cache_dir"' EXIT
  PYTHONPYCACHEPREFIX="$py_cache_dir" python3 -m py_compile "${py_files[@]}"
  echo "    python: ${#py_files[@]} scripts compiled cleanly"
fi

echo "==> Running shellcheck -S warning on repo shell scripts..."
shopt -s nullglob
scripts=(
  scripts/*.sh
  scripts/tests/*.sh
  scripts/tests/stub/podman
  nebula/scripts/*.sh
  hosts/homeassistant/scripts/*.sh
  hosts/think/wycliffe-vpn/connect.sh
)
for bin_script in hosts/think/bubblebox/files/.local/bin/*; do
  [[ -f "$bin_script" ]] || continue
  if head -c 256 "$bin_script" | tr -d '\0' | awk 'NR==1 && /^#!.*(\/|[[:space:]])(ba|da|k)?sh([[:space:]]|$)/ {found=1} END {exit !found}'; then
    scripts+=("$bin_script")
  fi
done
if [[ ${#scripts[@]} -eq 0 ]]; then
  echo "ERROR: no shell scripts matched for shellcheck" >&2
  exit 1
fi
shellcheck -S warning "${scripts[@]}"
echo "    shellcheck: ${#scripts[@]} scripts passed (-S warning)"

echo "==> Validating Justfiles..."
just --justfile hosts/think/Justfile --list >/dev/null
echo "    just: hosts/think/Justfile parsed cleanly"

echo "==> Testing scripts/podman-images.sh against the stub podman..."
# The rig refuses to run unless the stub is the `podman` on PATH, so this can
# never reach a real storage. Show everything on failure, the summary on success.
rig_log="$(mktemp)"
trap 'rm -rf -- "${rig_log:?}" ${py_cache_dir:+"$py_cache_dir"}' EXIT
if scripts/tests/podman-images.sh scripts/podman-images.sh >"$rig_log" 2>&1; then
  echo "    podman-images: $(grep -c '^  ok ' "$rig_log") checks passed against the stub"
else
  cat "$rig_log" >&2
  echo "ERROR: the podman-images rig failed (scripts/tests/podman-images.sh)" >&2
  exit 1
fi

echo "All repo checks passed."
