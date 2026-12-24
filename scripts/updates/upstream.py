"""Release lookup and comparison for the manually pinned components."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
from dataclasses import dataclass

from .report import Result, Section


def fetch_json(url: str, *headers: str):
    # Keep curl's bounded retries and redirect handling on the Actions runner.
    args = ["curl", "-fsSL", "--connect-timeout", "10", "--max-time", "20",
            "--retry", "2", "--retry-delay", "1", "-A", "cn-check-updates"]
    for header in headers:
        args.extend(["-H", header])
    response = subprocess.run([*args, url], capture_output=True)
    if response.returncode:
        raise OSError("upstream request failed")
    return json.loads(response.stdout)


def version_key(tag: str, precision: int | None = None) -> tuple:
    """Compare dotted numbers, ignoring trailing zeros. Stable follows prereleases."""
    match = re.fullmatch(r"[vV]?([0-9]+(?:\.[0-9]+)*)(.*)", tag)
    if not match:
        raise ValueError("invalid release tag")
    numbers = [int(n) for n in match[1].split(".")[:precision]]
    while numbers and numbers[-1] == 0:
        numbers.pop()
    suffix = "" if precision else match[2].lstrip("-._").lower()
    # Natural order, e.g. rc2 < rc10 < final.
    return tuple(numbers), not suffix, tuple(int(s) if s.isdigit() else s for s in re.split(r"(\d+)", suffix))


def best_release(releases: list, allow_pre: bool) -> str:
    pattern = r"v?[0-9]+(?:\.[0-9]+)+"
    if allow_pre:
        pattern += r"(?:[-._]?(?:rc|beta|alpha)[0-9._-]*)?"
    tags = []
    for release in releases:
        if release.get("draft") or (release.get("prerelease") and not allow_pre):
            continue
        tag = release.get("tag_name") or ""
        if re.fullmatch(pattern, tag, re.I):
            tags.append(tag)
    return max(tags, key=version_key, default="")


def github(repo: str, allow_pre: bool) -> str:
    url = f"https://api.github.com/repos/{repo}/releases"
    headers = ["Accept: application/vnd.github+json"]
    # GITHUB_TOKEN belongs to Forgejo on this runner. Never forward it to GitHub.
    if token := os.getenv("GH_API_TOKEN"):
        headers.append(f"Authorization: Bearer {token}")
    if not allow_pre:
        try:
            latest = best_release([fetch_json(f"{url}/latest", *headers)], False)
            if latest:
                return latest
        except (OSError, ValueError, TypeError, AttributeError):
            pass
    return best_release(fetch_json(f"{url}?per_page=30", *headers), allow_pre)


def docker_tag(repo: str, pattern: str, query: str = "") -> str:
    url = f"https://hub.docker.com/v2/repositories/{repo}/tags?page_size=100{query}"
    tags = (item["name"] for item in fetch_json(url)["results"])
    return max((tag for tag in tags if re.fullmatch(pattern, tag)), key=version_key, default="")


def extract(path: Path, pattern: str) -> str:
    if path.is_file():
        match = re.search(pattern, path.read_text(), re.MULTILINE)
        if match:
            return match[1]
    return ""


def image_tag(name: str) -> str:
    bees = Path("hosts/bees")
    for folder in [bees / "system-bubblebox/quadlets", bees, *sorted(bees.glob("*/"))]:
        path = folder / f"{name}.container"
        if path.is_file():
            return extract(path, r"^Image=[^@\s]+:([^:@\s]+)")
    return ""


@dataclass(frozen=True)
class Pin:
    name: str
    version: str
    repo: str
    source: str = "github"
    precision: int | None = None

    def latest(self) -> str:
        pre = bool(re.search(r"[-._](alpha|beta|rc|pre|dev|nightly|canary)[0-9._-]*$", self.version, re.I))
        if self.source == "forgejo":
            url = f"https://git.crussell.io/api/v1/repos/{self.repo}/releases?limit=10"
            return best_release(fetch_json(url), pre)
        if self.source == "dockerhub":
            if self.repo == "library/postgres":
                return docker_tag(self.repo, r"[0-9]+-alpine", "&name=-alpine")
            return docker_tag(self.repo, r"[0-9]+\.[0-9]+")
        return github(self.repo, pre)

    def check(self) -> Result:
        pinned = self.version.lstrip("vV")
        try:
            current = version_key(pinned, self.precision)
        except ValueError:
            print(f"WARN: failed to parse pinned version for {self.name}", file=sys.stderr)
            return Result((self.name, "?", "-", "parse error"))
        try:
            latest = self.latest().lstrip("vV")
            newer = current < version_key(latest, self.precision)
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            return Result((self.name, pinned, "-", "unreachable"), unreachable=True)
        if newer:
            return Result((self.name, pinned, latest, "update available"), f"- {self.name}: {pinned} -> {latest}")
        return Result((self.name, pinned, latest, "up to date"))


def components() -> Section:
    dockerfile = Path("hosts/homeassistant/addons/nebula/Dockerfile")
    bubblebox = extract(Path("pkgs/bubblebox/default.nix"), r'^\s*version\s*=\s*"([^"]+)"')
    hermes = extract(Path("flake.nix"), r'github:NousResearch/hermes-agent/([^"\s;]+)')
    route53 = extract(Path("hosts/bees/caddy.nix"), r'"github\.com/caddy-dns/route53@([^"]+)"')
    alpine = extract(dockerfile, r"^\s*FROM\s+[^\s:]+:([^\s@]+)")
    nebula = extract(dockerfile, r"^\s*ENV\s+NEBULA_VERSION=(\S+)")
    pins = [
        Pin("bubblebox", bubblebox, "chad/bubblebox", "forgejo"),
        Pin("hermes-agent", hermes, "NousResearch/hermes-agent"),
        Pin("immich", image_tag("immich-server"), "immich-app/immich"),
        Pin("kaneo", image_tag("kaneo"), "usekaneo/kaneo"),
        Pin("kaneo-postgres", image_tag("kaneo-postgres"), "library/postgres", "dockerhub", precision=1),
        Pin("jellyfin", image_tag("jellyfin"), "jellyfin/jellyfin", precision=2),
        Pin("zot", image_tag("zot"), "project-zot/zot"),
        Pin("caddy-dns-route53", route53, "caddy-dns/route53"),
        Pin("ha-nebula-alpine", alpine, "library/alpine", "dockerhub"),
        Pin("ha-nebula", nebula, "slackhq/nebula"),
    ]
    return Section("", ("Component", "Pinned", "Latest", "Status"), [pin.check() for pin in pins])
