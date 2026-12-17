import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import time
import unittest
from unittest.mock import patch

import archive_service as service


class ArchiveServiceTests(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.profile = dict(id="A", books=[dict(asin="B01", title="Example", durationSeconds=600)], groups=[])
        self.request = dict(root=str(self.root), action="storage", profiles=[self.profile], age=7, duplicates=True,
                            cache=str(self.root / ".cache"))
        for name in ("First.m4b", "Second.m4b"):
            (self.root / name).write_bytes(b"music")
            self.profile["groups"].append(dict(paths=[name], sizes=[5], kind="converted", asin="B01",
                                               complete=True, managed=True))

    def test_duplicate_cache_does_not_authorize_deletion(self):
        item, = service.run(self.request)["items"]
        self.assertTrue(item["safe"])
        with patch.object(service, "digest", side_effect=AssertionError("cache should be used")):
            self.assertEqual([item], service.run(self.request)["items"])
        (self.root / item["keep"]).write_bytes(b"other")
        result = service.run(dict(action="verify", root=str(self.root), changes=[item]))
        self.assertIn("problem", result)
        self.assertTrue((self.root / item["path"]).exists())

    def test_new_link_protects_duplicate_after_preview(self):
        item, = service.storage(self.request)["items"]
        request = dict(self.request, changes=[item])
        service.check_retirement(request)
        with self.assertRaises(ValueError):
            service.check_retirement(dict(request, protected=[item["path"]]))
        self.profile["groups"][0]["asin"] = "B02"
        with self.assertRaises(ValueError):
            service.check_retirement(request)

    def test_other_titles_links_and_external_audio_protected(self):
        self.profile["groups"][0]["asin"] = "B02"
        (self.root / "Unmatched.mp3").write_bytes(b"music")
        items = service.run(self.request)["items"]
        self.assertEqual(len(items), 2)
        self.assertFalse(any(i["safe"] for i in items))
        self.request["protected"] = ["First.m4b", "Second.m4b"]
        self.assertFalse(any(i["safe"] for i in service.run(self.request)["items"]))

    def test_age_limit_and_moved_file(self):
        folder = self.root / ".downaudible-incomplete"
        folder.mkdir()
        partial = folder / "Book.aax.partial"
        partial.write_bytes(b"incomplete")
        self.request["duplicates"] = False
        self.assertFalse(service.storage(self.request)["items"][0]["safe"])
        old = time.time() - 8 * 86400
        os.utime(partial, (old, old))
        item, = service.storage(self.request)["items"]
        self.assertTrue(item["safe"])
        partial.write_bytes(b"resumed")
        with self.assertRaises(ValueError):
            service.check_retirement(dict(root=str(folder), changes=[item]))

    def test_failed_publication_and_changed_source(self):
        request = dict(root=str(self.root), changes=[dict(path="First.m4b", size=5, destination="Book/One.m4b")])
        with patch.object(service.shutil, "copyfileobj", side_effect=OSError("disk full")):
            with self.assertRaises(OSError):
                service.prepare_changes(request)
        self.assertFalse((self.root / "Book/One.m4b").exists())
        published = service.prepare_changes(request)
        (self.root / "First.m4b").write_bytes(b"other")
        with self.assertRaises(ValueError):
            service.check_retirement(dict(request, changes=published["items"]))
        self.assertEqual((self.root / "Book/One.m4b").read_bytes(), b"music")

    def test_rejects_outside_and_reserved_paths(self):
        for name in ("../Test.m4b", "DownAudible Library/Book.m4b", str(self.root / "First.m4b")):
            with self.subTest(name=name), self.assertRaises(ValueError):
                service.checked(self.root, name)

    def test_normalises_recipes_and_distinguishes_same_format(self):
        self.profile["groups"][0]["settings"] = json.dumps(dict(format="m4b", sampleRate=44100))
        result = service.audit(dict(root=str(self.root), profile=self.profile, keepOriginal=False, includePDF=False,
                                    outputs=[dict(id="first", recipe=dict(format="m4b", sample_rate=44100)),
                                             dict(id="second", recipe=dict(format="m4b", sample_rate=48000))]))
        row, = result["rows"]
        self.assertEqual(row["missing"], ["second"])
        self.assertEqual(row["choices"], {"first": ["First.m4b"]})
        self.assertEqual(row["estimatedBytes"], 7200000)
