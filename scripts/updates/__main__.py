"""Weekly read-only report on pinned versions, toolkit, Bubblebox and Gloo drift."""

import argparse
from http.client import HTTPException
from pathlib import Path
import subprocess
import sys

from . import drift, gloo, upstream
from .report import notify, Section


def report(sections: list[Section], env_file: Path | None) -> int:
    for section in sections:
        section.display()
    rows = [row for section in sections for row in section.rows]
    updates = [row.update for row in rows if row.update]
    unreachable = sum(row.unreachable for row in rows)
    print(f"\nSummary: {len(rows)} checked, {len(updates)} updates available, {unreachable} unreachable")
    if env_file and updates:
        try:
            notify(updates, env_file)
        except (ValueError, OSError, HTTPException, subprocess.CalledProcessError):
            print("ERROR: Discord notification failed; check webhook configuration.", file=sys.stderr)
            return 1
    if rows and unreachable == len(rows):
        print(f"ERROR: all {len(rows)} checks were unreachable.", file=sys.stderr)
        return 1
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(prog="scripts/check-updates.sh", description=__doc__, allow_abbrev=False)
    parser.add_argument("--notify-discord", action="store_true", help="notify #infra only when updates exist")
    parser.add_argument("--notify-discord-env", metavar="FILE", help="notify using this webhook environment file")
    args = parser.parse_args()
    if args.notify_discord_env == "":
        parser.error("--notify-discord-env requires a non-empty file path")
    env_file = None
    if args.notify_discord or args.notify_discord_env:
        env_file = Path(args.notify_discord_env or "/run/agenix/discord-infra-webhook")
    return report([upstream.components(), drift.toolkit(), drift.profiles(), gloo.catalog()], env_file)


if __name__ == "__main__":
    sys.exit(main())
