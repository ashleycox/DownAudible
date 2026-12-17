from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from downaudible_windows.library_catalog import Catalogue
from downaudible_windows.live_library import LibraryStore, NAME, commit, identity, read
from downaudible_windows.state import load_settings, read_json, write_json


class LibraryTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name).resolve()
        self.home = self.folder / "PC"
        self.root = self.folder / "Books"
        self.root.mkdir()
        self.book = self.root / "Author" / "Journey.m4b"
        self.book.parent.mkdir()
        self.book.write_bytes(b"audio")
        self.asin = "B000000011"
        self.account = "local"
        self.settings = load_settings(self.home / "Settings.json")
        self.settings.update(archive_root=str(self.root), audible_account=self.account,
                             audible_accounts=[dict(id=self.account, name="One", marketplace="uk"),
                                               dict(id="other", name="Two", marketplace="uk")],
                             library_tags={"local": {self.asin: ["Journeys"]}}, secret="device-only")
        write_json(self.home / "Settings.json", self.settings)
        self.catalogue = Catalogue(self.home / "Library Snapshots")
        for account in [self.account, "other"]:
            self.catalogue.record(account, [dict(asin=self.asin, title="Journey")], {})
        write_json(self.home / "Receipts/1.json", dict(account_id=self.account, asin=self.asin,
                   groups={"conversion": [str(self.book)]}, managed_files=[str(self.book)], root=str(self.root)))
        self.store = LibraryStore.open(self.home)
        self.addCleanup(self.store.close)
        self.settings = load_settings(self.home / "Settings.json")
        self.store.relocate(self.settings, self.root, True, False)

    def test_round_trip_and_lock(self):
        doc = read(self.root)
        self.assertEqual(len(doc["profiles"]), 2)
        self.assertEqual(doc["profiles"][0]["groups"][0]["paths"], ["Author/Journey.m4b"])
        self.assertEqual(doc["profiles"][1]["groups"], [])
        self.assertNotIn(str(self.folder), str(doc))
        self.assertNotIn("device-only", str(doc))
        with self.assertRaises(OSError):
            LibraryStore.open(self.folder / "Second", dict(root=str(self.root), portable=True))
        self.store.close()
        second = LibraryStore.open(self.folder / "Second", dict(root=str(self.root), portable=True))
        self.addCleanup(second.close)
        settings = load_settings(second.data / "Settings.json")
        owner = settings["audible_account"]
        self.assertNotEqual(owner, "local")
        self.assertEqual(settings["library_tags"][owner][self.asin], ["Journeys"])
        self.assertEqual(Catalogue(second.data / "Library Snapshots").get(owner)["books"][0]["asin"], self.asin)
        second.relocate(settings, self.root, False, False)
        self.assertFalse((self.root / NAME).exists())
        self.assertEqual(read(second.data)["libraryID"], doc["libraryID"])

    def test_wrong_library_and_unsafe_path(self):
        with self.assertRaises(ValueError):
            read(self.root, identity())
        doc = read(self.root)
        with self.assertRaises(ValueError):
            commit(self.root, doc, identity())
        doc["profiles"][0]["groups"][0]["paths"] = ["../Other.m4b"]
        with self.assertRaises(ValueError):
            commit(self.root, doc, doc["revision"])

    def test_no_overwrite_and_verified_move(self):
        destination = self.folder / "New"
        target = destination / "Author" / "Journey.m4b"
        target.parent.mkdir(parents=True)
        target.write_bytes(b"do not replace")
        with self.assertRaises(ValueError):
            self.store.relocate(self.settings, destination, True, True)
        self.assertEqual(target.read_bytes(), b"do not replace")
        target.unlink()
        def retire(path, info):
            self.assertEqual(read(destination)["libraryID"], self.store.document["libraryID"])
            self.assertEqual(target.read_bytes(), path.read_bytes())
            path.unlink()
            return True
        with patch("downaudible_windows.live_library.recycle_source", retire):
            self.store.relocate(self.settings, destination, True, True)
        self.assertFalse(self.book.exists())
        self.assertEqual(read_json(self.home / "Receipts/1.json")["groups"]["conversion"], [str(target)])

    def test_new_files_only(self):
        destination = self.folder / "Next"
        destination.mkdir()
        self.store.relocate(self.settings, destination, True, False)
        self.assertTrue(self.book.exists())
        self.assertFalse((self.root / NAME).exists())
        self.assertEqual(read_json(self.home / "Receipts/1.json")["origin"], "linked")
