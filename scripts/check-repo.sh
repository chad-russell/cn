#!/usr/bin/env bash
# Automated repository hygiene checks (run by .forgejo/workflows/ci.yml).
#
# Checks:
#   1. Secrets parity: every secrets/*.age file is registered in
#      secrets/secrets.nix AND documented in secrets/README.md (no missing
#      or phantom entries in either file).
#   2. Bubblebox profile integrity: profile.toml and profile.lock parse as
#      valid TOML and every [[files]] / [[units]] entry resolves to an
#      existing path under files/ or units/.
#   3. ShellCheck (error severity) passes on scripts/*.sh,
#      nebula/scripts/*.sh, and hosts/homeassistant/scripts/*.sh.
#
# Invoke locally:
#   nix shell nixpkgs#python3 nixpkgs#shellcheck -c ./scripts/check-repo.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

for cmd in python3 shellcheck; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    echo "Run via: nix shell nixpkgs#python3 nixpkgs#shellcheck -c ./scripts/check-repo.sh" >&2
    exit 1
  fi
done

echo "==> Checking secrets parity & bubblebox profile integrity..."
python3 - "$REPO_ROOT" <<'PY'
import pathlib
import re
import sys
import tomllib

root = pathlib.Path(sys.argv[1])
errors: list[str] = []

# ── 1. Secrets parity ────────────────────────────────────────────────
secrets_dir = root / "secrets"
disk_secrets = {p.name for p in secrets_dir.glob("*.age")}

secrets_nix_text = (secrets_dir / "secrets.nix").read_text(encoding="utf-8")
nix_secrets: set[str] = set()
for line in secrets_nix_text.splitlines():
    code = line.split("#", 1)[0]
    for match in re.finditer(r'"([^"]+\.age)"\s*\.\s*publicKeys\b', code):
        nix_secrets.add(match.group(1))

readme_text = (secrets_dir / "README.md").read_text(encoding="utf-8")
readme_secrets: set[str] = set()
in_inventory = False
for line in readme_text.splitlines():
    if re.match(r"^##\s+Inventory\b", line):
        in_inventory = True
        continue
    if in_inventory and line.startswith("## "):
        break
    if not in_inventory or not line.lstrip().startswith("|"):
        continue
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if not cells or cells[0].startswith("---") or cells[0].lower().startswith("file "):
        continue
    first_cell = cells[0]
    for match in re.finditer(r"`([A-Za-z0-9._-]+\.age)`", first_cell):
        readme_secrets.add(match.group(1))

for missing in sorted(disk_secrets - nix_secrets):
    errors.append(f"secrets/{missing}: present on disk but missing from secrets/secrets.nix")
for phantom in sorted(nix_secrets - disk_secrets):
    errors.append(f"secrets/secrets.nix: phantom entry '{phantom}' has no matching secrets/*.age file")

for missing in sorted(disk_secrets - readme_secrets):
    errors.append(f"secrets/{missing}: present on disk but missing from secrets/README.md Inventory table")
for phantom in sorted(readme_secrets - disk_secrets):
    errors.append(f"secrets/README.md: phantom entry '{phantom}' has no matching secrets/*.age file")

print(f"    secrets: {len(disk_secrets)} .age files verified against secrets.nix and README.md")

# ── 2. Bubblebox profile.toml + profile.lock ─────────────────────────
required_bubblebox_dirs = [
    root / "hosts" / "think" / "bubblebox",
    root / "hosts" / "server-bubblebox",
]
bubblebox_dirs = []
for bdir in required_bubblebox_dirs:
    if bdir.is_dir():
        bubblebox_dirs.append(bdir)
    else:
        errors.append(f"bubblebox: required profile directory missing: {bdir.relative_to(root)}")

unit_suffixes = (".service", ".timer", ".path", ".socket", ".target", ".mount", ".slice", ".scope")

for bdir in bubblebox_dirs:
    rel_bdir = bdir.relative_to(root)
    profile_path = bdir / "profile.toml"
    lock_path = bdir / "profile.lock"

    profile = None
    lock = None
    for path in (profile_path, lock_path):
        if not path.is_file():
            errors.append(f"{path.relative_to(root)}: missing required file")
            continue
        try:
            parsed = tomllib.loads(path.read_text(encoding="utf-8"))
        except tomllib.TOMLDecodeError as exc:
            errors.append(f"{path.relative_to(root)}: invalid TOML: {exc}")
            continue
        if path == profile_path:
            profile = parsed
        else:
            lock = parsed

    if profile is None:
        continue

    if lock is not None:
        profile_pkgs = set(profile.get("packages", []))
        lock_roots = set(lock.get("roots", []))
        for missing in sorted(profile_pkgs - lock_roots):
            errors.append(
                f"{rel_bdir}/profile.lock: missing root '{missing}' declared in profile.toml"
            )
        for extra in sorted(lock_roots - profile_pkgs):
            errors.append(
                f"{rel_bdir}/profile.lock: extra root '{extra}' not declared in profile.toml"
            )
        lock_pkgs = lock.get("package", [])
        if profile_pkgs and not lock_pkgs:
            errors.append(f"{rel_bdir}/profile.lock: no [[package]] entries locked")
        for pkg_entry in lock_pkgs:
            if not pkg_entry.get("name") or not pkg_entry.get("digest"):
                errors.append(
                    f"{rel_bdir}/profile.lock: [[package]] entry missing name or digest: {pkg_entry}"
                )

    files_entries = profile.get("files", [])
    for entry in files_entries:
        rel = entry.get("src") or entry.get("dst")
        if not rel:
            errors.append(f"{rel_bdir}/profile.toml: [[files]] entry missing dst/src: {entry}")
            continue
        target = bdir / "files" / rel
        kind = entry.get("kind", "file")
        if kind == "dir":
            if not target.is_dir():
                errors.append(f"{rel_bdir}/profile.toml: [[files]] dir not found: files/{rel}")
        else:
            if not target.exists():
                errors.append(f"{rel_bdir}/profile.toml: [[files]] path not found: files/{rel}")

    units_entries = profile.get("units", [])
    for entry in units_entries:
        name = entry.get("name")
        if not name:
            errors.append(f"{rel_bdir}/profile.toml: [[units]] entry missing name: {entry}")
            continue
        filename = name if name.endswith(unit_suffixes) else f"{name}.service"
        target = bdir / "units" / filename
        if not target.is_file():
            errors.append(f"{rel_bdir}/profile.toml: [[units]] unit file not found: units/{filename}")

    print(
        f"    {rel_bdir}: profile.toml & profile.lock valid "
        f"({len(profile.get('packages', []))} pkgs, {len(files_entries)} [[files]], {len(units_entries)} [[units]])"
    )

if errors:
    for err in errors:
        print(f"ERROR: {err}", file=sys.stderr)
    sys.exit(1)
PY

echo "==> Running shellcheck -S error on repo shell scripts..."
shopt -s nullglob
scripts=(
  scripts/*.sh
  nebula/scripts/*.sh
  hosts/homeassistant/scripts/*.sh
)
if [[ ${#scripts[@]} -eq 0 ]]; then
  echo "ERROR: no shell scripts matched for shellcheck" >&2
  exit 1
fi
shellcheck -S error "${scripts[@]}"
echo "    shellcheck: ${#scripts[@]} scripts passed"

echo "All repo checks passed."
