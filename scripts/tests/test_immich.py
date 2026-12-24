"""Run the real CLI with only fixture programs available for external calls."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "verify-immich.sh"
STUB = '''
import json, os, sys
from pathlib import Path

name = Path(sys.argv[0]).name
args = sys.argv[1:]
case = os.environ["CASE"]
if name == "systemctl":
    sys.exit(0)
if name == "sudo":
    sys.exit(1)
assert name == "curl"
url = next(a for a in args if a.startswith("https://fixture.invalid/api/"))
key = args[args.index("-X") + 1] + " " + url.split("/api/")[1]
with Path("requests").open("a") as f:
    print(key, file=f)
replies = {
    "GET server/ping": (200, {"res":"pong"}),
    "GET server/version": (200, {"major":3,"minor":4,"patch":2}),
    "GET users/me": (401 if case == "denied" else 200, {}),
    "POST auth/login": (201, {"accessToken":"fixture"}),
    "POST auth/validateToken": (200, {"authStatus":False}),
    "GET albums": (200, []),
    "GET assets/statistics": (200, {"total":1800 if case == "loss" else 2000}),
    "POST search/smart": (200, {"assets":{"total":1}}),
    "POST assets": (201, {"id":"new", "status":"created"}),
    "POST albums": (201, {"id":"album"}),
    "PUT albums/album/assets": (200, [{"id":"new", "success":case != "add-failed"}]),
    "DELETE assets": (204, None),
    "DELETE albums/album": (204, None),
}
if case == "duplicate":
    replies["POST assets"] = (200, {"id":"existing", "status":"duplicate"})
if case == "album-failed":
    replies["POST albums"] = (409, {"id":"existing"})
code, data = replies[key]
print(json.dumps(data) if data is not None else "")
print(code, end="")
'''


class Immich(unittest.TestCase):
    def check_stack(self, case, *flags):
        root = Path(self.enterContext(TemporaryDirectory()))
        for command in ("bash", "python3", "dirname"):
            (root / command).symlink_to(shutil.which(command))
        for name in ("curl", "systemctl", "sudo"):
            stub = root / name
            stub.write_text(f"#!{sys.executable}\n" + STUB)
            stub.chmod(0o700)
        env = {"PATH": str(root), "CASE": case, "IMMICH_URL": "https://fixture.invalid/api",
               "IMMICH_EXPECT_VERSION": "3.4.2", "IMMICH_VERIFY_BASELINE": '{"albums":1,"assets":2000}'}
        if case == "invalid-token":
            env.update(IMMICH_EMAIL="user@fixture.invalid", IMMICH_PASSWORD="test")
        elif case != "anonymous":
            env["IMMICH_API_KEY"] = "fixture"
        result = subprocess.run([SCRIPT, *flags], cwd=root, env=env, capture_output=True, text=True)
        return result, (root / "requests").read_text().splitlines()

    def test_read_only_json(self):
        result, calls = self.check_stack("ok", "--json")
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(rows[-1]["result"], "PASS")
        self.assertNotIn("POST assets", calls)

    def test_loss_fails(self):
        result, _ = self.check_stack("loss")
        self.assertEqual(result.returncode, 1)
        self.assertIn("drift", result.stdout)

    def test_duplicate_must_never_be_deleted(self):
        result, calls = self.check_stack("duplicate", "--mode", "upload")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(calls[-1], "POST assets")

    def test_failed_album_creation_only_cleans_up_new_asset(self):
        result, calls = self.check_stack("album-failed", "--mode", "upload")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(calls[-2:], ["POST albums", "DELETE assets"])

    def test_cleanup_after_album_add(self):
        for case, status in (("ok", 0), ("add-failed", 1)):
            with self.subTest(case=case):
                result, calls = self.check_stack(case, "--mode", "upload")
                self.assertEqual(result.returncode, status, result.stdout)
                self.assertEqual(calls[-2:], ["DELETE assets", "DELETE albums/album"])

    def test_rejected_auth_cannot_write(self):
        for case in ("denied", "invalid-token"):
            with self.subTest(case=case):
                result, calls = self.check_stack(case, "--mode", "upload")
                self.assertEqual(result.returncode, 1)
                self.assertNotIn("POST assets", calls)

    def test_anonymous_skips_private_checks(self):
        result, calls = self.check_stack("anonymous", "--mode", "upload")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls, ["GET server/ping", "GET server/version"])

    def test_keep_album_only_deletes_asset(self):
        result, calls = self.check_stack("ok", "--mode", "upload", "--keep-album")
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls[-1], "DELETE assets")
        self.assertNotIn("DELETE albums/album", calls)
