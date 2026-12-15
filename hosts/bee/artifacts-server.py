#!/usr/bin/env python3
"""artifacts-server — static file server + tiny JSON API for ~/artifacts.

Serves GET/HEAD like python -m http.server, plus:
  POST /-/publish  ?slug=&kind=file|tar[&title=&lane=&source=&supersedes=]
                   raw body = the file bytes (kind=file) or an uncompressed
                   tar of a folder's contents (kind=tar). Stages, swaps into
                   place atomically, writes the .meta sidecar, reindexes,
                   and returns {"ok", "slug", "url"}. Used by the
                   fleet-wide `publish-artifact` CLI (pkgs/publish-artifact)
                   so any Nebula host can publish, not just bee.
  POST /-/delete   body: slug=<slug> (form or {"slug": ...}) — removes the
                   artifact + its meta sidecar, then reindexes
  POST /-/reindex  rescan ~/artifacts → rewrite manifest.json
  GET  /-/health   {"ok": true, ...}

Deliberately stdlib-only. Nebula-bound; the trust boundary is the overlay
(see cn AGENTS.md). Slug validation is strict and protected paths are not
deletable. Replaces the hermes-era `python -m http.server` user unit
(2026-09-07) now that the catalog needs delete/reindex.
"""
import argparse
import html
import json
import os
import re
import shutil
import tarfile
import threading
import time
import uuid
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

PROTECTED = {"index.html", "manifest.json", "assets", ".meta"}
SLUG_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
TITLE_RE = re.compile(r"<title[^>]*>(.*?)</title>", re.IGNORECASE | re.DOTALL)
SKIP_PREFIXES = (".",)  # dotfiles/dirs (incl. .meta, .staging-*, *.trash-)
MAX_BYTES = 100 * 1024 * 1024  # per-artifact cap (upload and unpacked size)
LANES = {"glen", "gloo"}

ROOT = os.path.expanduser("~/artifacts")
_lock = threading.Lock()  # manifest writes
_publish_lock = threading.Lock()  # slug swaps + meta sidecars


class PublishError(Exception):
    def __init__(self, code: int, msg: str):
        super().__init__(msg)
        self.code = code


def sanitize(raw: str) -> str:
    slug = re.sub(r"[^A-Za-z0-9._-]", "-", raw.strip())
    return re.sub(r"-{2,}", "-", slug).strip("-.")


def publish(params: dict, body_path: str) -> dict:
    """Stage an uploaded body under ROOT and swap it into place as <slug>."""
    slug = sanitize(params.get("slug", ""))
    kind = params.get("kind", "file")
    lane = params.get("lane", "glen")
    if not slug or not SLUG_RE.match(slug) or slug in PROTECTED:
        raise PublishError(400, "bad or reserved slug")
    if kind not in ("file", "tar"):
        raise PublishError(400, "kind must be file or tar")
    if lane not in LANES:
        raise PublishError(400, f"lane must be one of {sorted(LANES)}")

    staging = os.path.join(ROOT, f".staging-{uuid.uuid4().hex[:8]}")
    os.makedirs(staging)
    payload = os.path.join(staging, slug)
    try:
        if kind == "file":
            os.replace(body_path, payload)
        else:
            os.makedirs(payload)
            try:
                with tarfile.open(body_path, mode="r:") as tf:
                    members = tf.getmembers()
                    if sum(m.size for m in members) > MAX_BYTES:
                        raise PublishError(413, "unpacked size exceeds 100MB")
                    # "data" filter: no absolute paths, no .. escapes, no
                    # links pointing outside, no device files.
                    tf.extractall(payload, members=members, filter="data")
            except (tarfile.TarError, OSError) as e:
                raise PublishError(400, f"bad tar: {e}") from e

        meta_dir = os.path.join(ROOT, ".meta")
        meta_path = os.path.join(meta_dir, f"{slug}.json")
        final = os.path.join(ROOT, slug)
        with _publish_lock:
            meta = {}
            try:
                with open(meta_path) as fh:
                    meta = json.load(fh)
            except (ValueError, OSError):
                pass
            now = time.strftime("%Y-%m-%dT%H:%M:%S%z")
            meta.update({
                "slug": slug,
                "title": params.get("title") or meta.get("title") or slug,
                "type": "dir" if kind == "tar" else "file",
                "lane": lane,
                "created": meta.get("created", now),
                "modified": now,
                "source": params.get("source") or meta.get("source", ""),
                "supersedes": (params.get("supersedes")
                               or meta.get("supersedes", "")),
            })
            meta_tmp = os.path.join(staging, "meta.json")
            with open(meta_tmp, "w") as fh:
                json.dump(meta, fh, indent=1)

            # old aside, new in, old gone — readers never see a partial page
            trash = None
            if os.path.lexists(final):
                trash = final + f".trash-{uuid.uuid4().hex[:6]}"
                os.rename(final, trash)
            os.rename(payload, final)
            os.replace(meta_tmp, meta_path)
        if trash:
            shutil.rmtree(trash, ignore_errors=True) \
                if os.path.isdir(trash) else os.remove(trash)
    finally:
        shutil.rmtree(staging, ignore_errors=True)

    reindex()
    return {"ok": True, "slug": slug,
            "url": f"/{slug}/" if kind == "tar" else f"/{slug}"}


