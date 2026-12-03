#!/usr/bin/env python3
"""Regenerate OpenCode's Gloo AI providers from Gloo's live model catalog.

Pulls GET /platform/v2/models (needs GLOO_API_KEY), keeps a curated coding
subset, and rewrites the `gloo-claude` / `gloo-other` provider blocks in
~/.config/opencode/opencode.jsonc (everything else in the file is preserved).

  Claude models  -> @ai-sdk/anthropic against /ai/v2/direct/anthropic/v1.
                    Gloo wants `Authorization: Bearer` (not x-api-key), and
                    caching is native `cache_control` (OpenCode places the
                    breakpoints itself; cache reads bill at 5-10% of input).
  Everything else-> @ai-sdk/openai-compatible (Chat Completions) against
                    /ai/v2/direct, OpenAI GPT models included. Not Responses:
                    Gloo's Responses stream sometimes omits item_id, which
                    OpenCode rejects. Caching is implicit and provider-side
                    (no client action; verified cache reads on GPT/GLM).

Direct endpoints bill the model's published rate (guarded adds 6.5% and Gloo's
guardrails, which a coding agent doesn't want). Employer-paid: WORK ONLY.

Usage: GLOO_API_KEY=... scripts/gloo-opencode-config.py [--dry-run] [--list]
"""
import json
import os
import re
import sys
import urllib.request

BASE = "https://platform.ai.gloo.com"
CONFIG = os.path.expanduser("~/.config/opencode/opencode.jsonc")

# Curated coding subset (regexes on the Gloo model id). The catalog has ~195
# entries; a picker with all of them is unusable. Edit here, then re-run.
CLAUDE = r"gloo-anthropic-claude-(opus-5\.5|opus-5|opus-4\.8|sonnet-5\.5|sonnet-5|haiku-5\.5|haiku-4\.5|fable-5\.1)$"
OPENAI = (
    r"gloo-openai-gpt-6\.2-(sol|astra)$",
    r"gloo-openai-gpt-6\.1-(sol|terra)$",
    r"gloo-openai-gpt-6-(sol|astra|luna)$",
)
OTHER = (
    r"gloo-z-ai-glm-5\.(4|3|3-flash)$",
    r"gloo-kimi-k3(\.1-pro)?$",
    r"gloo-deepseek-v4(\.1-flash|-pro)$",
    r"gloo-qwen-3\.8-max$",
    r"gloo-qwen-3-coder-next$",
    r"gloo-google-gemini-4-(neon|carbon)$",
    r"gloo-google-gemini-3\.8-flash$",
    r"gloo-xai-grok-4\.7$",
    r"gloo-minimax-m3$",
    r"gloo-xiaomi-mimo-v2\.6-pro$",
)


def fetch_models(key):
    req = urllib.request.Request(
        f"{BASE}/platform/v2/models", headers={"Authorization": f"Bearer {key}"}
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)["data"]


def rate(p, name):
    """Per-1M USD for a pricing segment; first tier if it is tiered (5m cache write)."""
    seg = (p or {}).get(name)
    if not seg:
        return None
    if "rate_per_1m_tokens" not in seg:
        seg = next(iter(seg.values()))
    return float(seg["rate_per_1m_tokens"])


def model_entry(m):
    pr = m.get("pricing", {})
    cost = {"input": rate(pr, "input"), "output": rate(pr, "output")}
    for src, dst in (("cache_read", "cache_read"), ("cache_write", "cache_write")):
        v = rate(pr, src)
        if v is not None:
            cost[dst] = v
    return {
        "name": f"{m['name']} (Gloo)",
        "attachment": bool(m.get("supports_vision")),
        "reasoning": bool(m.get("supports_reasoning")),
        "tool_call": True,
        "temperature": True,
        "cost": cost,
        "limit": {"context": m["context_window"], "output": m["max_output_tokens"]},
        "modalities": {
            "input": m.get("input_modalities", ["text"]),
            "output": ["text"],
        },
    }


def main():
    key = os.environ.get("GLOO_API_KEY")
    if not key:
        sys.exit("GLOO_API_KEY not set")
    catalog = [
        m
        for m in fetch_models(key)
        if m.get("supports_tools")
        and not m.get("is_deprecated")
        and "text" in m.get("output_modalities", [])
    ]
    claude = {m["id"]: model_entry(m) for m in catalog if re.fullmatch(CLAUDE, m["id"])}
    openai = {
        m["id"]: model_entry(m)
        for m in catalog
        if any(re.fullmatch(p, m["id"]) for p in OPENAI)
    }
    other = {
        m["id"]: model_entry(m)
        for m in catalog
        if any(re.fullmatch(p, m["id"]) for p in OTHER)
    }
    if "--list" in sys.argv:
        for mid in [*claude, *openai, *other]:
            print(mid)
        return

    providers = {
        "gloo-claude": {
            "npm": "@ai-sdk/anthropic",
            "name": "Gloo AI (Claude)",
            "options": {
                "baseURL": f"{BASE}/ai/v2/direct/anthropic/v1",
                "apiKey": "{env:GLOO_API_KEY}",
                "headers": {"Authorization": "Bearer {env:GLOO_API_KEY}"},
            },
            "models": claude,
        },
        "gloo-other": {
            "npm": "@ai-sdk/openai-compatible",
            "name": "Gloo AI (other models)",
            "options": {
                "baseURL": f"{BASE}/ai/v2/direct",
                "apiKey": "{env:GLOO_API_KEY}",
            },
            "models": {**openai, **other},
        },
    }

    cfg = {"$schema": "https://opencode.ai/config.json"}
    if os.path.exists(CONFIG):
        text = open(CONFIG).read()
        if re.search(r"^\s*//|/\*", text, re.M):
            sys.exit(f"{CONFIG} has comments; merge by hand (or strip them)")
        cfg = json.loads(text)
    cfg.setdefault("provider", {}).pop("gloo", None)  # pre-split name
    cfg["provider"].pop("gloo-gpt", None)  # Responses experiment
    cfg["provider"].update(providers)

    out = json.dumps(cfg, indent=2) + "\n"
    if "--dry-run" in sys.argv:
        print(out)
        return
    with open(CONFIG, "w") as f:
        f.write(out)
    print(f"wrote {CONFIG}: {len(claude)} Claude + {len(openai)} OpenAI + {len(other)} other models")


if __name__ == "__main__":
    main()
