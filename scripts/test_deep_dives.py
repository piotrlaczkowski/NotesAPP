import datetime as dt
import json
from pathlib import Path
import tempfile
import unittest
import uuid
from unittest.mock import Mock
from build_wiki import build, parse_source
from run_deep_dives import run, slot, UTC


class ProjectResearchTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.notes = self.root / "notes"
        self.notes.mkdir()
        self.id = str(uuid.uuid4()).upper()
        self.plan = {"question": "Which coordination techniques have evidence?", "cadence": "weekly", "discover": False}
        self.day = dt.datetime(2026, 11, 23, 9, tzinfo=UTC)
        self.write_plan()
        (self.notes / "paper.md").write_text("---\ntitle: Evidence\ntags: [hive]\nurl: https://example.org/study\n---\n# Evidence\n\n## Content\n\nA measured result.")

    def write_plan(self, archived=False):
        fields = {"id": self.id, "title": "Hive", "tags": ["hive"], "project": self.plan, "archived": archived}
        (self.notes / "plan.md").write_text("---\n" + "\n".join(f"{k}: {json.dumps(v)}" for k,v in fields.items()) + "\n---\n# Hive")

    def reports(self):
        return list(self.notes.glob("research-digests/*.md"))

    def test_schedule_manual_request_and_archive_are_idempotent(self):
        self.assertEqual(run(self.root, self.day), 0)
        run(self.root, self.day + dt.timedelta(days=1))
        self.assertEqual(len(self.reports()), 1)
        report = parse_source(self.reports()[0].read_bytes(), self.reports()[0])
        self.assertEqual(report["projectID"], self.id)
        self.assertEqual(report["citations"][0]["url"], "https://example.org/study")
        self.plan.update(cadence="manual", requestID=str(uuid.uuid4()).upper())
        self.write_plan()
        run(self.root, self.day)
        run(self.root, self.day)
        self.assertEqual(len(self.reports()), 2)
        self.plan.update(cadence="daily")
        self.write_plan(archived=True)
        run(self.root, self.day + dt.timedelta(days=9))
        self.assertEqual(len(self.reports()), 2)
        build(self.root)
        catalog = json.loads((self.root / "wiki/library/catalog.json").read_text())
        self.assertNotIn("notes/plan.md", catalog)
        self.assertEqual(len(catalog), 3)

    def test_web_discovery_and_gemini_failure_resume(self):
        self.plan.update(discover=True, searchQuery="multi agent coordination")
        self.write_plan()
        search = Mock(return_value=([{"url":"https://example.org/repo", "title":"Repo","excerpt":"Test result"}], []))
        self.assertEqual(run(self.root, self.day, "fixture", search=search, analyze=Mock(side_effect=ValueError)), 1)
        self.assertEqual(len(self.reports()), 0)
        self.assertEqual(run(self.root, self.day, "fixture", search=search, analyze=lambda *args: ["Observation [1]"]), 0)
        self.assertEqual(len(self.reports()), 1)
        search.assert_called_with(["multi agent coordination"])
        text = self.reports()[0].read_text()
        self.assertIn("Observation [1]",text)
        self.assertIn("https://example.org/repo",text)

    def test_utc_calendar_slots(self):
        self.assertEqual(slot("monthly", self.day), "2026-11-01")
        self.assertEqual(slot("weekly", self.day.replace(hour=5)), "2026-11-16")
        self.assertIsNone(slot("manual", self.day))