def scan() -> list:
    metas = {}
    meta_dir = os.path.join(ROOT, ".meta")
    if os.path.isdir(meta_dir):
        for f in os.listdir(meta_dir):
            if f.endswith(".json"):
                try:
                    with open(os.path.join(meta_dir, f)) as fh:
                        metas[f[:-5]] = json.load(fh)
                except (ValueError, OSError):
                    pass
    out = []
    for name in sorted(os.listdir(ROOT)):
        path = os.path.join(ROOT, name)
        if name in PROTECTED or name.startswith(SKIP_PREFIXES):
            continue
        if name == "index.html" or name == "manifest.json":
            continue
        if ".trash-" in name or name.endswith(".meta.json"):
            continue
        is_dir = os.path.isdir(path)
        slug = name if not is_dir else name
        meta = metas.get(slug, {})
        title = meta.get("title") or slug
        if not meta.get("title") and not is_dir:
            try:
                head = open(path, "rb").read(65536).decode("utf-8", "ignore")
                m = TITLE_RE.search(head)
                if m:
                    title = html.unescape(m.group(1).strip())[:120]
            except OSError:
                pass
        st = os.stat(path)
        out.append({
            "slug": slug,
            "type": "dir" if is_dir else "file",
            "title": title,
            "lane": meta.get("lane", ""),
            "created": meta.get("created") or time.strftime(
                "%Y-%m-%dT%H:%M:%S", time.localtime(st.st_mtime)),
            "modified": time.strftime(
                "%Y-%m-%dT%H:%M:%S", time.localtime(st.st_mtime)),
            "source": meta.get("source", ""),
            "supersedes": meta.get("supersedes", ""),
            "url": f"/{slug}/" if is_dir else f"/{slug}",
            "size": st.st_size if not is_dir else sum(
                os.path.getsize(os.path.join(r, f))
                for r, _, fs in os.walk(path) for f in fs),
        })
    out.sort(key=lambda a: a["created"], reverse=True)
    return out


def reindex() -> dict:
    with _lock:
        manifest = {"generated": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
                    "artifacts": scan()}
        tmp = os.path.join(ROOT, ".manifest.tmp")
        with open(tmp, "w") as fh:
            json.dump(manifest, fh, indent=1)
        os.replace(tmp, os.path.join(ROOT, "manifest.json"))
    return manifest


