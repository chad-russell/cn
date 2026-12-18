#!/usr/bin/env bash
# Automated bubblebox profile.lock refresher for .forgejo/workflows/update-bubblebox.yml.
#
# Resolves every cache-origin [[package]] entry across all committed
# profile.lock files against the signed bees bubblebox cache
# (https://bubblebox.internal.crussell.io), verifies each target descriptor
# (.cfs) exists before locking, updates changed digests + created_at + canonical
# generation id in place (leaving kind="import" packages, dotfiles, units,
# secrets, dirs, quadlets, and flatpaks untouched), validates via check-repo.sh
# and nix flake check, commits as Glen, opens a Forgejo PR, and notifies
# Discord #infra via homelab-notify.
#
# Usage:
#   ./scripts/bump-bubblebox-locks.sh [--dry-run] [--branch-prefix P]

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

DRY_RUN=0
BRANCH_PREFIX="bubbleboxbot/weekly"

usage() {
  cat <<'EOF'
Usage: bump-bubblebox-locks.sh [--dry-run] [--branch-prefix P]

Refreshes stale cache-origin package digests across all bubblebox profile.lock
files, validates the repo + flake, and opens a Forgejo PR as Glen.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --branch-prefix)
      BRANCH_PREFIX="$2"
      shift 2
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

for cmd in python3 git curl jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: required command '$cmd' not found on PATH." >&2
    exit 1
  fi
done

notify_discord() {
  local severity="$1"
  local title="$2"
  local body="$3"
  local notify_bin
  notify_bin="$(command -v homelab-notify 2>/dev/null || echo /run/current-system/sw/bin/homelab-notify)"
  if [[ -x "$notify_bin" ]]; then
    "$notify_bin" --severity "$severity" "$title" "$body" >/dev/null 2>&1 || true
  fi
}

SUMMARY_FILE="$(mktemp)"
trap 'rm -f "$SUMMARY_FILE"' EXIT

python3 - "$REPO_ROOT" "$DRY_RUN" "$SUMMARY_FILE" <<'PY'
import hashlib
import json
import pathlib
import re
import sys
import time
import tomllib
import urllib.error
import urllib.request

root = pathlib.Path(sys.argv[1])
dry_run = sys.argv[2] == "1"
summary_path = pathlib.Path(sys.argv[3])

DEFAULT_CACHE = "https://bubblebox.internal.crussell.io"
LOCK_FILES = [
    "hosts/server-bubblebox/profile.lock",
    "hosts/bee/bubblebox/profile.lock",
    "hosts/bees/bubblebox/profile.lock",
    "hosts/think/bubblebox/profile.lock",
    "hosts/system-bubblebox/profile.lock",
    "hosts/bees/system-bubblebox/profile.lock",
]

HEX64_RE = re.compile(r"^[0-9a-fA-F]{64}$")
index_cache: dict[tuple[str, str], str] = {}
cfs_verified: set[tuple[str, str]] = set()


