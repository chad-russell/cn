import io
import tomllib
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

from scripts.updates.bubblebox import Cache, DEFAULT_CACHE, LOCK_FILES
from scripts.updates.refresh import compute_generation_id, refresh


class CacheTests(unittest.TestCase):
    @patch("scripts.updates.bubblebox.urlopen")
    def test_normalize_and_cache_by_origin(self, request):
        cache = Cache("test")
        response = request.return_value.__enter__.return_value
        response.read.return_value = b"A" * 64 + b"\n"
        response.status = 200
        for _ in range(2):
            digest = cache.latest(DEFAULT_CACHE, "rg")
            self.assertEqual(digest, "a" * 64)
            cache.verify_descriptor(DEFAULT_CACHE, digest)
        self.assertEqual(request.call_count, 2)
        self.assertEqual(request.call_args.args[0].get_method(), "HEAD")
        cache.latest("https://other.invalid", "rg")
        self.assertEqual(request.call_count, 3)

    @patch("scripts.updates.bubblebox.urlopen")
    def test_invalid_digest_is_cached_as_a_failure(self, request):
        request.return_value.__enter__.return_value.read.return_value = b"bad"
        cache = Cache("test")
        for _ in range(2):
            with self.assertRaises((OSError, ValueError)):
                cache.latest(DEFAULT_CACHE, "rg")
        request.assert_called_once()


class RefreshTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.enterContext(redirect_stdout(io.StringIO()))
        self.path = self.root / LOCK_FILES[0]
        self.path.parent.mkdir(parents=True)
        self.text = '''id = "old"
created_at = 1
[[package]]
name = "rg"
digest = "old"
[[package]]
name = "oci"
digest = "untouched"
[package.origin]
kind = "import"
# keep this comment
'''
        self.path.write_text(self.text)
        self.cache = Mock(spec=Cache)
        self.cache.latest.return_value = "a" * 64

    def test_preview_and_write_agree_and_preserve_imports(self):
        plan = refresh(self.root, self.cache, True, 42)
        self.assertEqual(self.path.read_text(), self.text)
        self.assertEqual(refresh(self.root, self.cache, False, 42), plan)
        self.assertEqual(plan["changed_packages"], ["rg"])
        self.assertEqual(self.cache.latest.call_count, 2)
        text = self.path.read_text()
        self.assertIn("# keep this comment", text)
        doc = tomllib.loads(text)
        self.assertEqual(doc["id"], compute_generation_id(doc))
        self.assertEqual(doc["created_at"], 42)
        self.assertEqual([p["digest"] for p in doc["package"]], ["a" * 64, "untouched"])

    def test_late_descriptor_failure_leaves_earlier_profiles_untouched(self):
        other = self.root / LOCK_FILES[1]
        other.parent.mkdir(parents=True)
        other.write_text(self.text)
        self.cache.verify_descriptor.side_effect = [None, OSError("missing")]
        with self.assertRaisesRegex(ValueError, "missing"):
            refresh(self.root, self.cache, False, 42)
        self.assertEqual(self.path.read_text(), self.text)

    def test_unsupported_format_fails_before_writing(self):
        text = self.text.replace('digest = "old"', "digest = 'old'")
        self.path.write_text(text)
        with self.assertRaisesRegex(ValueError, "round-trip"):
            refresh(self.root, self.cache, False, 42)
        self.assertEqual(self.path.read_text(), text)
