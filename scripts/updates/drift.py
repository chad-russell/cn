"""Read-only checks for private toolkit revisions and Bubblebox profiles."""

from http.client import HTTPException
import json
import os
from pathlib import Path
import shutil
import subprocess
import tomllib

from .bubblebox import Cache, DEFAULT_CACHE, LOCK_FILES, cache_packages, profile_label
from .report import Result, Section


def toolkit() -> Section:
    section = Section("Private toolkit flake drift", ("Input", "Locked", "Main", "Status"))
    if not Path("flake.lock").is_file():
        section.skipped = "flake.lock not found"
        return section
    if not shutil.which("git") or not shutil.which("ssh"):
        section.skipped = "git or ssh not available"
        return section
    ssh = "ssh -o BatchMode=yes -o ConnectTimeout=5"
    probe = subprocess.run([*ssh.split(), "-p", "2222", "-T", "git@git.crussell.io"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if probe.returncode and b"successfully authenticated" not in probe.stdout:
        section.skipped = "SSH to git.crussell.io:2222 unreachable"
        return section
    try:
        nodes = json.loads(Path("flake.lock").read_text())["nodes"]
        locked = nodes[nodes["root"]["inputs"]["preview"]]["locked"]["rev"]
        if not isinstance(locked, str) or not locked:
            raise ValueError("missing revision")
    except (ValueError, KeyError, TypeError):
        section.rows.append(Result(("preview", "?", "-", "parse error")))
        return section
    result = subprocess.run(
        ["git", "ls-remote", "ssh://git@git.crussell.io:2222/chad/preview.git", "refs/heads/main"],
        env={**os.environ, "GIT_TERMINAL_PROMPT": "0", "GIT_SSH_COMMAND": ssh}, capture_output=True, text=True,
    )
    if result.returncode or not result.stdout.strip():
        section.rows.append(Result(("preview", locked[:12], "-", "unreachable"), unreachable=True))
    else:
        remote = result.stdout.split()[0]
        update = f"- toolkit/preview: {locked[:12]} -> {remote[:12]}" if remote != locked else ""
        status = "update available" if update else "up to date"
        section.rows.append(Result(("preview", locked[:12], remote[:12], status), update))
    return section


def profiles() -> Section:
    section = Section("Bubblebox profile.lock freshness", ("Profile", "Packages", "Stale", "Status"))
    cache = Cache("cn-check-updates")
    try:
        cache.probe()
    except (OSError, HTTPException):
        section.skipped = f"{DEFAULT_CACHE} unreachable"
        return section
    for rel in LOCK_FILES:
        path = Path(rel)
        if not path.is_file():
            continue
        label = profile_label(rel)
        packages = list(cache_packages(tomllib.loads(path.read_text())))
        stale = []
        errors = 0
        for package, base in packages:
            name, old = package["name"], package["digest"]
            try:
                new = cache.latest(base, name)
            except (OSError, ValueError):
                errors += 1
                continue
            if new != old.lower():
                stale.append(name)
                section.details.append(f"  - {label}/{name}: {old[:12]} -> {new[:12]}")
        update = ""
        if stale:
            names = ",".join(stale[:5])
            if len(stale) > 5:
                names += f", +{len(stale) - 5} more"
            status = f"stale ({names})"
            update = f"- bubblebox ({label}): {len(stale)} {status}"
        elif errors:
            status = f"{errors} index errors"
        else:
            status = "up to date"
        cells = (rel, str(len(packages)), str(len(stale)), status)
        section.rows.append(Result(cells, update, unreachable=bool(errors and not stale)))
    return section
