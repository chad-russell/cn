"""Refresh only cache-origin digests, preserving generated lock formatting."""

import hashlib
import json
import re
import sys
import time
import tomllib
from http.client import HTTPException
from pathlib import Path

from .bubblebox import Cache, LOCK_FILES, cache_packages, profile_label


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


def refresh(root: Path, cache: Cache, dry_run: bool, now: int) -> dict:
    """Resolve and validate every change before touching any lock file."""
    planned = {}
    changed = set()
    diff = []
    cache.probe()
    for rel in LOCK_FILES:
        path = root / rel
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        doc = tomllib.loads(text)
        updates = {}
        changes = []
        for package, base in cache_packages(doc):
            name = package["name"]
            old = package["digest"].lower()
            try:
                new = cache.latest(base, name)
                cache.verify_descriptor(base, new)
            except (OSError, ValueError, HTTPException) as exc:
                raise ValueError(f"failed to resolve {name} from {base}: {exc}") from exc
            if old != new:
                updates[name] = new
                package["digest"] = new
                changes.append(f"{name} ({old[:12]} -> {new[:12]})")
        if not updates:
            print(f"    {rel}: up to date")
            continue

        doc["id"] = compute_generation_id(doc)
        doc["created_at"] = now
        rewritten = rewrite_lock_text(text, updates, doc["id"], now)
        if tomllib.loads(rewritten) != doc:
            raise ValueError(f"rewritten {rel} failed TOML round-trip check")
        planned[rel] = rewritten
        changed.update(updates)
        diff.append(f"- `{profile_label(rel)}`: {', '.join(changes)}")
        print(f"    {rel}: {len(updates)} package(s) updated -> {', '.join(changes)}")

    if not dry_run:
        for rel, text in planned.items():
            (root / rel).write_text(text, encoding="utf-8")
    return {"changed_profiles": list(planned), "changed_packages": sorted(changed), "diff_lines": diff}


if __name__ == "__main__":
    try:
        cache = Cache("cn-bump-bubblebox-locks")
        summary = refresh(Path.cwd(), cache, sys.argv[1] == "1", int(time.time()))
        Path(sys.argv[2]).write_text(json.dumps(summary), encoding="utf-8")
    except (OSError, ValueError, KeyError, HTTPException) as exc:
        sys.exit(f"ERROR: bubblebox lock refresh failed: {exc}")
