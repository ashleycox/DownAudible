from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

from downaudible_windows import maintenance as work
from downaudible_windows.live_library import NAME, commit, identity, read
from downaudible_windows.pacing import waiting
from downaudible_windows.state import load_settings, read_json


class MaintenanceTests(TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.doc = read_json(Path(__file__).with_name("portable-catalogue.json"))
        self.profile = self.doc["profiles"][0]
        self.file = self.root / "Author/Journey.m4b"
        self.file.parent.mkdir()
        self.file.write_bytes(b"audio")
        self.database = self.root / NAME
        commit(self.root, self.doc)
        self.settings = load_settings(self.root / "settings.json")
        self.settings.update(archive_root=str(self.root), profile_ids={"device": self.profile["id"]})
        config = self.settings["conversion"]
        config["additional"] = [dict(config, format="mp3", output_id="mp3")]
        self.queue = Mock(pending=False)
        self.queue.submit.return_value = 1
        self.frame = SimpleNamespace(store=SimpleNamespace(document=self.doc), settings=self.settings, queue=self.queue,
                                     writable_library=lambda: True, queue_settings=lambda: self.settings,
                                     show_transfers=Mock(), match_paths=lambda book: [],
                                     library=SimpleNamespace(active_account_id="device", all_accounts=False, _refresh_request=None,
                                                             catalogue={"device": {"pending": {"B000000011": "Journey"}}},
                                                             books=self.profile["books"]))

    def test_fixture_and_partial_update(self):
        self.assertEqual(read(self.root), self.doc)
        new = deepcopy(self.doc)
        new["profiles"][0]["collections"] = {}
        new["revision"] = identity()
        commit(self.root, new, self.doc["revision"], self.doc)
        self.assertEqual(read(self.root), new)
        self.assertEqual(list(self.database.parent.iterdir()), [self.database])
        with self.assertRaises(ValueError):
            commit(self.root, self.doc, self.doc["revision"])
        self.assertEqual(read(self.root), new)

    def test_damaged_catalogue_is_left_untouched(self):
        self.database.write_bytes(b"bad data")
        with self.assertRaises(ValueError):
            read(self.root)
        self.assertEqual(self.database.read_bytes(), b"bad data")
        self.assertEqual(self.file.read_bytes(), b"audio")

    def test_different_library_is_protected(self):
        with self.assertRaises(ValueError):
            read(self.root, expected=identity())
        self.assertEqual(read(self.root), self.doc)

    def test_purchased_missing_mp3_from_local_audio(self):
        self.settings["download"].update(convert=True, keepOriginal=False)
        rows = work.service.audit(work.audit_request(self.frame))["rows"]
        self.assertEqual(rows[0]["missing"], ["mp3"])
        self.assertTrue(work.matches_collection(rows[0], ["Purchased", "mp3"]))
        self.assertTrue(rows[1]["retired"])
        self.assertEqual(work.complete(self.frame, rows), 1)
        jobs, batch = self.queue.submit.call_args.args
        self.assertEqual(len(jobs), 1)
        self.assertEqual(jobs[0]["matched_sources"], [str(self.file)])
        self.assertEqual(jobs[0]["required_outputs"], ["mp3"])
        self.assertFalse(batch["automated"])

    def test_automation_is_opt_in_and_plus_is_separate(self):
        self.profile["books"][0]["isAudiblePlus"] = True
        rows = work.service.audit(work.audit_request(self.frame))["rows"]
        self.settings["background"]["purchases"] = True
        self.assertEqual(work.complete(self.frame, rows, automatic=True), 0)
        self.settings["background"]["plus"] = True
        self.assertEqual(work.complete(self.frame, rows, automatic=True), 1)
        self.assertTrue(self.queue.submit.call_args.args[1]["automated"])
        self.frame.show_transfers.assert_not_called()

    def test_schedule_and_drive_pauses(self):
        plan = dict(schedule=True, start=21, end=6, reserve=0)
        self.assertFalse(waiting(plan, self.root, hour=23))
        self.assertFalse(waiting(plan, self.root, hour=5))
        self.assertTrue(waiting(plan, self.root, hour=6))
        with patch("shutil.disk_usage", side_effect=OSError):
            self.assertIn("drive", waiting(plan, self.root, hour=23))
        self.assertIn("space", waiting(dict(plan, reserve=10**9), self.root, hour=23))

    def test_case_conflict_leaves_sources_in_place(self):
        change = dict(path="Author/Journey.m4b", destination="Target.m4b", size=5)
        request = dict(root=str(self.root), changes=[change, dict(change, destination="target.m4b")])
        with self.assertRaises(ValueError):
            work.service.prepare_changes(request)
        self.assertFalse((self.root / "Target.m4b").exists())
        self.assertTrue(self.file.exists())
