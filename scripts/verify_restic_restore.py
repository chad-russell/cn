"""Restore SQLite databases and their WAL/SHM siblings into a private temporary directory."""

import argparse
from contextlib import closing
from datetime import datetime
import json
import os
from pathlib import Path
import shlex
import shutil
import socket
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory


def arguments():
    parser = argparse.ArgumentParser(prog="verify-restic-restore.sh", description=__doc__, allow_abbrev=False)
    parser.add_argument("--repo", choices=("nas", "s3"), help="defaults to NAS when mounted, otherwise S3")
    parser.add_argument("--host", default=socket.gethostname())
    parser.add_argument("--snapshot", default="latest", help="latest, full or short snapshot ID")
    parser.add_argument("--s3-bucket", default="crussell-restic-backups")
    parser.add_argument("--s3-region", default="us-east-2")
    parser.add_argument("--password-file", type=Path, default=Path("/run/agenix/restic-password"))
    parser.add_argument("--s3-env-file", type=Path, default=Path("/run/agenix/restic-s3-credentials"))
    parser.add_argument("--notify-discord", action="store_true", help="notify #infra on failure")
    args = parser.parse_args()
    if args.host in ("", ".", "..") or "/" in args.host:
        parser.error("--host must be a single host name")
    if not args.repo:
        args.repo = "nas" if (Path("/mnt/backups") / args.host).is_dir() else "s3"
    return args


def repository_env(args) -> dict[str, str]:
    if not os.access(args.password_file, os.R_OK):
        raise ValueError(f"restic password file not readable: {args.password_file} (run with sudo)")
    env = os.environ.copy()
    repository = f"/mnt/backups/{args.host}"
    if args.repo == "s3":
        repository = f"s3:https://s3.{args.s3_region}.amazonaws.com/{args.s3_bucket}/{args.host}"
        for line in args.s3_env_file.read_text().splitlines():
            line = line.strip().removeprefix("export ")
            if not line or line.startswith("#"):
                continue
            key, sep, value = line.partition("=")
            parts = shlex.split(value, comments=True)
            if not sep or not key.startswith("AWS_") or len(parts) > 1:
                raise ValueError("expected AWS_KEY=value assignments in S3 credentials file")
            env[key] = parts[0] if parts else ""
    return dict(env, RESTIC_REPOSITORY=repository, RESTIC_PASSWORD_FILE=str(args.password_file))


def snapshot_id(env, requested: str) -> str:
    snapshots = json.loads(subprocess.check_output(["restic", "snapshots", "--json"], env=env))
    if requested == "latest" and snapshots:
        chosen = max(snapshots, key=lambda s: datetime.fromisoformat(s["time"]))
    else:
        matches = [s for s in snapshots if requested in (s["id"], s["short_id"])]
        if len(matches) != 1:
            raise ValueError(f"snapshot '{requested}' not found or ambiguous")
        chosen = matches[0]
    print(f"    snapshot: {chosen['short_id']} ({chosen['time']})")
    return chosen["id"]


def discover(env, snapshot: str) -> tuple[list[str], set[str]]:
    """Stream large snapshots. A partial listing must never reach restore."""
    databases, siblings = set(), set()
    with subprocess.Popen(["restic", "ls", "--json", snapshot], env=env, stdout=subprocess.PIPE) as proc:
        for line in proc.stdout:
            item = json.loads(line)
            if item.get("struct_type") != "node" or item.get("type") != "file":
                continue
            name = item["path"]
            if not name.startswith("/") or ".." in Path(name).parts:
                raise ValueError("unexpected path in snapshot")
            if name.endswith((".db", ".sqlite", ".sqlite3")):
                databases.add(name)
            elif name.endswith(("-wal", "-shm")):
                siblings.add(name)
    if proc.returncode:
        raise ValueError(f"failed to list databases in snapshot {snapshot}")
    if not databases:
        raise ValueError(f"no *.db/*.sqlite/*.sqlite3 files found in snapshot {snapshot}")
    return sorted(databases), siblings


def restore(env, snapshot: str, root: Path, databases: list[str], siblings: set[str]) -> None:
    command = ["restic", "restore", snapshot, "--target", str(root)]
    expected = set(databases)
    for db in databases:
        for name in (db, db + "-wal", db + "-shm"):
            command.extend(["--include", name])
            if name in siblings:
                expected.add(name)
    if subprocess.run(command, env=env, stdout=subprocess.DEVNULL).returncode:
        raise ValueError(f"restic restore failed for snapshot {snapshot}")
    # Check the complete inventory before opening SQLite: it can create or remove sidecars.
    for name in sorted(expected):
        path = root / name.lstrip("/")
        if path.resolve() != path or not path.is_file():
            raise ValueError(f"missing or unsafe restored file: {name}")


def verify(root: Path, databases: list[str], snapshot: str, repo: str) -> None:
    checked = skipped = 0
    failures = []
    print(f"{'DATABASE':58} {'SIZE':>10} {'WAL':5} INTEGRITY")
    for name in databases:
        path = root / name.lstrip("/")
        with path.open("rb") as file:
            if file.read(16) != b"SQLite format 3\0":
                skipped += 1
                continue
        checked += 1
        wal = Path(f"{path}-wal")
        has_wal = "yes" if wal.is_file() and wal.stat().st_size else "no"
        try:
            with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as conn:
                result = conn.execute("PRAGMA integrity_check").fetchone()
            message = result[0] if result else "no integrity result"
        except sqlite3.Error as exc:
            message = str(exc)
        if message != "ok":
            failures.append(f"{name}: {message}")
        status = "OK" if message == "ok" else f"FAIL ({message})"
        print(f"{name:58} {path.stat().st_size:9}B {has_wal:5} {status}")
    print(f"Summary: snapshot={snapshot[:8]} repo={repo} checked={checked} "
          f"skipped_non_sqlite={skipped} failed={len(failures)}")
    if not checked:
        raise ValueError("0 valid SQLite databases were checked (expected at least 1)")
    if failures:
        raise ValueError("SQLite integrity_check failed: " + "; ".join(failures))
    print(f"All {checked} restored SQLite database(s) passed PRAGMA integrity_check.")


def main() -> int:
    args = arguments()
    try:
        env = repository_env(args)
        print(f"==> Resolving snapshot '{args.snapshot}' in {env['RESTIC_REPOSITORY']}...")
        snapshot = snapshot_id(env, args.snapshot)
        print("==> Discovering SQLite databases...")
        databases, siblings = discover(env, snapshot)
        print(f"==> Restoring {len(databases)} candidates and WAL/SHM siblings...")
        with TemporaryDirectory(prefix="restic-restore-drill.") as tmp:
            root = Path(tmp).resolve()
            restore(env, snapshot, root, databases, siblings)
            verify(root, databases, snapshot, args.repo)
    except (OSError, ValueError, TypeError, KeyError, subprocess.CalledProcessError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        if args.notify_discord and shutil.which("homelab-notify"):
            title = f"Restic restore drill FAILED on {args.host} ({args.repo})"
            subprocess.run(["homelab-notify", "--severity", "error", title, str(exc)[:1500]])
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
