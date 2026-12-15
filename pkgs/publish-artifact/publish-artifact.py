#!/usr/bin/env python3
"""publish-artifact — publish a file or folder to artifacts.internal.crussell.io.

Usage: publish-artifact <file-or-dir> [slug] [--title T] [--lane glen|gloo]
                        [--source S] [--supersedes SLUG]

Works from any Nebula host (bee, bees, think): uploads to the artifacts
server's POST /-/publish endpoint (hosts/bee/artifacts-server.py), which
stages, swaps into place atomically, records provenance, and reindexes the
catalog. Folders are sent as an uncompressed tar of their contents.
Republishing the same slug overwrites in place (the supported edit path).
Prints the shareable URL on success.

ARTIFACTS_URL overrides the endpoint (default
https://artifacts.internal.crussell.io).
"""
import argparse
import json
import os
import re
import sys
import tarfile
import tempfile
import urllib.error
import urllib.parse
import urllib.request

BASE_URL = os.environ.get(
    "ARTIFACTS_URL", "https://artifacts.internal.crussell.io").rstrip("/")
MAX_BYTES = 100 * 1024 * 1024
RESERVED = {"index.html", "manifest.json", "assets"}


def die(msg: str, code: int = 1):
    print(f"publish-artifact: {msg}", file=sys.stderr)
    sys.exit(code)


def sanitize(raw: str) -> str:
    slug = re.sub(r"[^A-Za-z0-9._-]", "-", raw.strip())
    return re.sub(r"-{2,}", "-", slug).strip("-.")


def main():
    ap = argparse.ArgumentParser(
        prog="publish-artifact",
        description="Publish a file or folder to " + BASE_URL)
    ap.add_argument("path", help="file, or folder (ideally with index.html)")
    ap.add_argument("slug", nargs="?", help="URL name (default: basename)")
    ap.add_argument("--title", default="")
    ap.add_argument("--lane", default="glen", choices=["glen", "gloo"])
    ap.add_argument("--source", default=os.environ.get("DSH_SESSION_ID", ""))
    ap.add_argument("--supersedes", default="")
    ap.add_argument("--no-reindex", action="store_true",
                    help=argparse.SUPPRESS)  # compat: server always reindexes
    args = ap.parse_args()

    src = os.path.abspath(os.path.expanduser(args.path))
    is_dir = os.path.isdir(src)
    if not (is_dir or os.path.isfile(src)):
        die(f"no such file or directory: {src}")

    base = os.path.basename(src.rstrip("/"))
    slug = sanitize(args.slug or base)
    if not slug:
        die("slug resolves empty")
    if not is_dir and "." not in slug and "." in base:
        slug += base[base.rindex("."):]
    if slug in RESERVED or slug.startswith("."):
        die(f"slug '{slug}' is reserved")
    if is_dir and not os.path.exists(os.path.join(src, "index.html")):
        print("publish-artifact: warning: folder has no index.html; "
              "the catalog will link the raw listing", file=sys.stderr)

    with tempfile.TemporaryDirectory(prefix="publish-artifact-") as tmp:
        if is_dir:
            body = os.path.join(tmp, "payload.tar")
            # dereference: ship symlink targets as real files, like the old
            # copytree(symlinks=False) did.
            with tarfile.open(body, "w", dereference=True) as tf:
                for name in sorted(os.listdir(src)):
                    tf.add(os.path.join(src, name), arcname=name)
        else:
            body = src
        size = os.path.getsize(body)
        if size > MAX_BYTES:
            die(f"{size / 1e6:.1f}MB exceeds the 100MB cap")

        query = urllib.parse.urlencode({
            k: v for k, v in {
                "slug": slug,
                "kind": "tar" if is_dir else "file",
                "title": args.title,
                "lane": args.lane,
                "source": args.source,
                "supersedes": args.supersedes,
            }.items() if v
        })
        with open(body, "rb") as fh:
            req = urllib.request.Request(
                f"{BASE_URL}/-/publish?{query}", data=fh, method="POST",
                headers={"Content-Type": "application/octet-stream",
                         "Content-Length": str(size)})
            try:
                with urllib.request.urlopen(req, timeout=120) as resp:
                    result = json.load(resp)
            except urllib.error.HTTPError as e:
                try:
                    detail = json.load(e).get("error", e.reason)
                except ValueError:
                    detail = e.reason
                die(f"server refused ({e.code}): {detail}")
            except urllib.error.URLError as e:
                die(f"cannot reach {BASE_URL} ({e.reason}); is this host "
                    "on Nebula?")

    if not result.get("ok"):
        die(f"publish failed: {result.get('error', result)}")
    print(BASE_URL + result["url"])


if __name__ == "__main__":
    main()
