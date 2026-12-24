"""Shared profile inventory, cache-origin packages and per-run index lookups."""

import re
from http.client import HTTPException
from urllib.request import Request, urlopen

DEFAULT_CACHE = "https://bubblebox.internal.crussell.io"
LOCK_FILES = (
    "hosts/server-bubblebox/profile.lock",
    "hosts/bee/bubblebox/profile.lock",
    "hosts/bees/bubblebox/profile.lock",
    "hosts/think/bubblebox/profile.lock",
    "hosts/system-bubblebox/profile.lock",
    "hosts/bees/system-bubblebox/profile.lock",
)


def profile_label(path: str) -> str:
    return path.removeprefix("hosts/").removesuffix("/profile.lock")


def cache_packages(doc: dict):
    for package in doc.get("package", []):
        origin = package.get("origin", {})
        if origin.get("kind", "cache") == "cache":
            yield package, (origin.get("url") or DEFAULT_CACHE).rstrip("/")


class Cache:
    def __init__(self, user_agent: str):
        self.headers = {"User-Agent": user_agent}
        self.index: dict[tuple[str, str], str | None] = {}
        self.verified: set[tuple[str, str]] = set()

    def probe(self) -> None:
        with urlopen(Request(f"{DEFAULT_CACHE}/index/rg", headers=self.headers), timeout=10):
            pass

    def latest(self, base: str, name: str) -> str:
        key = (base, name)
        if key not in self.index:
            # Remember failed lookups too: a package can occur in six profiles.
            self.index[key] = None
            request = Request(f"{base}/index/{name}", headers=self.headers)
            try:
                with urlopen(request, timeout=10) as response:
                    digest = response.read().decode("ascii").strip().lower()
            except HTTPException as exc:
                raise OSError(f"index request failed for {name}") from exc
            if not re.fullmatch(r"[0-9a-f]{64}", digest):
                raise ValueError(f"invalid digest for {name} from {base}")
            self.index[key] = digest
        digest = self.index[key]
        if digest is None:
            raise OSError(f"index lookup failed for {name} from {base}")
        return digest

    def verify_descriptor(self, base: str, digest: str) -> None:
        """Only the writer needs to check that the target can be fetched."""
        key = (base, digest)
        if key not in self.verified:
            request = Request(f"{base}/{digest}.cfs", method="HEAD", headers=self.headers)
            with urlopen(request, timeout=10) as response:
                if response.status != 200:
                    raise ValueError(f"descriptor check failed for {digest}: HTTP {response.status}")
            self.verified.add(key)
