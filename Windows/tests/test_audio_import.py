import tempfile
import unittest
from pathlib import Path

from downaudible_windows.archive import ArchiveLayout
from downaudible_windows.audio_import import apply, discover, proposals
from downaudible_windows.book_files import archive_receipts
from downaudible_windows.media import LocalAudio


class AudioImportTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.book = {"asin": "B000000011", "title": "Journey", "durationSeconds": 60}
        self.layout = ArchiveLayout(self.root / "Destination")
        self.files = []
        for n in [2, 1]:
            path = self.root / f"{n}.mp3"
            path.write_bytes(b"track")
            self.files.append(LocalAudio(path, "mp3", self.book["asin"], "Track", None, 30,
                                         track_number=n, track_total=2))

    def test_review_group_copy_and_link(self):
        choice, = proposals(self.files, [self.book], set())
        self.assertTrue(choice.selected)
        self.assertEqual(choice.files[0].track_number, 1)
        apply(self.root, "owner", self.layout, choice, self.book, "Copy")
        row, = archive_receipts(self.root)
        self.assertEqual(len(row["groups"]["conversion"]), 2)
        self.assertTrue(all(Path(path).read_bytes() == b"track" for path in row["managed_files"]))
        self.assertTrue(all(f.path.exists() for f in self.files))
        apply(self.root, "owner", self.layout, choice, self.book, "Link in Place")
        self.assertEqual(len(list(archive_receipts(self.root))), 2)

    def test_numbered_parts_are_ordered_and_gaps_require_review(self):
        parts = []
        for n in (3, 1, 2):
            path = self.root / f"Journey - Part {n:02d} of 3.mp3"
            path.write_bytes(b"track")
            parts.append(LocalAudio(path, "mp3", self.book["asin"], path.stem, None, 20))
        choice, = proposals(parts, [self.book], set())
        self.assertTrue(choice.selected)
        self.assertEqual([f.track_number for f in choice.files], [1, 2, 3])
        gap, = proposals(parts[:2], [self.book], set())
        self.assertTrue(gap.incomplete)
        self.assertFalse(gap.selected)

    def test_renamed_copy_is_suggested_without_replacing_the_link(self):
        from unittest.mock import Mock
        from downaudible_windows.state import load_settings
        source = self.root / "Journey.mp3"
        source.write_bytes(b"audio")
        tool = Mock()
        settings = load_settings(self.root / "Settings.json")
        tool.audio_paths.return_value = [source]
        audio = LocalAudio(source, "mp3", self.book["asin"], "Journey", None, 60)
        choice, = proposals([audio], [self.book], set())
        apply(self.root, "owner", self.layout, choice, self.book, "Link in Place")
        self.assertEqual(discover(tool, self.root, self.root, settings, "owner", [self.book]), [])
        moved = source.rename(self.root / "Unknown.mp3")
        tool.audio_paths.return_value = [moved]
        tool.scan_files.return_value = [LocalAudio(moved, "mp3", None, "Unknown", None, 60)]
        suggested, = discover(tool, self.root, self.root, settings, "owner", [self.book])
        self.assertEqual(suggested.asin, self.book["asin"])
        self.assertFalse(suggested.selected)
        self.assertIn("another location", suggested.reason)

    def test_incomplete_duplicate_and_source_changed(self):
        self.assertTrue(proposals(self.files[:1], [self.book], set())[0].incomplete)
        choice, = proposals(self.files, [self.book], {self.book["asin"]})
        self.assertFalse(choice.selected)
        self.files[0].path.write_bytes(b"updated track")
        with self.assertRaises(ValueError):
            apply(self.root, "owner", self.layout, choice, self.book, "Move")
        self.assertFalse(list(archive_receipts(self.root)))
