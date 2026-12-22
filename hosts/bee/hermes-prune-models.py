#!/usr/bin/env python3
"""Keep providers.<name>.models in Hermes' config.yaml equal to what Nix declares.

    hermes-prune-models [--dry-run] DECLARED.json CONFIG.yaml

DECLARED.json maps a provider name to the model ids Nix declares for it,
e.g. {"gloo": ["gloo-anthropic-claude-opus-5.5", ...]}. Every other key under
that provider's `models` is removed. Providers Nix declares no models for,
and everything else in the file, are left alone.

Why: the hermes-agent NixOS module deep-merges the declared settings into
config.yaml on every switch and keeps every key it does not declare
(hermes-agent nix/configMergeScript.nix), so a model dropped from the
declaration would stay in the live catalog forever.

The file is replaced atomically, keeping its owner and mode, and only when
something was removed. Hermes caches the config on the file's mtime and
size (hermes_cli/config.py), so it reads the pruned catalog on its next
load; nothing has to restart.
"""

import json
import os
import sys
import tempfile
from pathlib import Path

from ruamel.yaml import YAML


def main() -> int:
    argv = sys.argv[1:]
    dry_run = "--dry-run" in argv
    argv = [arg for arg in argv if arg != "--dry-run"]
    if len(argv) != 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    declared = json.loads(Path(argv[0]).read_text())
    path = Path(argv[1])
    if not path.is_file():
        return 0

    # The upstream merge's dialect, so both scripts round-trip the file the
    # same way (YAML 1.1 keeps `yes` / `off` booleans as booleans).
    yaml = YAML(typ="safe", pure=True)
    yaml.version = (1, 1)
    yaml.default_flow_style = False
    yaml.sort_base_mapping_type_on_output = False

    with open(path) as handle:
        config = yaml.load(handle)
    if not isinstance(config, dict) or not isinstance(config.get("providers"), dict):
        return 0

    removed = []
    for name, ids in declared.items():
        if not ids:
            # Never treat "declares nothing" as "declare an empty catalog".
            continue
        provider = config["providers"].get(name)
        models = provider.get("models") if isinstance(provider, dict) else None
        if not isinstance(models, dict):
            continue
        for key in [key for key in models if key not in ids]:
            del models[key]
            removed.append(f"{name}/{key}")
    if not removed:
        return 0

    summary = f"{len(removed)} undeclared model(s): {' '.join(removed)}"
    if dry_run:
        print(f"would remove {summary} from {path}")
        return 0

    stat = path.stat()
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".config.yaml.", suffix=".prune")
    try:
        with os.fdopen(fd, "w") as handle:
            yaml.dump(config, handle)
        os.chmod(tmp, stat.st_mode & 0o7777)
        os.chown(tmp, stat.st_uid, stat.st_gid)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    print(f"removed {summary} from {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