class Handler(SimpleHTTPRequestHandler):
    server_version = "ArtifactsServer/1.0"

    def log_message(self, fmt, *args):  # journald-friendly one-liners
        print("%s - %s" % (self.address_string(), fmt % args))

    # -- JSON API --------------------------------------------------------
    def _json(self, code: int, obj: dict):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        if self.path == "/-/health":
            self._json(200, {"ok": True, "root": ROOT,
                             "generated": time.strftime("%H:%M:%S")})
        else:
            super().do_GET()

    def _publish(self):
        try:
            length = int(self.headers.get("Content-Length") or -1)
        except ValueError:
            length = -1
        if length < 0:
            return self._json(411, {"ok": False,
                                    "error": "Content-Length required"})
        if length > MAX_BYTES:
            return self._json(413, {"ok": False,
                                    "error": "upload exceeds 100MB"})
        params = {k: v[0] for k, v in
                  parse_qs(urlsplit(self.path).query).items()}
        # Spool to a dotfile under ROOT (same filesystem → rename is atomic).
        body_path = os.path.join(ROOT, f".upload-{uuid.uuid4().hex[:8]}")
        try:
            with open(body_path, "wb") as fh:
                remaining = length
                while remaining:
                    chunk = self.rfile.read(min(remaining, 1 << 20))
                    if not chunk:
                        return self._json(400, {"ok": False,
                                                "error": "short body"})
                    fh.write(chunk)
                    remaining -= len(chunk)
            result = publish(params, body_path)
            print(f"published {result['slug']} "
                  f"(lane={params.get('lane', 'glen')}, {length} bytes)", flush=True)
            return self._json(200, result)
        except PublishError as e:
            return self._json(e.code, {"ok": False, "error": str(e)})
        finally:
            if os.path.exists(body_path):
                os.remove(body_path)

    def do_POST(self):  # noqa: N802
        if urlsplit(self.path).path == "/-/publish":
            return self._publish()
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length).decode("utf-8", "replace") if length else ""
        if self.headers.get("Content-Type", "").startswith("application/json"):
            try:
                data = json.loads(raw or "{}")
            except ValueError:
                return self._json(400, {"ok": False, "error": "bad json"})
        else:
            data = {k: v[0] for k, v in parse_qs(raw).items()}

        if self.path == "/-/reindex":
            m = reindex()
            return self._json(200, {"ok": True, "count": len(m["artifacts"])})

        if self.path == "/-/delete":
            slug = str(data.get("slug", ""))
            if not SLUG_RE.match(slug) or slug in PROTECTED:
                return self._json(400, {"ok": False, "error": "bad slug"})
            target = os.path.join(ROOT, slug)
            real = os.path.realpath(target)
            if not real.startswith(os.path.realpath(ROOT) + os.sep):
                return self._json(400, {"ok": False, "error": "escape"})
            if not os.path.lexists(target):
                return self._json(404, {"ok": False, "error": "no such artifact"})
            shutil.rmtree(target, ignore_errors=True) \
                if os.path.isdir(target) else os.remove(target)
            meta = os.path.join(ROOT, ".meta", f"{slug}.json")
            if os.path.exists(meta):
                os.remove(meta)
            m = reindex()
            return self._json(200, {"ok": True, "slug": slug,
                                    "remaining": len(m["artifacts"])})

        self._json(404, {"ok": False, "error": "unknown endpoint"})


def main():
    global ROOT
    ap = argparse.ArgumentParser()
    ap.add_argument("--bind", default="10.10.0.12")
    ap.add_argument("--port", type=int, default=8910)
    ap.add_argument("--root", default=ROOT)
    args = ap.parse_args()
    ROOT = os.path.realpath(args.root)
    os.chdir(ROOT)
    os.makedirs(os.path.join(ROOT, ".meta"), exist_ok=True)
    reindex()
    httpd = ThreadingHTTPServer((args.bind, args.port), Handler)
    print(f"artifacts-server: serving {ROOT} on {args.bind}:{args.port}")
    httpd.serve_forever()


if __name__ == "__main__":
    main()
