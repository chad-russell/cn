"""Run the drill against a disposable restic stub and real SQLite files."""

from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


DRILL = Path(__file__).resolve().parents[1] / "verify-restic-restore.sh"
STUB = '''
import json, os, sys, shutil
from pathlib import Path

root = Path(os.environ["TMPDIR"])
mode = os.environ["CASE"]
cmd, *args = sys.argv[1:]
if cmd == "snapshots":
    print(json.dumps([dict(id="abcd1234"*8, short_id="abcd1234", time="2026-12-01T00:00:00Z")]))
elif cmd == "ls":
    if mode == "empty":
        sys.exit(0)
    for file in ("demo one.db", "other.sqlite", "other.sqlite-wal"):
        print(json.dumps(dict(struct_type="node", type="file", path="/data/" + file)))
    if mode == "partial":
        sys.exit(1)
elif cmd == "restore":
    target = Path(args[args.index("--target") + 1])
    assert target.parent == root and target.stat().st_mode & 0o777 == 0o700
    assert "/data/other.sqlite-wal" in args and "/data/other.sqlite-shm" in args
    (root / "restore-called").touch()
    (target / "data").mkdir()
    shutil.copy(root / "fixture", target / "data/demo one.db")
    if mode != "missing":
        shutil.copy(root / "fixture", target / "data/other.sqlite")
    if mode != "missing-wal":
        (target / "data/other.sqlite-wal").touch()
    if mode == "corrupt":
        (target / "data/demo one.db").write_bytes(b"SQLite format 3\\x00" + b"x" * 300)
else:
    sys.exit(2)
'''


class Restore(unittest.TestCase):
    def drill(self, mode):
        root = Path(self.enterContext(TemporaryDirectory())).resolve()
        with sqlite3.connect(root / "fixture") as conn:
            conn.execute("create table sample (id integer)")
        conn.close()
        # Only the stub can resolve as restic; there is no network or sudo fallback.
        for command in ("bash", "python3", "dirname"):
            (root / command).symlink_to(shutil.which(command))
        stub = root / "restic"
        stub.write_text(f"#!{sys.executable}\n" + STUB)
        stub.chmod(0o700)
        result = subprocess.run(
            [DRILL, "--repo", "nas", "--host", "fixture", "--password-file", root / "fixture"],
            env={"PATH": str(root), "TMPDIR": str(root), "CASE": mode}, text=True, capture_output=True,
        )
        self.assertFalse(list(root.glob("restic-restore-drill.*")))
        self.assertEqual((root / "restore-called").exists(), mode not in ("partial", "empty"), result.stderr)
        return result

    def test_success(self):
        result = self.drill("normal")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("checked=2", result.stdout)

    def test_discovery_failure_stops_before_restore(self):
        for case in ("partial", "empty"):
            with self.subTest(case=case):
                self.assertEqual(self.drill(case).returncode, 1)

    def test_corruption_fails(self):
        self.assertEqual(self.drill("corrupt").returncode, 1)

    def test_partial_restore_never_passes(self):
        for case in ("missing", "missing-wal"):
            with self.subTest(case=case):
                result = self.drill(case)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("missing", result.stderr)
