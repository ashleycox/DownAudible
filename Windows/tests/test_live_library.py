from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from types import SimpleNamespace
from unittest.mock import Mock, patch

from downaudible_windows import catalogue_database as database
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

    def test_failed_save_rolls_back_copies_queues_receipts_and_undo(self):
        from downaudible_windows import maintenance as work
        self.settings["folder_template"] = "Sorted"
        original = read_json(self.home / "Receipts/1.json")
        undo = self.home / "Reorganisation.json"
        write_json(undo, {"previous": True})
        frame = SimpleNamespace(store=self.store, settings=self.settings, data_dir=self.home,
                                queue=Mock(state={"old": True}), audiobookshelf=Mock(entries=[]), runner=Mock(),
                                save_library=Mock(side_effect=OSError("database full")))
        change, = work.plan(frame)
        with self.assertRaisesRegex(OSError, "database full"):
            work.apply_plan(frame, [change])
        self.assertEqual(read_json(undo), {"previous": True})
        self.assertTrue(self.book.is_file())
        self.assertFalse((self.root / change["destination"]).exists())
        self.assertEqual(original, read_json(self.home / "Receipts/1.json"))
        self.assertEqual(work.plan(frame), [change])
        self.assertEqual(frame.queue.state, {"old": True})

    def test_reopen_rolls_back_interrupted_media_and_receipts(self):
        from downaudible_windows import archive_transaction as tx
        from downaudible_windows import maintenance as work
        self.settings["folder_template"] = "Sorted"
        frame = SimpleNamespace(store=self.store, settings=self.settings, data_dir=self.home)
        item, = work.plan(frame)
        pending = tx.ArchiveTransaction(self.store)
        record = self.home / "Receipts/1.json"
        pending.protect([record])
        write_json(record, {})
        work.service.prepare_changes(dict(root=str(self.root), changes=[item], journal=pending.journal))
        self.store.close()
        reopened = LibraryStore.open(self.home, read_json(self.home / "CurrentLibrary.json"))
        self.addCleanup(reopened.close)
        self.assertEqual(read_json(record)["groups"]["conversion"], [str(self.book)])
        self.assertFalse((self.root / item["destination"]).exists())
        self.assertFalse(pending.pending.exists())

    def test_recovery_preserves_an_externally_changed_copy_without_blocking_reopen(self):
        from downaudible_windows import archive_transaction as tx
        from downaudible_windows import maintenance as work
        self.settings["folder_template"] = "Sorted"
        frame = SimpleNamespace(store=self.store, settings=self.settings, data_dir=self.home)
        item, = work.plan(frame)
        pending = tx.ArchiveTransaction(self.store)
        pending.protect([])
        work.service.prepare_changes(dict(root=str(self.root), changes=[item], journal=pending.journal))
        target = self.root / item["destination"]
        target.write_bytes(b"other")
        self.store.close()
        location = read_json(self.home / "CurrentLibrary.json")
        with self.assertRaisesRegex(ValueError, "preserved"):
            LibraryStore.open(self.home, location)
        reopened = LibraryStore.open(self.home, location)
        self.addCleanup(reopened.close)
        self.assertTrue(list(self.home.glob("Archive conflict-*.json")))
        self.assertEqual(target.read_bytes(), b"other")
        self.assertEqual(self.book.read_bytes(), b"audio")

    def test_cleanup_commit_failure_keeps_both_files_and_receipts(self):
        from downaudible_windows import maintenance as work
        second = self.book.with_name("Other.m4b")
        second.write_bytes(self.book.read_bytes())
        record = read_json(self.home / "Receipts/1.json")
        write_json(self.home / "Receipts/2.json", dict(record, groups={"conversion": [str(second)]},
                                                      managed_files=[str(second)]))
        self.settings["background"]["duplicates"] = True
        self.store.save(self.settings, self.catalogue)
        frame = SimpleNamespace(store=self.store, settings=self.settings, data_dir=self.home,
                                save_library=Mock(side_effect=OSError("database full")))
        item, = work.service.storage(work.storage_request(frame))["items"]
        with patch.object(work, "recycle_source") as recycle, self.assertRaisesRegex(OSError, "database full"):
            work.cleanup(frame, [item])
        recycle.assert_not_called()
        self.assertTrue(second.exists())
        self.assertTrue(self.book.exists())
        self.assertIn("conversion", read_json(self.home / "Receipts/2.json")["groups"])
        frame.save_library = lambda: self.store.save(self.settings, self.catalogue)
        with patch.object(work, "recycle_source", side_effect=lambda file, before: file.unlink() or True):
            work.cleanup(frame, [item])
        self.assertTrue(self.book.exists())
        self.assertFalse(second.exists())

    def test_reorganisation_updates_the_portable_catalogue_and_undo(self):
        from downaudible_windows import maintenance as work
        self.settings["folder_template"] = "Sorted"
        frame = SimpleNamespace(store=self.store, settings=self.settings, data_dir=self.home,
                                queue=Mock(), audiobookshelf=Mock(), runner=Mock(),
                                save_library=lambda: self.store.save(self.settings, self.catalogue))
        change, = work.plan(frame)
        target = self.root / change["destination"]
        self.assertEqual(target.parent, self.root / "Sorted")
        with patch.object(work, "recycle_source", side_effect=lambda file, before: file.unlink() or True):
            work.apply_plan(frame, [change])
            self.assertFalse(self.book.exists())
            self.assertEqual(target.read_bytes(), b"audio")
            self.assertEqual(read(self.root)["profiles"][0]["groups"][0]["paths"], [change["destination"]])
            self.assertEqual(work.plan(frame), [])
            work.apply_plan(frame, read_json(self.home / "Reorganisation.json")["changes"])
        self.assertEqual(self.book.read_bytes(), b"audio")
        self.assertFalse(target.exists())
        self.assertEqual(read(self.root)["profiles"][0]["groups"][0]["paths"], ["Author/Journey.m4b"])

    def test_retired_title_keeps_the_required_portable_fields(self):
        self.catalogue.record(self.account, [], {})
        self.store.save(self.settings, self.catalogue)
        retired, = read(self.root)["profiles"][0]["retired"]
        self.assertEqual(retired["title"], "Journey")
        self.assertEqual(retired["authors"], [])
        self.assertIn("removedOn", retired)
        self.assertNotIn("_artwork", retired)

    def test_broken_snapshot_database_rebuilds_without_erasing_books(self):
        self.store.close()
        folder = self.home / "Library Snapshots"
        (folder / "Snapshots.sqlite").write_bytes(b"damaged")
        store = LibraryStore.open(self.home, read_json(self.home / "CurrentLibrary.json"))
        self.addCleanup(store.close)
        settings = load_settings(store.data / "Settings.json")
        entries = Catalogue(folder)
        for key in ("local", "other"):
            self.assertEqual(entries.get(key)["books"][0]["title"], "Journey")
        store.save(settings, entries)
        (folder / "Snapshots.sqlite").unlink()
        store.save(settings, Catalogue(folder))
        self.assertEqual([len(p["books"]) for p in read(self.root)["profiles"]], [1, 1])

    def test_another_writer_removed_a_file_group(self):
        self.store.close()
        doc = read(self.root)
        doc["profiles"][0]["groups"] = []
        commit(self.root, dict(doc, revision=identity()), doc["revision"])
        store = LibraryStore.open(self.home, read_json(self.home / "CurrentLibrary.json"))
        self.addCleanup(store.close)
        store.save(load_settings(store.data / "Settings.json"), Catalogue(store.data / "Library Snapshots"))
        self.assertEqual(read(self.root)["profiles"][0]["groups"], [])
        self.assertEqual(self.book.read_bytes(), b"audio")
        self.assertTrue(list((self.home / "Superseded Receipts").glob("*/1.json")))

    def test_commit_rejects_damaged_profile_before_any_writes(self):
        before = read(self.root)
        for field in ("tags", "pending", "ignored", "hidden", "excluded", "name", "marketplace"):
            with self.subTest(field=field):
                damaged = read(self.root)
                del damaged["profiles"][0][field]
                with self.assertRaises(ValueError):
                    commit(self.root, dict(damaged, revision=identity()), before["revision"])
                self.assertEqual(read(self.root), before)
                self.assertTrue((self.home / "Receipts/1.json").exists())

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

    def test_read_only_local_library_uses_a_separate_cache(self):
        self.store.relocate(self.settings, self.root, False, False)
        location = read_json(self.home / "CurrentLibrary.json")
        other = LibraryStore.open(self.home, location, read_only=True)
        self.addCleanup(other.close)
        self.assertEqual(other.document, self.store.document)
        self.assertNotEqual(other.data, self.home)
        self.assertEqual(read_json(self.home / "CurrentLibrary.json"), location)
        with self.assertRaises(ValueError):
            other.verify()

    def test_migration_and_portable_upload(self):
        from downaudible_windows.audiobookshelf import archive_upload, receipt_index
        from downaudible_windows.live_library import LEGACY
        self.store.close()
        doc = read(self.root)
        (self.root / NAME).unlink()
        write_json(self.root / LEGACY, doc)
        restored = LibraryStore.open(self.folder / "Restored", dict(portable=True, root=str(self.root)))
        self.addCleanup(restored.close)
        self.assertEqual(read(self.root), doc)
        self.assertFalse((self.root / LEGACY).exists())
        self.assertEqual(len(list((self.root / NAME).parent.glob("Before SQLite-*.json"))), 1)
        owner = load_settings(restored.data / "Settings.json")["audible_account"]
        rows = receipt_index(restored.data / "Receipts", owner, self.root)[self.asin]
        item = archive_upload(doc["profiles"][0]["books"][0], rows, self.root, conversion_id="primary")
        self.assertEqual(Path(item.files[0].path), self.book)

    def test_wrong_library_and_unsafe_path(self):
        with self.assertRaises(ValueError):
            read(self.root, identity())
        doc = read(self.root)
        with self.assertRaises(ValueError):
            commit(self.root, doc, identity())
        for path in ("../Other.m4b", "DownAudible Library/Other.m4b", "Other.exe", "Why?.m4b", "NUL/Book.m4b"):
            doc["profiles"][0]["groups"][0]["paths"] = [path]
            with self.assertRaises(ValueError):
                commit(self.root, doc, doc["revision"])

    def test_local_paths_cannot_block_repeated_library_saves(self):
        record = self.home / "Receipts/legacy.json"
        parts = [self.root / "First.mp3", self.root / "Why?.mp3"]
        parts[0].write_bytes(b"first")
        receipt = dict(account_id=self.account, asin=self.asin, root=str(self.root),
                       groups={"conversion": list(map(str, parts)), "cover": [str(self.root / "Image.txt")],
                               "audio": [str(self.root / "NUL/Book.aax")],
                               "chapters": [str(self.root / "DownAudible Library/Private.json")],
                               "linked_audio": [str(self.root / "../Outside.mp3")],
                               "pdf": [str(self.root / "Missing.pdf")]})
        write_json(record, receipt)
        self.settings["library_tags"][self.account][self.asin] = ["Updated"]
        self.store.save(self.settings, self.catalogue)
        saved = read(self.root)
        profile = saved["profiles"][0]
        self.assertEqual(profile["tags"][self.asin], ["Updated"])
        self.assertCountEqual([g["paths"] for g in profile["groups"]], [["Author/Journey.m4b"], ["Missing.pdf"]])
        self.store.save(self.settings, self.catalogue)
        self.assertEqual(read(self.root), saved)
        self.assertEqual(read_json(record), receipt)
        self.assertEqual(parts[0].read_bytes(), b"first")

    def test_link_in_local_receipt_does_not_block_save(self):
        link = self.root / "Link"
        try:
            link.symlink_to(self.home, target_is_directory=True)
        except OSError:
            self.skipTest("Creating directory links is unavailable")
        write_json(self.home / "Receipts/link.json", dict(account_id=self.account, asin=self.asin,
                   groups={"conversion": [str(link / "Book.m4b")]}))
        self.store.save(self.settings, self.catalogue)
        doc = read(self.root)
        group, = doc["profiles"][0]["groups"]
        self.assertEqual(group["paths"], ["Author/Journey.m4b"])
        group["paths"] = ["Link/Book.m4b"]
        with self.assertRaises(ValueError):
            commit(self.root, doc, doc["revision"])

    def test_open_recovers_unsafe_copies_once_and_preserves_the_original(self):
        self.store.close()
        location = read_json(self.home / "CurrentLibrary.json")
        doc = read(self.root)
        groups = doc["profiles"][0]["groups"]
        groups.append(dict(groups[0], id="mixed", paths=["Part.mp3", "../Outside.mp3"], sizes=[5, 5]))
        groups.append(dict(groups[0], id="legacy", paths=["Why?.m4b"]))
        file = self.root / NAME
        database.save(file, doc, doc["revision"])
        original = file.read_bytes()
        with self.assertRaises(ValueError):
            read(self.root)
        preview = LibraryStore.open(self.home, location, read_only=True)
        preview.close()
        self.assertEqual(preview.document["profiles"][0]["groups"], groups[:1])
        self.assertEqual(file.read_bytes(), original)
        self.assertFalse(list(file.parent.glob("Before Path Recovery-*")))
        with patch.object(database, "save", side_effect=OSError("disk full")), self.assertRaises(OSError):
            LibraryStore.open(self.home, location)
        self.assertEqual(file.read_bytes(), original)
        opened = LibraryStore.open(self.home, location)
        opened.close()
        recovered = read(self.root)
        self.assertNotEqual(recovered["revision"], doc["revision"])
        self.assertEqual(recovered["profiles"][0], dict(doc["profiles"][0], groups=groups[:1]))
        self.assertEqual(recovered["profiles"][1], doc["profiles"][1])
        self.assertEqual(self.book.read_bytes(), b"audio")
        again = LibraryStore.open(self.home, location)
        again.close()
        self.assertEqual(read(self.root), recovered)
        backup, = file.parent.glob("Before Path Recovery-*.sqlite")
        self.assertEqual(database.load(backup), doc)

    def test_legacy_path_recovery_still_rejects_broken_structure(self):
        from downaudible_windows.live_library import LEGACY
        self.store.close()
        doc = read(self.root)
        (self.root / NAME).unlink()
        group = doc["profiles"][0]["groups"][0]
        group["paths"] = ["../Outside.m4b"]
        group["sizes"] = []
        location = read_json(self.home / "CurrentLibrary.json")
        write_json(self.root / LEGACY, doc)
        with self.assertRaises(ValueError):
            LibraryStore.open(self.home, location)
        self.assertFalse((self.root / NAME).exists())
        group["sizes"] = [5]
        write_json(self.root / LEGACY, doc)
        restored = LibraryStore.open(self.home, location)
        restored.close()
        self.assertEqual(read(self.root)["profiles"][0]["groups"], [])
        backup, = (self.root / NAME).parent.glob("Before SQLite-*.json")
        self.assertEqual(read_json(backup), doc)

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

    def test_interrupted_download_and_upload_follow_the_move(self):
        from downaudible_windows.audiobookshelf import UploadBook, UploadEntry, UploadQueue, UploadTarget
        from downaudible_windows.jobs import JobRunner
        from downaudible_windows.queue import BatchQueue
        runner = JobRunner(self.home, None, None)
        queue = BatchQueue(self.home / "Queue.json", runner.run, lambda: None, lambda *args: None)
        self.addCleanup(queue.close)
        book = dict(asin=self.asin, title="Journey")
        job = dict(kind="Download", account_id=self.account, book=book, options={"downloadAudio": True},
                   title="Journey", id="download", files=[str(self.book)], status="Interrupted", detail="Stopped")
        queue.state["current"] = dict(id="test", settings=self.settings.copy(), jobs=[job])
        stage = runner.stage_for(job, self.settings)
        stage.prepare()
        (stage.path / "part.partial").write_bytes(b"pending")
        uploads = UploadQueue(self.home / "Uploads.json")
        self.addCleanup(uploads.close)
        target = UploadTarget("https://books.example.com", "sample", "books", "Books", "/books")
        uploads.entries.append(UploadEntry("upload", target, UploadBook.prepare(book, [self.book]), False, 1))
        destination = self.folder / "Moved"
        destination.mkdir()
        with patch("downaudible_windows.live_library.recycle_source", return_value=False):
            kept = self.store.relocate(self.settings, destination, True, True, queues=(queue, uploads, runner))
        self.assertEqual(kept, [str(self.book)])
        moved = str(destination / "Author/Journey.m4b")
        self.assertEqual(uploads.entries[0].book.files[0].path, moved)
        self.assertEqual(queue.snapshot()["current"]["jobs"][0]["files"], [moved])
        self.assertEqual((runner.stage_for(job, self.settings).path / "part.partial").read_bytes(), b"pending")

    def test_interrupted_move_restores_previous_library(self):
        from downaudible_windows.live_library import recover_location
        destination = self.folder / "Other"
        destination.mkdir()
        class Interrupted:
            def relocate(self, *args):
                raise InterruptedError("Simulated interruption")
        with self.assertRaises(InterruptedError):
            self.store.relocate(self.settings, destination, True, True, queues=(Interrupted(), None, None))
        self.store.close()
        self.assertTrue(recover_location(self.home, read_json(self.home / "CurrentLibrary.json")))
        self.assertTrue(self.book.is_file())
        self.assertFalse((destination / NAME).exists())
        self.assertEqual(read_json(self.home / "Receipts/1.json")["root"], str(self.root))
        self.assertEqual(read(self.root)["libraryID"], self.store.document["libraryID"])

    def test_new_files_only(self):
        destination = self.folder / "Next"
        destination.mkdir()
        self.store.relocate(self.settings, destination, True, False)
        self.assertTrue(self.book.exists())
        self.assertFalse((self.root / NAME).exists())
        self.assertEqual(read_json(self.home / "Receipts/1.json")["origin"], "linked")
