"""Exercise failure cases without editing the checkout or contacting a host."""

import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from scripts.repo_checks import bubblebox, caddy


class RepoChecks(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.errors = []

    def test_transitive_imports_and_include_cycle(self):
        nested = self.root / "nested"
        nested.mkdir()
        (nested / "base.toml").write_text('include = ["tools.toml"]\npackages = ["git"]')
        (nested / "tools.toml").write_text('include = ["../profile.toml"]\n[[imports]]\nname = "tool"')
        path = self.root / "profile.toml"
        path.write_text('include = ["nested/base.toml"]\npackages = ["rg"]')
        profile = bubblebox.read_toml(self.root, path, self.errors)
        roots = bubblebox.resolve_included_packages(self.root, path, profile, self.errors)
        self.assertEqual(roots, {"git", "rg", "tool"})
        self.assertEqual(self.errors, [])

    def test_bad_includes_are_both_reported(self):
        (self.root / "broken.toml").write_text('packages = [')
        profile = {"include": ["missing.toml", "broken.toml"]}
        bubblebox.resolve_included_packages(self.root, self.root / "profile.toml", profile, self.errors)
        self.assertEqual(len(self.errors), 2)
        self.assertIn("missing.toml: included profile not found", self.errors[0])
        self.assertIn("broken.toml: invalid TOML", self.errors[1])

    def test_directory_covers_children_but_not_a_sibling_symlink(self):
        files = self.root / "files"
        (files / "config").mkdir(parents=True)
        (files / "config" / "settings").touch()
        (files / "link").symlink_to("config")
        entries = [{"kind": "dir", "dst": "config"}]
        bubblebox.check_files(self.root, Path("demo"), entries, self.errors)
        self.assertEqual(self.errors, ["demo/files/link: orphan file not declared in demo/profile.toml"])

    def test_inline_quadlet_does_not_claim_a_file(self):
        (self.root / "quadlets").mkdir()
        (self.root / "quadlets" / "web.container").touch()
        entries = [{"name": "web.container", "content": "[Container]"}]
        bubblebox.check_quadlets(self.root, Path("demo"), entries, self.errors)
        self.assertEqual(len(self.errors), 1)
        self.assertIn("web.container: orphan quadlet", self.errors[0])

    def test_caddy_reports_unknown_placeholder_and_brace_with_line_numbers(self):
        route = self.root / "demo.caddy"
        route.write_text("@registry@ @bee.nebula@ # @ignored@\n@typo.nebula@\n}\n")
        caddy.check_syntax(self.root, [route], {"bee": "192.0.2.1"}, self.errors)
        self.assertEqual(len(self.errors), 2)
        self.assertIn("demo.caddy:2: unknown fleet placeholder '@typo.nebula@'", self.errors[0])
        self.assertIn("demo.caddy:3: unexpected closing", self.errors[1])
