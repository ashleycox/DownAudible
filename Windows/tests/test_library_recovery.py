import tempfile
import unittest
from pathlib import Path
from types import MethodType, SimpleNamespace
from unittest.mock import Mock, patch

from downaudible_windows.archive import verify_archive
from downaudible_windows.library_catalog import Catalogue, HIDDEN_BOOKS, IGNORED_BOOKS, SKIP_CONFIRMATIONS
from downaudible_windows.state import write_json

try:
    from downaudible_windows.app import MainFrame
    from downaudible_windows.audible import AudibleError
    from downaudible_windows.library import HIDDEN_TITLES, IGNORED_TITLES, LibraryPanel
    from downaudible_windows.media_views import BookEditor
except ModuleNotFoundError as error:
    if error.name not in {"wx", "markdown"}:
        raise
    MainFrame = None


class ArchiveVerificationTests(unittest.TestCase):
    def test_checks_staged_audio_and_ignores_unavailable_titles_without_files(self):
        books = [
            {"asin": "P", "isDownloadable": False},
            {"asin": "U", "isDownloadable": False},
            {"asin": "A", "isDownloadable": True},
        ]
        issues = verify_archive(books, {}, Mock(), has_partial=lambda book: book["asin"] == "P")
        self.assertEqual([(issue.book["asin"], issue.kind) for issue in issues], [
            ("P", "incomplete"), ("A", "missing"),
        ])


