"""Compare curated models with Gloo's public catalog, without API credentials."""

import json
import math
from pathlib import Path
import shutil
import subprocess

from .report import Result, Section
from .upstream import fetch_json

URL = "https://platform.ai.gloo.com/platform/v2/models"


def differences(model: dict, live: dict) -> list[str]:
    changes = []
    pricing = live["pricing"]
    write = pricing.get("cache_write") or {}
    for label, key, price in (
        ("input", "input", pricing["input"]),
        ("output", "output", pricing["output"]),
        ("cache read", "cacheRead", pricing["cache_read"]),
        ("cache write", "cacheWrite", write.get("5m") or write.get("default") or {"rate_per_1m_tokens": 0}),
    ):
        old = model["cost"].get(key, 0)
        new = float(price["rate_per_1m_tokens"])
        if not math.isfinite(new):
            raise ValueError("invalid rate")
        if abs(old - new) >= 0.0000005:
            changes.append(f"{label} ${old} -> ${new:g}")
    for label, key, field in (
        ("context", "contextWindow", "context_window"), ("max output", "maxTokens", "max_output_tokens"),
        ("vision", "vision", "supports_vision"), ("reasoning", "reasoning", "supports_reasoning"),
    ):
        if model[key] != live[field]:
            changes.append(f"{label} {json.dumps(model[key])} -> {json.dumps(live[field])}")
    efforts = (live.get("reasoning") or {}).get("effort_levels") or []
    if model["effortLevels"] != efforts:
        changes.append(f"effort levels {'/'.join(model['effortLevels'])} -> {'/'.join(efforts)}")
    return changes


def compare(model: dict, live: dict | None) -> Result:
    name = model["id"]
    if live is None:
        status, detail = "retired", "no longer in the Gloo catalog"
    elif live.get("is_deprecated"):
        status = "deprecated"
        detail = f"Gloo routes it to {live.get('replacement_model') or 'nothing'}"
    else:
        detail = "; ".join(differences(model, live))
        if not detail:
            return Result((name, "up to date", ""))
        status = "metadata drift"
    return Result((name, status, detail), f"- gloo {name.removeprefix('gloo-')}: {status} ({detail})")


def catalog() -> Section:
    section = Section("Gloo model catalog (lib/models.nix)", ("Model", "Live status", "Detail"))
    if not Path("lib/models.nix").is_file():
        section.skipped = "lib/models.nix not found"
        return section
    if not shutil.which("nix"):
        section.skipped = "nix not available"
        return section
    try:
        output = subprocess.check_output(
            ["nix", "eval", "--impure", "--json", "--expr", "(import ./lib/models.nix).glooModels"],
            stderr=subprocess.DEVNULL,
        )
        models = json.loads(output)
    except (subprocess.CalledProcessError, ValueError):
        section.skipped = "nix eval failed on lib/models.nix"
        return section
    try:
        data = fetch_json(URL)["data"]
        if not isinstance(data, list) or not data:
            raise ValueError("empty catalog")
        by_id = {entry["id"]: entry for entry in data}
        section.rows = [compare(m, by_id.get(m["id"])) for m in models]
    except OSError:
        section.skipped = f"{URL} unreachable"
        section.rows = [Result((), unreachable=True)]
    except (ValueError, TypeError, KeyError, AttributeError):
        section.skipped = "could not compare lib/models.nix with the catalog"
    return section
