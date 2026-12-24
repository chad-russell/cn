"""Run all structural checks and report every finding in one CI run."""

import sys
from pathlib import Path

from . import bubblebox, caddy, docs, inventory


def main() -> int:
    root = Path.cwd()
    errors: list[str] = []
    inventory.check_results(root, errors)
    inventory.check_secrets(root, errors)
    nebula, lan = inventory.host_addresses(root)
    inventory.check_pki(root, nebula, errors)
    bubblebox.check_profiles(root, nebula, lan, errors)
    docs.check_skills(root, errors)
    caddy.check_routes(root, nebula, errors)
    bubblebox.check_version(root, errors)
    docs.check_paths(root, errors)

    for error in errors:
        print(f"ERROR: {error}", file=sys.stderr)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
