import json
import datetime as dt
from weekly_review import review
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock
from build_wiki import build, local_brief, parse_source, slug


class WikiTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.note = self.root / "notes" / "papers" / "a.md"
        self.note.parent.mkdir(parents=True)
        self.note.write_text("---\ntitle: Source A\nid: a\ntags: [retrieval, vectors]\n---\n# Source A\n\n## Summary\n\nMeasured recall.\n\n## Content\n\nEvidence about recall.")
        self.out = self.root / "wiki" / "library"

    def catalogue(self):
        return json.loads((self.out / "catalog.json").read_text())

    def test_existing_sources_idempotent_and_linked(self):
        self.note.with_name("b.md").write_text("---\ntitle: Second\ntags: [retrieval]\n---\n# Second\n\n## Content\n\nSecond observation")
        originals = {p: p.read_bytes() for p in self.root.glob("notes/**/*.md")}
        build(self.root)
        prior = {p: p.read_bytes() for p in self.out.rglob("*") if p.is_file()}
        build(self.root)
        self.assertEqual(prior, {p: p.read_bytes() for p in self.out.rglob("*") if p.is_file()})
        self.assertEqual(originals, {p: p.read_bytes() for p in self.root.glob("notes/**/*.md")})
        self.assertIn("Related sources", (self.out / "sources" / (slug("notes/papers/a.md") + ".md")).read_text())
        self.assertIn("Measured recall", (self.out / "topics" / (slug("retrieval") + ".md")).read_text())

    def test_gemini_cache_is_revision_scoped_and_errors_retry(self):
        def generate(source, model, key):
            return {**local_brief(source), "model": model, "contribution": "Measured recall", "guide": {"problem": "Recall"}}
        mock = Mock(side_effect=generate)
        build(self.root, "fixture", "example-model", analyze=mock)
        build(self.root, "fixture", "example-model", analyze=mock)
        self.assertEqual(mock.call_count, 1)
        self.note.write_text(self.note.read_text() + "\nNew evidence.")
        self.assertEqual(build(self.root, "fixture", "example-model", analyze=Mock(side_effect=ValueError)), 1)
        self.assertIsNone(self.catalogue()["notes/papers/a.md"]["model"])
        build(self.root, "fixture", "example-model", analyze=mock)
        self.assertEqual(mock.call_count, 2)
        self.assertEqual(self.catalogue()["notes/papers/a.md"]["contribution"], "Measured recall")

    def test_device_review_keeps_evidence_and_manual_tags_in_wiki(self):
        fields = {"assessment": {"model": "device-model", "evidence": ["Measured on two splits."], "limitations": ["Unverified at scale."]},
                  "manualTags": ["Hive"], "summary": "Reviewed source"}
        self.note.write_text("---\n" + "\n".join(f"{k}: {json.dumps(v)}" for k, v in fields.items()) + "\n---\n# Reviewed")
        generate = Mock(side_effect=AssertionError("A device review was submitted again"))
        build(self.root, "fixture", "workflow-model", analyze=generate)
        generate.assert_not_called()
        entry = self.catalogue()["notes/papers/a.md"]
        self.assertIn("hive", entry["topics"])
        self.assertEqual(entry["model"], "device-model")
        page = (self.out / "sources" / (slug("notes/papers/a.md") + ".md")).read_text()
        self.assertIn("Measured on two splits.", page)
        self.assertIn("Unverified at scale.", page)

    def test_latest_archive_wins_even_with_a_legacy_duplicate(self):
        folder = self.root / "notes/general"
        folder.mkdir()
        (folder / "legacy.md").write_text(self.note.read_text())
        build(self.root)
        self.assertEqual(len(self.catalogue()), 1)
        self.note.write_text(self.note.read_text().replace("id: a", "id: a\nmodified: 2026-01-01\narchived: true"))
        build(self.root)
        self.assertEqual(self.catalogue(), {})
        self.assertFalse(any((self.out / "sources").glob("*.md")))
        self.assertTrue((folder / "legacy.md").is_file())

    def test_weekly_review_links_only_valid_citations(self):
        self.note.write_text(self.note.read_text().replace("id: a", "id: a\ndate: 2026-02-02"))
        build(self.root)
        def synthesize(*args):
            return {"findings": [{"text": "Recall improved in this source", "sources": [1, 900]}, {"text": "Unsupported", "sources": [801]}]}
        report = review(self.root, dt.date(2026, 2, 4), "fixture", generate=synthesize)
        text = report.read_text()
        self.assertIn("Recall improved", text)
        self.assertNotIn("Unsupported", text)
        self.assertNotIn("[900]", text)
        self.assertIsNone(review(self.root, dt.date(2026, 3, 4)))
