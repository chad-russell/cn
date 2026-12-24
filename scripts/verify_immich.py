"""Verify the Immich quadlets on bees. Set IMMICH_API_KEY or IMMICH_EMAIL and
IMMICH_PASSWORD for authenticated checks. IMMICH_URL, IMMICH_EXPECT_VERSION and
IMMICH_VERIFY_BASELINE (JSON counts) override the local defaults."""

import argparse
from collections import Counter
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
from tempfile import NamedTemporaryFile
import time
import zlib

STATE = Path("/var/tmp/immich-verify-state.json")
QUADLET = Path(__file__).resolve().parents[1] / "hosts/bees/system-bubblebox/quadlets/immich-server.container"
EXTENSIONS = "cube,earthdistance,pg_trgm,unaccent,uuid-ossp,vector,vchord"
MIN_ASSETS = 1000


def now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class Report:
    def __init__(self, as_json):
        self.as_json = as_json
        self.counts = Counter()

    def check(self, name, passed, detail):
        status = "SKIP" if passed is None else "PASS" if passed else "FAIL"
        self.counts[status.lower()] += 1
        if self.as_json:
            print(json.dumps(dict(check=name, status=status, detail=detail)))
        else:
            print(f"  {status:4} {name:24} {detail}")

    def finish(self, url):
        counts = {key: self.counts[key] for key in ("pass", "fail", "skip")}
        result = "FAIL" if counts["fail"] else "PASS"
        if self.as_json:
            print(json.dumps(dict(summary=counts, result=result, url=url, ts=now())))
        else:
            print("\nSummary: " + ", ".join(f"{v} {k}" for k, v in counts.items()))
            print(f"RESULT: {result}")
            if counts["fail"]:
                print("Investigate on bees: journalctl -u immich-* ; podman logs immich-server")
        return int(bool(counts["fail"]))


def command(*args):
    """Return None on command failure, preserving empty successful output."""
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout.strip() if result.returncode == 0 else None


def check_host(report, version):
    for name in ("immich-server", "immich-machine-learning"):
        for unit in (f"{name}.service", f"systemd-{name}.service"):
            if command("systemctl", "is-active", "--quiet", unit) is not None:
                report.check("units", True, f"{unit} active")
                break
        else:
            report.check("units", False, f"no active unit for {name}")
    # A leftover NixOS stub can shadow the generated quadlet.
    if command("systemctl", "show", "-P", "FragmentPath", "immich-server.service"):
        source = command("systemctl", "show", "-P", "SourcePath", "immich-server.service")
        if not source or not source.endswith(".container"):
            report.check("units", False, "immich-server.service lacks a .container SourcePath")

    engine = shutil.which("podman") or shutil.which("docker")
    if not engine:
        report.check("containers", None, "no podman/docker CLI")
        return
    for name in ("immich-server", "systemd-immich-server"):
        info = command("sudo", "-n", engine, "inspect", "-f", "{{.Config.Image}} {{.State.Status}}", name)
        if info:
            report.check("image", info.endswith(f":v{version} running"), f"{name}: {info}; expected v{version} running")
            return
    report.check("containers", False, "no server container found")


def check_postgres(report):
    psql = ("sudo", "-n", "-u", "postgres", "psql")
    if command(*psql, "-Atc", "select 1") is None:
        report.check("db", None, "sudo -n -u postgres psql unavailable")
        return
    databases = command(*psql, "-Atc", "select datname from pg_database where datistemplate=false")
    role = command(*psql, "-Atc", "select rolname from pg_roles where rolname='immich'")
    report.check("db", "immich" in (databases or "").splitlines(), "check for immich database")
    report.check("db", role == "immich", "check for immich role")
    installed = command(*psql, "-d", "immich", "-Atc", "select extname from pg_extension")
    expected = set(os.getenv("EXPECTED_PG_EXTENSIONS", EXTENSIONS).split(","))
    missing = expected.difference((installed or "").splitlines())
    detail = "missing extensions: " + ", ".join(sorted(missing)) if missing else "pg extensions present"
    report.check("db", not missing, detail)