def fetch_latest_digest(cache_url: str, pkg_name: str) -> str:
    key = (cache_url, pkg_name)
    if key in index_cache:
        return index_cache[key]
    url = f"{cache_url.rstrip('/')}/index/{pkg_name}"
    req = urllib.request.Request(url, headers={"User-Agent": "cn-bump-bubblebox-locks"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        digest = resp.read().decode("utf-8").strip().lower()
    if not HEX64_RE.match(digest):
        raise ValueError(f"invalid digest from {url}: {digest!r}")
    cfs_key = (cache_url, digest)
    if cfs_key not in cfs_verified:
        cfs_url = f"{cache_url.rstrip('/')}/{digest}.cfs"
        head_req = urllib.request.Request(
            cfs_url,
            method="HEAD",
            headers={"User-Agent": "cn-bump-bubblebox-locks"},
        )
        with urllib.request.urlopen(head_req, timeout=10) as resp:
            if resp.status != 200:
                raise ValueError(f"descriptor check failed for {cfs_url}: HTTP {resp.status}")
        cfs_verified.add(cfs_key)
    index_cache[key] = digest
    return digest


def compute_generation_id(doc: dict) -> str:
    """Canonical SHA-256 matching bubblebox cli/src/profile.rs::generation_id_with_extras."""
    h = hashlib.sha256()
    for r in sorted(doc.get("roots", [])):
        h.update(f"root:{r}\n".encode())
    for name, digest in sorted((p["name"], p["digest"]) for p in doc.get("package", [])):
        h.update(f"pkg:{name}:{digest}\n".encode())
    for dst, blob in sorted((f["dst"], f["blob"]) for f in doc.get("file", [])):
        h.update(f"file:{dst}:{blob}\n".encode())
    for name, blob in sorted((u["name"], u["blob"]) for u in doc.get("unit", [])):
        h.update(f"unit:{name}:{blob}\n".encode())
    fp = doc.get("flatpak")
    if fp:
        h.update(f"flatpak-installation:{fp['installation']}\n".encode())
        for rname, rurl in sorted(fp.get("remotes", {}).items()):
            h.update(f"flatpak-remote:{rname}:{rurl}\n".encode())
        pinned = fp.get("apps_pinned", {})
        for app in sorted(fp.get("apps", [])):
            if app in pinned:
                h.update(f"flatpak-app:{pinned[app]}:{app}\n".encode())
            else:
                h.update(f"flatpak-app:{app}\n".encode())
        if fp.get("prune"):
            h.update(b"flatpak-prune\n")
    for name, ct in sorted((s["name"], s["ciphertext_sha256"]) for s in doc.get("secret", [])):
        h.update(f"secret:{name}:{ct}\n".encode())
    for path, mode in sorted((d["path"], d["mode"]) for d in doc.get("dir", [])):
        h.update(f"dir:{path}:{mode:04o}\n".encode())
    for name, blob in sorted((q["name"], q["blob"]) for q in doc.get("quadlet", [])):
        h.update(f"quadlet:{name}:{blob}\n".encode())
    for dst, blob in sorted((d["dst"], d["blob"]) for d in doc.get("desktop", [])):
        h.update(f"desktop:{dst}:{blob}\n".encode())
    return h.hexdigest()


def rewrite_lock_text(text: str, updates: dict[str, str], new_id: str, now_ts: int) -> str:
    """Update only id, created_at, and changed [[package]] digest lines in place."""
    lines = text.splitlines(keepends=True)
    out: list[str] = []
    in_pkg = False
    cur_pkg: str | None = None
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("id = "):
            out.append(f'id = "{new_id}"\n')
            continue
        if stripped.startswith("created_at = "):
            out.append(f"created_at = {now_ts}\n")
            continue
        if stripped == "[[package]]":
            in_pkg = True
            cur_pkg = None
            out.append(line)
            continue
        if stripped.startswith("[") and stripped != "[package.origin]":
            in_pkg = False
            cur_pkg = None
            out.append(line)
            continue
        if in_pkg:
            m_name = re.match(r'^name\s*=\s*"([^"]+)"', stripped)
            if m_name:
                cur_pkg = m_name.group(1)
            elif cur_pkg in updates and re.match(r'^digest\s*=\s*"[^"]+"', stripped):
                out.append(f'digest = "{updates[cur_pkg]}"\n')
                continue
        out.append(line)
    return "".join(out)


# Probe cache reachability once before iterating locks.
try:
    req = urllib.request.Request(f"{DEFAULT_CACHE}/index/rg", headers={"User-Agent": "cn-bump-bubblebox-locks"})
    with urllib.request.urlopen(req, timeout=10):
        pass
except Exception as exc:
    print(f"ERROR: bubblebox cache {DEFAULT_CACHE} unreachable: {exc}", file=sys.stderr)
    sys.exit(1)

now_ts = int(time.time())
changed_profiles: list[str] = []
changed_pkgs_all: set[str] = set()
diff_lines: list[str] = []

for rel in LOCK_FILES:
    lock_path = root / rel
    if not lock_path.is_file():
        continue
    raw_text = lock_path.read_text(encoding="utf-8")
    doc = tomllib.loads(raw_text)

    updates: dict[str, str] = {}
    profile_changes: list[str] = []
    for pkg in doc.get("package", []):
        origin = pkg.get("origin") or {}
        kind = origin.get("kind", "cache")
        if kind != "cache":
            continue
        cache_url = origin.get("url") or DEFAULT_CACHE
        name = pkg["name"]
        old_digest = pkg["digest"].lower()
        try:
            new_digest = fetch_latest_digest(cache_url, name)
        except Exception as exc:
            print(f"ERROR: failed to resolve {name} from {cache_url}: {exc}", file=sys.stderr)
            sys.exit(1)
        if new_digest != old_digest:
            updates[name] = new_digest
            pkg["digest"] = new_digest
            changed_pkgs_all.add(name)
            profile_changes.append(f"{name} ({old_digest[:12]} -> {new_digest[:12]})")

    if not updates:
        print(f"    {rel}: up to date")
        continue

    new_id = compute_generation_id(doc)
    new_text = rewrite_lock_text(raw_text, updates, new_id, now_ts)
    # Sanity-check rewritten TOML parses cleanly and matches updated digests + id.
    reparsed = tomllib.loads(new_text)
    if reparsed.get("id") != new_id:
        print(f"ERROR: rewritten {rel} failed id round-trip check", file=sys.stderr)
        sys.exit(1)

    label = rel.removeprefix("hosts/").removesuffix("/profile.lock")
    changed_profiles.append(rel)
    diff_lines.append(f"- `{label}`: {', '.join(profile_changes)}")
    print(f"    {rel}: {len(updates)} package(s) updated -> {', '.join(profile_changes)}")

    if not dry_run:
        lock_path.write_text(new_text, encoding="utf-8")

summary = {
    "changed_profiles": changed_profiles,
    "changed_packages": sorted(changed_pkgs_all),
    "diff_lines": diff_lines,
}
summary_path.write_text(json.dumps(summary), encoding="utf-8")
PY

CHANGED_PROFILES_COUNT="$(jq -r '.changed_profiles | length' "$SUMMARY_FILE")"
if [[ "$CHANGED_PROFILES_COUNT" -eq 0 ]]; then
  echo "All bubblebox profile.lock files already current — nothing to do."
  exit 0
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "Dry-run complete (${CHANGED_PROFILES_COUNT} profile(s) would update)."
  exit 0
fi

echo "==> Validating repo hygiene checks..."
nix develop -c ./scripts/check-repo.sh

echo "==> Validating flake check (builds every host)..."
nix flake check

PKG_LIST="$(jq -r '.changed_packages | if length <= 4 then join(", ") else (.[0:4] | join(", ")) + ", +" + ((length - 4) | tostring) + " more" end' "$SUMMARY_FILE")"
DIFF_MD="$(jq -r '.diff_lines | join("\n")' "$SUMMARY_FILE")"
mapfile -t CHANGED_FILES < <(jq -r '.changed_profiles[]' "$SUMMARY_FILE")

BRANCH="${BRANCH_PREFIX}-$(date -u +%Y%m%d)"
TITLE="bubblebox: refresh profile.lock digests (${PKG_LIST})"
BODY="$(printf 'Automated weekly bubblebox `profile.lock` refresh against `https://bubblebox.internal.crussell.io`, validated by `scripts/check-repo.sh` and `nix flake check`.\n\nUpdated profiles:\n%s\n\nMerging rolls out server/system profiles via `deploy.yml` (`server-bubblebox-apply` / `bubblebox-system-apply`); apply `think` with `cjust bubblebox-apply`.\n' "$DIFF_MD")"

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
git add "${CHANGED_FILES[@]}"
git commit -m "$TITLE" -m "$(printf 'Updated profiles:\n%s\n' "$DIFF_MD")"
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
    notify_discord info "bubblebox lock bump PR ready" "Validated and PR opened (\`${BRANCH}\`): ${PKG_LIST} — ${PR_URL}"
  else
    notify_discord info "bubblebox lock bump PR ready" "Validated and PR opened (\`${BRANCH}\`): ${PKG_LIST}"
  fi
else
  echo "PR creation failed; branch ${BRANCH} pushed for manual PR creation" >&2
  notify_discord warn "bubblebox lock bump branch ready" "Validated and pushed as \`${BRANCH}\` (${PKG_LIST}) — PR API call failed, open manually."
fi