@unittest.skipIf(MainFrame is None, "Requires the Windows application runtime or wxPython")
class LibraryRecoveryTests(unittest.TestCase):
    def test_manual_refresh_uses_cached_books_when_switching_accounts(self):
        panel = Mock()
        panel._refresh_request = None
        panel._windows = {}
        panel.frame.settings = {"background_library_refresh": False}
        LibraryPanel._reload_account(panel)
        panel.show_cached_catalogue.assert_called_once()
        panel.refresh.assert_not_called()
        panel.frame.settings["background_library_refresh"] = True
        LibraryPanel._reload_account(panel)
        panel.refresh.assert_called_once_with(background=True)

    def test_background_refresh_defaults_on_but_preserves_false(self):
        from downaudible_windows.state import load_settings
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "Settings.json"
            self.assertTrue(load_settings(file)["background_library_refresh"])
            write_json(file, {"background_library_refresh": False})
            self.assertFalse(load_settings(file)["background_library_refresh"])


    def test_title_rules_apply_independently_and_only_to_the_selected_account(self):
        settings = {"audible_account": "one", "download": {"downloadAudio": True}}
        frame = SimpleNamespace(settings=settings, save_settings=Mock(), set_status=Mock())
        one = {"_account_id": "one", "asin": "SAME", "title": "First"}
        two = {"_account_id": "two", "asin": "SAME", "title": "Second"}
        panel = SimpleNamespace(frame=frame, accounts=[{"id": "one"}, {"id": "two"}], active_account_id="one",
                                books=[one, two], filters={}, render=Mock(), is_signed_in=lambda _owner: True)
        panel.save_organisation = MethodType(LibraryPanel.save_organisation, panel)
        frame.library = panel
        with patch("downaudible_windows.library.confirm_book_rule", return_value=(False, True)) as confirm:
            LibraryPanel.change_book_rule(panel, HIDDEN_BOOKS, [one], enabled=True)
            self.assertNotIn(HIDDEN_BOOKS, settings)
            self.assertNotIn(SKIP_CONFIRMATIONS, settings)
            confirm.return_value = (True, True)
            LibraryPanel.change_book_rule(panel, HIDDEN_BOOKS, [one], enabled=True)
            self.assertEqual(LibraryPanel.displayed_library_books(panel), [two])
            self.assertEqual(MainFrame.downloadable_books(frame, [one, two]), [one, two])
            LibraryPanel.change_book_rule(panel, IGNORED_BOOKS, [one], enabled=True)
            confirm.assert_called_with(panel, IGNORED_BOOKS, [one])
            self.assertEqual(LibraryPanel.display_status(panel, one, "Downloaded"), "Ignored · Downloaded")
            self.assertEqual(LibraryPanel.display_status(panel, one, "Not downloaded"), "Ignored")
            for scope in (HIDDEN_TITLES, IGNORED_TITLES):
                panel.filters["visibility"] = scope
                self.assertEqual(LibraryPanel.displayed_library_books(panel), [one])
            panel.filters.clear()
            self.assertEqual(MainFrame.downloadable_books(frame, [one, two]), [two])
            self.assertEqual(MainFrame.downloadable_books(frame, [one, two], audio=False), [one, two])
            LibraryPanel.change_book_rule(panel, HIDDEN_BOOKS, [one], enabled=False)
            LibraryPanel.change_book_rule(panel, HIDDEN_BOOKS, [one], enabled=True)
            self.assertEqual(confirm.call_count, 3)
            LibraryPanel.reset_book_rule_confirmations(panel)
            self.assertEqual(settings[SKIP_CONFIRMATIONS], {})
            LibraryPanel.change_book_rule(panel, IGNORED_BOOKS, [one], enabled=False)
            self.assertEqual(MainFrame.downloadable_books(frame, [one, two]), [one, two])

    def test_title_actions_keep_one_checkable_ignore_command_for_mixed_selections(self):
        hidden = {"_account_id": "acct", "asin": "HIDDEN"}
        hidden_two = {"_account_id": "acct", "asin": "HIDDEN2"}
        visible = {"_account_id": "acct", "asin": "VISIBLE"}
        visible_two = {"_account_id": "acct", "asin": "VISIBLE2"}
        hidden_books = {"HIDDEN": "Hidden book", "HIDDEN2": "Another hidden book"}
        settings = {HIDDEN_BOOKS: {"acct": hidden_books}, IGNORED_BOOKS: {"acct": hidden_books}}
        panel = SimpleNamespace(frame=SimpleNamespace(settings=settings), _menu_action=Mock(), change_book_rule=Mock())

        def menu_actions(books):
            panel._menu_action.reset_mock()
            LibraryPanel.populate_title_rule_actions(panel, Mock(), books)
            return {call.args[1]: (call.args[2], call.kwargs) for call in panel._menu_action.call_args_list}

        actions = menu_actions([hidden])
        self.assertEqual(set(actions), {"Unhide", "Ignore Downloads"})
        self.assertEqual(actions["Ignore Downloads"][1], {"checked": True})
        actions["Ignore Downloads"][0]()
        panel.change_book_rule.assert_called_with(IGNORED_BOOKS, [hidden], enabled=False)

        actions = menu_actions([hidden, visible])
        self.assertEqual(set(actions), {"Hide Book", "Unhide", "Ignore 1 Book"})
        self.assertEqual(actions["Ignore 1 Book"][1], {"checked": False})
        actions["Ignore 1 Book"][0]()
        panel.change_book_rule.assert_called_with(IGNORED_BOOKS, [hidden, visible], enabled=True)

        actions = menu_actions([hidden, hidden_two])
        self.assertEqual(set(actions), {"Unhide 2 Books", "Ignore 2 Books"})
        self.assertEqual(actions["Ignore 2 Books"][1], {"checked": True})

        actions = menu_actions([hidden, hidden_two, visible, visible_two])
        self.assertEqual(set(actions), {"Hide 2 Books", "Unhide 2 Books", "Ignore 2 Books"})
        self.assertEqual(actions["Ignore 2 Books"][1], {"checked": False})

        panel.accounts = [{"id": "acct"}]
        panel.active_account_id = "acct"
        with patch("downaudible_windows.library.confirm_book_rule", return_value=(False, False)) as confirm:
            LibraryPanel.change_book_rule(panel, IGNORED_BOOKS, [hidden, hidden_two, visible, visible_two], enabled=True)
        confirm.assert_called_once_with(panel, IGNORED_BOOKS, [visible, visible_two])

    def test_finishing_audio_clears_new_title_at_the_batch_destination(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            catalogue = Catalogue(root)
            book = {"asin": "NEW", "title": "New title"}
            catalogue.record("acct", [], {})
            catalogue.record("acct", [book], {})
            complete = SimpleNamespace(is_complete=lambda: True)
            frame = SimpleNamespace(demo=False, archived_audio_copies=Mock(return_value=[complete]))
            panel = SimpleNamespace(frame=frame, catalogue=catalogue)
            job = {"book": book, "kind": "Download", "account_id": "acct", "status": "Completed",
                   "options": {"downloadAudio": False}}
            destination = root / "Travel Archive"
            batch = {"jobs": [job], "settings": {"archive_root": str(destination)}}
            LibraryPanel.clear_finished_backups(panel, batch)
            self.assertEqual(catalogue.get("acct")["pending"], {"NEW": "New title"})
            job["options"]["downloadAudio"] = True
            LibraryPanel.clear_finished_backups(panel, batch)
            frame.archived_audio_copies.assert_called_once_with({**book, "_account_id": "acct"}, root=destination)
            self.assertEqual(Catalogue(root).get("acct")["pending"], {})

    def test_verification_scopes_receipts_and_includes_explicit_matches(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp).resolve()
            local, elsewhere = data / "Local", data / "Elsewhere"
            book = {"asin": "FIXTURE"}
            frame = SimpleNamespace(data_dir=data, settings={"audible_account": "acct"}, match_paths=lambda _: [data / "matched.m4b"])
            frame.archived_audio_copies = MethodType(MainFrame.archived_audio_copies, frame)
            for root in (local, elsewhere):
                write_json(data / "Receipts" / f"{root.name}.json", {
                    "asin": book["asin"], "account_id": "acct", "root": str(root),
                    "groups": {"audio": [str(root / "book.m4b")]},
                })
            MainFrame._load_receipts(frame)
            groups, _ = MainFrame.archive_verification_matches(frame, [book], root=local.resolve())
            self.assertEqual(groups[book["asin"]], [[data / "matched.m4b"], [local / "book.m4b"]])

    def test_inventory_uses_selected_archive_and_checks_whole_copies(self):
        with tempfile.TemporaryDirectory() as tmp:
            data = Path(tmp).resolve()
            local, elsewhere = data / "Local", data / "Elsewhere"
            for folder in (local, elsewhere):
                folder.mkdir()
            first, truncated = local / "Part 1.m4b", local / "Part 2.m4b"
            first.write_bytes(b"test")
            truncated.write_bytes(b"x")
            other = elsewhere / "Book.m4b"
            other.write_bytes(b"test")
            for folder, files in ((local, (first, truncated)), (elsewhere, (other,))):
                write_json(data / "Receipts" / f"{folder.name}.json", {
                    "asin": "FIXTURE", "account_id": "acct", "root": str(folder),
                    "groups": {"audio": [str(file) for file in files]},
                    "sizes": {str(file): 4 for file in files},
                })
            frame = SimpleNamespace(data_dir=data, settings={"audible_account": "acct", "archive_root": str(local)},
                                    match_paths=Mock(return_value=[]), has_incomplete_download=lambda _: False, demo=False)
            for name in ("selected_archive_root", "archived_audio_copies", "matched_files", "linked_audio_paths"):
                setattr(frame, name, MethodType(getattr(MainFrame, name), frame))
            MainFrame._load_receipts(frame)
            book = {"asin": "FIXTURE", "isDownloadable": True}
            self.assertEqual(MainFrame.status_for(frame, book), "Files missing")
            self.assertEqual(MainFrame.receipt_audio_paths(frame, book), [])
            self.assertEqual(MainFrame.missing_output_files(frame, book), [truncated])

            frame.settings["archive_root"] = str(elsewhere)
            self.assertEqual(MainFrame.status_for(frame, book), "Downloaded")
            self.assertEqual(MainFrame.receipt_audio_paths(frame, book), [other])
            frame.settings["archive_root"] = str(data / "New Archive")
            self.assertEqual(MainFrame.status_for(frame, book), "Not downloaded")
            frame.match_paths.return_value = [first, local / "Absent Part.m4b"]
            self.assertEqual(MainFrame.status_for(frame, book), "Files missing")
            self.assertEqual(frame.matched_files(book), [])
            frame.match_paths.return_value = [first]
            self.assertEqual(MainFrame.status_for(frame, book), "Matched")

    def test_failed_account_removal_save_keeps_match_metadata(self):
        account = {"id": "acct"}
        matches = {"acct": {"FIXTURE": ["audio.m4b"]}, "other": {"OTHER": ["other.m4b"]}}
        frame = SimpleNamespace(
            settings={"audible_accounts": [account], "audible_account": "acct", "matches": matches},
            save_settings=Mock(side_effect=OSError("write failed")),
        )
        library = SimpleNamespace(frame=frame)
        with self.assertRaises(AudibleError):
            LibraryPanel._persist_accounts(library, [], None, removed_account="acct")
        self.assertIs(frame.settings["matches"], matches)
        self.assertEqual(frame.settings["audible_accounts"], [account])
        frame.save_settings.side_effect = None
        LibraryPanel._persist_accounts(library, [], None, removed_account="acct")
        self.assertEqual(frame.settings["matches"], {"other": matches["other"]})

    def test_completed_download_loads_the_audio_in_the_same_editor(self):
        with tempfile.TemporaryDirectory() as tmp:
            first = Path(tmp) / "z-first.aax"
            second = Path(tmp) / "a-second.aax"
            first.touch()
            second.touch()
            job = {"id": "queued", "status": "Completed", "files": [str(first), str(second), str(first.with_suffix(".json"))]}
            editor = SimpleNamespace(
                frame=SimpleNamespace(queue=Mock(**{"snapshot.return_value": {"current": {"jobs": [job]}}})),
                download_job="queued", download_timer=Mock(), download_progress=Mock(),
                download_controls=object(), editor_controls=object(), GetSizer=Mock(),
                Layout=Mock(), _read_sources=Mock(),
            )
            BookEditor._download_update(editor)
            self.assertEqual(editor.paths, [first, second])
            editor.download_timer.Stop.assert_called_once()
            editor.GetSizer.return_value.Show.assert_any_call(editor.editor_controls, True)
            editor._read_sources.assert_called_once_with()