class API:
    def __init__(self, url):
        self.url = url.rstrip("/")
        self.header = ""

    def request(self, method, path, data=None, upload=None):
        # Credentials go through stdin. Never print login responses or curl arguments.
        args = ["curl", "-q", "-sS", "-X", method, self.url + path, "-w", "\n%{http_code}",
                "--max-time", "60" if upload else "30"]
        stdin = ""
        if self.header:
            args.extend(["-H", "@-"])
            stdin = self.header + "\n"
        if upload:
            timestamp = now()
            args.extend(["-F", f"assetData=@{upload};type=image/png;filename=loop-verify.png",
                         "-F", "filename=loop-verify.png", "-F", f"fileCreatedAt={timestamp}",
                         "-F", f"fileModifiedAt={timestamp}"])
        elif data is not None:
            args.extend(["-H", "Content-Type: application/json"])
            if path == "/auth/login":
                args.extend(["--data-binary", "@-"])
                stdin = json.dumps(data)
            else:
                args.extend(["--data-binary", json.dumps(data)])
        result = subprocess.run(args, input=stdin, capture_output=True, text=True)
        body, _, code = result.stdout.rpartition("\n")
        if result.returncode or not code.isdigit():
            return 0, None
        try:
            return int(code), json.loads(body) if body else None
        except ValueError:
            return int(code), None

    def authenticate(self, report):
        key = os.getenv("IMMICH_API_KEY")
        email, password = os.getenv("IMMICH_EMAIL"), os.getenv("IMMICH_PASSWORD")
        if key:
            self.header = f"x-api-key: {key}"
            code, body = self.request("GET", "/users/me")
            valid = code == 200 and isinstance(body, dict)
            report.check("auth", valid, f"API key validation: HTTP {code}")
            return valid
        if email and password:
            code, body = self.request("POST", "/auth/login", dict(email=email, password=password))
            token = body.get("accessToken") if isinstance(body, dict) else None
            if code != 201 or not token:
                report.check("auth", False, f"login failed: HTTP {code}")
                return False
            self.header = f"Authorization: Bearer {token}"
            code, body = self.request("POST", "/auth/validateToken")
            valid = code == 200 and isinstance(body, dict) and body.get("authStatus") is True
            report.check("auth", valid, f"validateToken: HTTP {code}")
            return valid
        report.check("auth", None, "no credentials")
        return False


def check_api(api, report, expected):
    for attempt in range(2):
        code, body = api.request("GET", "/server/ping")
        if code == 200 and isinstance(body, dict) and body.get("res") == "pong":
            report.check("ping", True, 'GET /server/ping -> {"res":"pong"}')
            break
        if attempt == 0:
            time.sleep(3)
    else:
        report.check("ping", False, f"GET /server/ping -> HTTP {code}")
    code, body = api.request("GET", "/server/version")
    version = "?"
    if isinstance(body, dict):
        version = body.get("version") or ".".join(str(body.get(k)) for k in ("major", "minor", "patch"))
    report.check("version", code == 200 and version == expected, f"server v{version}, expected v{expected}")


def check_library(api, report, record):
    code, body = api.request("GET", "/albums")
    albums = len(body) if code == 200 and isinstance(body, list) else -1
    report.check("albums", albums >= 0, f"GET /albums: HTTP {code}, {albums} albums")
    code, body = api.request("GET", "/assets/statistics")
    assets = body.get("total") if code == 200 and isinstance(body, dict) else None
    valid = isinstance(assets, int) and assets >= MIN_ASSETS
    report.check("assets", valid, f"{assets} assets (floor {MIN_ASSETS})")
    try:
        if record:
            if not valid or albums < 0 or report.counts["fail"]:
                report.check("record", False, "refusing to replace baseline after failed checks")
                return
            with NamedTemporaryFile("w", dir=STATE.parent, delete=False) as tmp:
                json.dump(dict(recorded=now(), albums=albums, assets=assets), tmp)
            os.replace(tmp.name, STATE)
            report.check("record", True, f"baseline written to {STATE}")
            return
        baseline = os.getenv("IMMICH_VERIFY_BASELINE") or (STATE.read_text() if STATE.exists() else None)
        if baseline is None:
            report.check("baseline", None, "no baseline recorded yet")
            return
        previous = json.loads(baseline)["assets"]
        report.check("drift", valid and previous >= 0 and assets >= previous * 0.95,
                     f"assets {previous} -> {assets} (maximum drop 5%)")
    except (OSError, ValueError, KeyError, TypeError) as exc:
        report.check("record" if record else "drift", False, f"baseline error: {exc}")


