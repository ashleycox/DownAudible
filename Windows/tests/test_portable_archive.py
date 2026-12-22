from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch
import json

from downaudible_windows.portable_archive import (
    AudioGroup, INDEX_NAME, Member, Title, contained_path, load_index, parse_index,
    perform_copies, prepare_player, prepare_repair, save_index, verified_receipts,
)


class PortableArchiveTests(TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.backup = Path(directory.name) / "Backup"
        self.archive = Path(directory.name) / "Archive"
        self.player = Path(directory.name) / "Player"
        for folder in (self.backup, self.archive, self.player):
            folder.mkdir()
        self.first, self.second = (self.backup / name for name in ("First.m4b", "Second.m4b"))
        for source in (self.first, self.second):
            source.write_bytes(b"saved")
        self.members = [Member.capture(self.backup, source, True) for source in (self.first, self.second)]

    def title(self, marketplace="uk", *, members=None):
        return Title("B000000001", "The First Story", ["Example Author"], marketplace,
                     [AudioGroup("converted", self.members if members is None else members)], [])

    def test_merge_marketplaces_and_keep_ordered_relative_paths(self):
        save_index(self.backup, [self.title()])
        save_index(self.backup, [self.title("us")])
        entries = load_index(self.backup)
        self.assertEqual({book.marketplace for book in entries}, {"uk", "us"})
        self.assertEqual([member.path for member in entries[0].audio[0].files], ["First.m4b", "Second.m4b"])
        self.assertEqual(len(entries[0].audio[0].files[0].sha256), 64)
        self.assertNotIn(str(self.backup), (self.backup / INDEX_NAME).read_text(encoding="utf-8"))

    def test_oversized_update_preserves_the_existing_index(self):
        save_index(self.backup, [self.title()])
        index = self.backup / INDEX_NAME
        original = index.read_bytes()
        with patch("downaudible_windows.portable_archive.INDEX_LIMIT", len(original)):
            with self.assertRaisesRegex(ValueError, "too large"):
                save_index(self.backup, [self.title("us")])
        self.assertEqual(index.read_bytes(), original)

    def test_repair_checks_bytes_and_keeps_damaged_copy(self):
        old = self.archive / self.first.name
        old.write_bytes(b"other")
        plan, skipped = prepare_repair(self.backup, self.archive, [self.title()])
        self.assertFalse(skipped)
        self.assertEqual(perform_copies(plan, self.archive), 2)
        self.assertEqual(old.read_bytes(), b"saved")
        self.assertEqual(old.with_name(f"{old.name}.damaged-1").read_bytes(), b"other")
        self.assertEqual(prepare_repair(self.backup, self.archive, [self.title()]), ([], []))

    def test_same_size_damaged_backup_is_skipped(self):
        self.first.write_bytes(b"other")
        plan, skipped = prepare_repair(self.backup, self.archive, [self.title()])
        self.assertEqual([copy.destination.name for copy in plan], ["Second.m4b"])
        self.assertEqual(len(skipped), 1)
        self.assertFalse(self.members[0].matches(self.backup))

    def test_attach_only_uses_verified_complete_copies(self):
        receipts = verified_receipts(self.backup, "demo-account", [self.title()])
        self.assertEqual(receipts[0]["groups"]["conversion"], [str(self.first), str(self.second)])
        self.second.write_bytes(b"other")
        self.assertEqual(verified_receipts(self.backup, "demo-account", [self.title()]), [])

    def test_player_preserves_order_skips_conflicts_and_never_overwrites(self):
        sources = [("B000000001", "Cafe\u0301: Story", ["CON"], [self.first, self.second])]
        plan, skipped = prepare_player(self.player, sources)
        self.assertFalse(skipped)
        self.assertEqual([copy.destination.name for copy in plan], ["001 - First.m4b", "002 - Second.m4b"])
        self.assertEqual(plan[0].destination.relative_to(self.player).as_posix(),
                         "_CON/Café_ Story (B000000001)/001 - First.m4b")
        plan[1].destination.parent.mkdir(parents=True)
        plan[1].destination.write_bytes(b"other")
        self.assertEqual(len(prepare_player(self.player, sources)[1]), 1)
        self.assertFalse(prepare_player(self.player, sources)[0])
        plan[1].destination.write_bytes(b"saved")
        pending, matched = prepare_player(self.player, sources)
        self.assertEqual(pending, plan[:1])
        self.assertIn("1 matching file", matched[0])
        plan[0].destination.write_bytes(b"later")
        with self.assertRaises(FileExistsError):
            perform_copies(plan, self.player)
        self.assertEqual(plan[0].destination.read_bytes(), b"later")
        self.assertEqual(plan[1].destination.read_bytes(), b"saved")

    def test_rejects_unsafe_cross_platform_paths_and_links(self):
        save_index(self.backup, [self.title()])
        value = json.loads((self.backup / INDEX_NAME).read_bytes())
        file = value["books"][0]["audio"][0]["files"][0]
        for path in ("../First.m4b", "folder/.. /First.m4b", "C:/First.m4b", "AUX/file.m4b", "audio/COM¹.m4b"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                file["path"] = path
                parse_index(self.backup, value)
        try:
            (self.backup / "Linked").symlink_to(self.archive, target_is_directory=True)
        except OSError:
            self.skipTest("Creating directory links is unavailable")
        with self.assertRaises(ValueError):
            contained_path(self.backup, "Linked/First.m4b")

    def test_browse_and_reexport_recover_whole_copies_without_changing_the_backup(self):
        save_index(self.backup, [self.title()])
        index = self.backup / INDEX_NAME
        value = json.loads(index.read_bytes())
        book = value["books"][0]
        book["audio"].append(dict(kind="converted", files=[dict(path="One.mp3", bytes=5),
                                                            dict(path="../Outside.mp3", bytes=5)]))
        book["extras"].append(dict(role="pdf", label="pdf", file=dict(path="Why?.pdf", bytes=5)))
        original = json.dumps(value).encode()
        index.write_bytes(original)
        self.assertEqual(load_index(self.backup), [self.title()])
        self.assertEqual(index.read_bytes(), original)
        save_index(self.backup, [self.title("us")])
        self.assertEqual({book.marketplace for book in parse_index(self.backup, json.loads(index.read_bytes()))},
                         {"uk", "us"})
        saved, = self.backup.glob("DownAudible Archive Before Path Recovery-*.json")
        self.assertEqual(saved.read_bytes(), original)
        book["audio"][0]["files"][0]["sha256"] = "invalid"
        index.write_text(json.dumps(value), encoding="utf-8")
        with self.assertRaises(ValueError):
            load_index(self.backup)
