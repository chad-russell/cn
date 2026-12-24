import io
import os
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from scripts.updates import drift, gloo, upstream
from scripts.updates.__main__ import report
from scripts.updates.report import Result, Section


class Releases(unittest.TestCase):
    def test_precision_and_prerelease_order(self):
        key = upstream.version_key
        self.assertEqual(key("v1.2"), key("1.2.0"))
        self.assertEqual(key("16-alpine", 1), key("16.3", 1))
        self.assertEqual(key("12.4", 2), key("12.4.7", 2))
        self.assertLess(key("v2.0-rc2"), key("2.0-rc10"))
        self.assertLess(key("2.0-rc10"), key("2.0"))
        self.assertLess(key("1.9.8"), key("1.10"))

    @patch.dict(os.environ, {"GITHUB_TOKEN": "forgejo-only", "GH_API_TOKEN": ""})
    @patch("scripts.updates.upstream.fetch_json")
    def test_github_fallback_filters_unrelated_tags_and_drafts(self, fetch):
        releases = [{"tag_name": "v1.4-rc1"}, {"tag_name": "v1.3"},
                    {"tag_name": "v2.0", "draft": True}, {"tag_name": "v1.5", "prerelease": True}]
        fetch.side_effect = [{"tag_name": "cli-v3.0"}, releases]
        self.assertEqual(upstream.github("owner/repo", False), "v1.3")
        self.assertNotIn("forgejo-only", str(fetch.call_args_list))
        self.assertEqual(upstream.best_release(releases[:2], True), "v1.4-rc1")

    @patch("scripts.updates.upstream.fetch_json", return_value={"results": [
        {"name": "17-alpine"}, {"name": "20-beta-alpine"}, {"name": "19"}]})
    def test_docker_filter(self, fetch):
        pin = upstream.Pin("pg", "16-alpine", "library/postgres", "dockerhub", 1)
        self.assertEqual(pin.check().update, "- pg: 16-alpine -> 17-alpine")

    @patch("scripts.updates.upstream.fetch_json", side_effect=OSError())
    def test_pins_parse_and_each_outage_stays_local(self, fetch):
        rows = upstream.components().rows
        self.assertEqual(len(rows), 10)
        self.assertTrue(all(row.unreachable for row in rows))


class Drift(unittest.TestCase):
    def test_retired_and_deprecated(self):
        model = {"id": "gloo-demo"}
        self.assertIn("retired", gloo.compare(model, None).update)
        live = {"is_deprecated": True, "replacement_model": "other"}
        self.assertIn("Gloo routes it to other", gloo.compare(model, live).update)

    def test_rates_tolerance_and_effort_levels(self):
        model = dict(id="demo", cost=dict(input=1, output=1, cacheRead=1), contextWindow=100,
                     maxTokens=10, vision=True, reasoning=False, effortLevels=[])
        price = {"rate_per_1m_tokens": "1.0000001"}
        live = dict(pricing=dict(input=price, output=price, cache_read=price), context_window=100,
                    max_output_tokens=10, supports_vision=True, supports_reasoning=False)
        self.assertFalse(gloo.compare(model, live).update)
        live["pricing"]["cache_write"] = {"5m": {"rate_per_1m_tokens": "2"}, "default": price}
        live["reasoning"] = {"effort_levels": ["high"]}
        self.assertEqual(gloo.differences(model, live), ["cache write $0 -> $2", "effort levels  -> high"])

    @patch("scripts.updates.drift.Cache")
    def test_profile_errors_are_visible_and_read_only(self, cache):
        cache.return_value.latest.side_effect = OSError("offline")
        section = drift.profiles()
        self.assertEqual(len(section.rows), 6)
        self.assertTrue(all(row.unreachable for row in section.rows))
        cache.return_value.verify_descriptor.assert_not_called()

    @patch("scripts.updates.__main__.notify")
    def test_failure_status_and_notification_gate(self, notify):
        section = Section("", ("Status",), [Result(("down",), unreachable=True)])
        with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            self.assertEqual(report([section], Path("env")), 1)
            section.rows.append(Result(("new",), "- new"))
            self.assertEqual(report([section], None), 0)
            notify.assert_not_called()
            self.assertEqual(report([section], Path("env")), 0)
            notify.assert_called_once_with(["- new"], Path("env"))