def tiny_png():
    """A real 2x2 RGB PNG with fresh random pixels for each smoke test."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    header = struct.pack(">IIBBBBB", 2, 2, 8, 2, 0, 0, 0)
    pixels = b"\0" + os.urandom(6) + b"\0" + os.urandom(6)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")


def resource_id(body):
    value = body.get("id") if isinstance(body, dict) else None
    return value if isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_-]+", value) else None


def upload_smoke(api, report, name, keep):
    with NamedTemporaryFile(suffix=".png") as image:
        image.write(tiny_png())
        image.flush()
        code, body = api.request("POST", "/assets", upload=image.name)
    # Duplicate and failed responses can identify somebody's existing photo.
    asset = resource_id(body)
    if code != 201 or not asset or body.get("status") != "created" or body.get("duplicate"):
        report.check("upload", False, f"upload did not confirm a new asset (HTTP {code}); skipping cleanup")
        return
    report.check("upload", True, f"uploaded asset {asset}")
    album = None
    try:
        if keep:
            code, albums = api.request("GET", "/albums")
            if code != 200 or not isinstance(albums, list):
                report.check("album", False, f"album lookup failed: HTTP {code}")
                return
            album = next((resource_id(a) for a in albums if isinstance(a, dict) and a.get("albumName") == name), None)
        if not album:
            code, body = api.request("POST", "/albums", {"albumName": name})
            album = resource_id(body) if code == 201 else None
        if not album:
            report.check("album", False, f"album create failed: HTTP {code}")
            return
        report.check("album", True, f"test album '{name}' ({album})")
        code, result = api.request("PUT", f"/albums/{album}/assets", {"ids": [asset]})
        if isinstance(result, list):
            added = any(resource_id(item) == asset and item.get("success") is True for item in result)
        else:
            item = result.get(asset) if isinstance(result, dict) else None
            added = isinstance(item, dict) and item.get("success") is True
        report.check("album", code == 200 and added, f"add asset to album: HTTP {code}")
    finally:
        code, _ = api.request("DELETE", "/assets", {"ids": [asset], "force": True})
        report.check("cleanup", code in (200, 204), f"delete test asset {asset}: HTTP {code}")
        if album and not keep:
            code, _ = api.request("DELETE", f"/albums/{album}")
            report.check("cleanup", code in (200, 204), f"delete test album {album}: HTTP {code}")


def main():
    parser = argparse.ArgumentParser(prog="verify-immich.sh", description=__doc__, allow_abbrev=False)
    parser.add_argument("--url", default=os.getenv("IMMICH_URL") or "http://127.0.0.1:2283/api")
    parser.add_argument("--mode", choices=("read", "upload"), default="read")
    parser.add_argument("--album", default="loop-verify-" + now().replace(":", "").replace("-", ""))
    parser.add_argument("--keep-album", action="store_true")
    parser.add_argument("--record", action="store_true", help="save baseline asset and album counts")
    parser.add_argument("--json", action="store_true", help="emit one JSON object per line")
    args = parser.parse_args()
    version = os.getenv("IMMICH_EXPECT_VERSION")
    if not version and QUADLET.is_file():
        match = re.search(r"^Image=.*:v?([0-9.]+)$", QUADLET.read_text(), re.MULTILINE)
        version = match[1] if match else None
    if not version:
        parser.error("cannot read pinned version; set IMMICH_EXPECT_VERSION")
    for tool in ("curl", "systemctl"):
        if not shutil.which(tool):
            parser.error(f"missing dependency: {tool}")
    report = Report(args.json)
    api = API(args.url)
    check_host(report, version)
    check_api(api, report, version)
    authenticated = api.authenticate(report)
    check_postgres(report)
    if authenticated:
        check_library(api, report, args.record)
        code, body = api.request("POST", "/search/smart", dict(query="person human", page=1, size=1))
        report.check("ml", code == 200 and isinstance(body, dict) and "assets" in body, f"smart search: HTTP {code}")
        if args.mode == "upload":
            upload_smoke(api, report, args.album, args.keep_album)
    else:
        for name in ("albums", "assets", "ml"):
            report.check(name, None, "no auth")
        if args.record:
            report.check("record", False, "cannot record baseline without auth")
        if args.mode == "upload":
            report.check("upload", None, "no auth")
    return report.finish(api.url)


if __name__ == "__main__":
    sys.exit(main())
