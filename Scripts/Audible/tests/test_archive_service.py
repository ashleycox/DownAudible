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

    def test_duplicate_cannot_depend_on_incomplete_or_linked_audio(self):
        first, second = self.profile["groups"]
        item, = service.storage(self.request)["items"]
        for change in (dict(complete=False), dict(managed=False), dict(sizes=[4]), dict(recipe='{"bitrate":128}')):
            self.profile["groups"] = [dict(first, **change), second]
            self.assertFalse(any(i["safe"] for i in service.storage(self.request)["items"]))
            with self.assertRaises(ValueError):
                service.check_retirement(dict(self.request, changes=[item]))

    def test_staged_and_recovery_cleanup_requires_opt_in_age_and_owned_layout(self):
        partial = self.root / ".downaudible-incomplete"
        recovery = self.root / "DownAudible Library/Original Tags"
        old = time.time() - 10 * 86400
        for path in (partial / ("a" * 64) / "Conversion Source/Book.aax",
                     partial / ("b" * 64) / "audio/Book.aaxc", partial / "Other/Local.mp3",
                     recovery / ("c" * 32) / "Old.m4b"):
            path.parent.mkdir(parents=True)
            path.write_bytes(b"original")
            os.utime(path, (old, old))
        self.request.update(duplicates=False)
        self.assertFalse(service.storage(self.request)["items"])
        self.request.update(staged=True, originalTags=True)
        items = service.storage(self.request)["items"]
        self.assertEqual(sorted(i["kind"] for i in items), ["Original tags", "Staged audio", "Staged audio"])
        self.assertEqual(sum(i["safe"] for i in items), 2)
        os.utime(recovery / ("c" * 32), (old, old))
        item = next(i for i in service.storage(self.request)["items"] if i["kind"] == "Original tags")
        self.assertTrue(item["safe"])
        service.check_retirement(dict(self.request, root=str(recovery), changes=[item]))
        with self.assertRaises(ValueError):
            service.check_retirement(dict(self.request, root=str(recovery), changes=[item], age=20))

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

    def test_interruption_before_and_after_the_database_commit(self):
        item = dict(path="First.m4b", size=5, destination="Moved/One.m4b")
        request = dict(root=str(self.root), changes=[item], journal=str(self.root / "pending"))
        service.prepare_changes(request)
        moved = self.root / item["destination"]
        service.recover_media(dict(request, committed=False))
        self.assertFalse(moved.exists())
        self.assertTrue((self.root / item["path"]).exists())
        Path(request["journal"]).unlink()
        service.prepare_changes(request)
        remaining, = service.recover_media(dict(request, committed=True))["items"]
        self.assertEqual(remaining["path"], item["path"])
        moved.write_bytes(b"newer")
        self.assertTrue(service.recover_media(dict(request, committed=False))["conflicts"])
        self.assertTrue(service.recover_media(dict(request, committed=True))["conflicts"])
        self.assertEqual(moved.read_bytes(), b"newer")

    def test_interrupted_tag_edit_restores_only_the_expected_replacement(self):
        journal = self.root / "pending"
        backup = self.root / "DownAudible Library/Original Tags/group/First.m4b"
        backup.parent.mkdir(parents=True)
        backup.write_bytes(b"previous")
        path = self.root / "First.m4b"
        request = dict(root=str(self.root), journal=str(journal), committed=False)
        service.record_media(request, dict(path=path.name, replacement=service.digest(path),
                                           backup="group/First.m4b", checksum=service.digest(backup)))
        service.recover_media(request)
        self.assertEqual(path.read_bytes(), b"previous")
        service.recover_media(request)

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
