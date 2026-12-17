import unittest
from copy import deepcopy
from functools import partial
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import MagicMock, Mock, call, patch

from downaudible_windows.download_presets import (
    available_name, built_in_settings, matching_preset, preset_values, stored_presets,
)
from downaudible_windows.state import DEFAULT_CONVERSION, DEFAULT_DOWNLOAD, DEFAULTS

try:
    import wx
    from downaudible_windows.app import MainFrame
    from downaudible_windows.transfer_views import (
        DownloadDialog,
        TransfersPanel,
        download_example_paths,
    )
except ModuleNotFoundError as error:
    if error.name not in {"wx", "markdown"}:
        raise
    MainFrame = None


class PresetSettingsTests(unittest.TestCase):
    def test_built_in_presets_keep_companions_and_select_audio_outputs(self):
        current = {**DEFAULT_DOWNLOAD, "downloadAudio": False, "downloadPDF": True}
        for name, format, chapters, original in (
            ("M4B only", "m4b", "single", False),
            ("Original + M4B", "m4b", "single", True),
            ("MP3 by chapter", "mp3", "separate", False),
        ):
            with self.subTest(name=name):
                options, conversion = built_in_settings(name, current)
                self.assertTrue(options["downloadAudio"])
                self.assertTrue(options["convert"])
                self.assertTrue(options["downloadPDF"])
                self.assertEqual(options["keepOriginal"], original)
                self.assertEqual(conversion["format"], format)
                self.assertEqual(conversion["chapter_mode"], chapters)
        self.assertFalse(current["downloadAudio"])

    def test_multi_output_preset_keeps_each_name_and_upload_but_no_batch_paths(self):
        options, conversion = built_in_settings("M4B + MP3 by chapter", dict(DEFAULT_DOWNLOAD, downloadPDF=True))
        self.assertTrue(options["downloadPDF"])
        self.assertEqual(conversion["format"], "m4b")
        chapter = conversion["additional"][0]
        self.assertEqual((chapter["format"], chapter["chapter_mode"]), ("mp3", "separate"))
        conversion.update(name="Home", upload_id=chapter["output_id"])
        chapter.update(name="Car", bitrate=96, embed_artwork=False)
        values = preset_values(dict(options, destination="Temporary", restart=True), conversion)
        saved = stored_presets({"download_presets": {"Both": values}})
        self.assertEqual(saved["Both"], {"download": options, "conversion": conversion})
        self.assertEqual(matching_preset("Both", saved, options, conversion), "Both")
        chapter["name"] = "New version"
        self.assertIsNone(matching_preset("Both", saved, options, conversion))
        self.assertEqual(saved["Both"]["conversion"]["additional"][0]["name"], "Car")

    def test_validate_all_outputs_and_upload_before_saving(self):
        options, conversion = built_in_settings("M4B + MP3 by chapter", DEFAULT_DOWNLOAD)
        for invalid in (dict(conversion, additional=[dict(DEFAULT_CONVERSION, output_id="copy")]),
                        dict(conversion, additional=[dict(DEFAULT_CONVERSION, format="mp3")]),
                        dict(conversion, additional=[dict(DEFAULT_CONVERSION, format="mp3", output_id="b",
                                                           sample_rate=8000, bitrate=320)]),
                        dict(conversion, upload_id="removed")):
            with self.subTest(profile=invalid), self.assertRaises(ValueError):
                preset_values(options, invalid)
        with self.assertRaises(ValueError):
            preset_values(dict(options, downloadAudio=False), conversion)
        broken = dict(conversion, additional=[{"format": []}])
        self.assertEqual(stored_presets({"download_presets": {"Bad": dict(download=options, conversion=broken)}}), {})

    def test_existing_custom_name_is_kept_when_new_builtin_uses_it(self):
        current = {"download": DEFAULT_DOWNLOAD, "conversion": DEFAULT_CONVERSION}
        name = "M4B + MP3 by chapter"
        saved = stored_presets({"download_presets": {name: current, name + " (1)": current}})
        self.assertEqual(saved, {name + " (2)": current, name + " (1)": current})

    def test_saved_presets_skip_invalid_encodings_and_reserved_names(self):
        preset = {"download": DEFAULT_DOWNLOAD, "conversion": DEFAULT_CONVERSION}
        settings = {"download_presets": {
            "m4b only": preset,
            "My Preset": preset,
            "Invalid": {**preset, "conversion": {"format": "unknown"}},
        }}
        self.assertEqual(stored_presets(settings), {"My Preset": preset})
        self.assertIsNone(available_name(" my preset ", stored_presets(settings)))
        self.assertEqual(available_name(" my preset ", stored_presets(settings), excluding="My Preset"), "my preset")
        self.assertIsNone(available_name("M4B only", stored_presets(settings), excluding="My Preset"))


@unittest.skipIf(MainFrame is None, "The application runtime includes wxPython and Markdown")
class DownloadWorkflowTests(unittest.TestCase):
    def test_rename_keeps_the_recipe_and_position(self):
        original = {"download": {**DEFAULT_DOWNLOAD, "downloadCover": True},
                    "conversion": {**DEFAULT_CONVERSION, "format": "mp3", "chapter_mode": "separate"}}
        choices = {"My Player": original, "Another Preset": {"download": DEFAULT_DOWNLOAD, "conversion": DEFAULT_CONVERSION}}
        dialog = Mock(presets=choices)
        dialog.ask_preset_name.return_value = "my player"
        DownloadDialog.rename_preset(dialog, "My Player")
        dialog.ask_preset_name.assert_called_once_with("Rename Download Preset", "My Player")
        [updated] = dialog.write_presets.call_args.args
        self.assertEqual(list(updated), ["my player", "Another Preset"])
        self.assertIs(updated["my player"], original)

    def test_restore_defaults_waits_for_confirmation_and_keeps_other_settings(self):
        frame = Mock(settings=deepcopy(DEFAULTS))
        frame.settings.update(archive_root="My Archive", folder_template="{author}",
                              download_presets={"My Preset": {"download": DEFAULT_DOWNLOAD}})
        frame.settings["api"]["quality"] = "normal"
        frame.settings["download"].update(convert=True, downloadCover=True)
        frame.settings["conversion"].update(format="mp3", chapter_mode="separate")
        original = deepcopy(frame.settings)
        dialog = Mock(frame=frame, settings=frame.settings)
        with patch("downaudible_windows.transfer_views.restore_download_defaults_dialog") as confirm:
            confirm.return_value.__enter__.return_value.ShowModal.side_effect = [wx.ID_CANCEL, wx.ID_OK, wx.ID_OK]
            DownloadDialog.restore_defaults(dialog)
            frame.save_settings.assert_not_called()
            dialog.apply_audio_options.assert_not_called()
            self.assertEqual(frame.settings, original)

            frame.save_settings.side_effect = OSError("Unable to write settings")
            with patch("downaudible_windows.transfer_views.wx.MessageBox"):
                DownloadDialog.restore_defaults(dialog)
            dialog.apply_audio_options.assert_not_called()
            self.assertEqual(frame.settings, original)

            frame.save_settings.side_effect = None
            DownloadDialog.restore_defaults(dialog)
        dialog.apply_audio_options.assert_called_once_with(DEFAULT_DOWNLOAD, DEFAULT_CONVERSION)
        self.assertEqual(frame.settings, {**original, "download": DEFAULT_DOWNLOAD, "conversion": DEFAULT_CONVERSION})

    def test_download_as_passes_one_off_options_and_remembers_only_when_requested(self):
        book = {"asin": "DEMO000001"}
        frame = Mock(settings=deepcopy(DEFAULTS))
        frame.downloadable_books.return_value = [book]
        frame.queue.pending = False
        dialog = MagicMock()
        active = dialog.__enter__.return_value
        active.ShowModal.return_value = wx.ID_OK
        active.options = {**DEFAULT_DOWNLOAD, "convert": True, "keepOriginal": False,
                          "destination": "External Archive", "folder_template": "{title}",
                          "conversion": {**DEFAULT_CONVERSION, "format": "mp3", "chapter_mode": "separate"}}
        original = deepcopy(frame.settings)
        with patch("downaudible_windows.app.DownloadDialog", return_value=dialog):
            active.remember.IsChecked.return_value = False
            MainFrame.review_download(frame, [book])
            frame.save_download_choices.assert_not_called()
            frame.enqueue_books.assert_called_once_with(
                [book], {**DEFAULT_DOWNLOAD, "convert": True, "keepOriginal": False, "restart": False},
                batch_choices=active.options,
            )
            self.assertEqual(frame.settings, original)
            active.remember.IsChecked.return_value = True
            MainFrame.review_download(frame, [book])
            frame.save_download_choices.assert_called_once_with(active.options)

    def test_download_missing_rechecks_before_selecting_books(self):
        frame = Mock(_closed=False)
        frame.queue.pending = False
        frame.library.active_account_id = "example"
        book = {"asin": "DEMO000001"}
        frame.library.missing_books.return_value = [book]

        for customizing in (False, True):
            with self.subTest(customizing=customizing):
                frame.reset_mock()
                MainFrame.request_missing_downloads(frame, customizing=customizing)
                frame.library.missing_books.assert_not_called()
                frame.recheck_saved_files.call_args.kwargs["on_complete"]()
                if customizing:
                    frame.review_download.assert_called_once_with([book], ensure_audio=True)
                else:
                    frame.confirm_bulk_download.assert_called_once_with([book], "Download Missing", ensure_audio=True)

    def test_download_missing_abandons_request_when_account_changes(self):
        frame = Mock(_closed=False)
        frame.queue.pending = False
        frame.library.active_account_id = "before"
        MainFrame.request_missing_downloads(frame)
        frame.library.active_account_id = "after"
        frame.recheck_saved_files.call_args.kwargs["on_complete"]()
        frame.library.missing_books.assert_not_called()

    def test_accepted_download_missing_enqueues_audio(self):
        book = {"asin": "DEMO000001"}
        frame = Mock()
        frame.downloadable_books.return_value = [book]
        frame.queue.pending = False
        dialog = MagicMock()
        dialog.__enter__.return_value.ShowModal.return_value = wx.ID_OK
        frame.bulk_download_dialog.return_value = dialog

        MainFrame.confirm_bulk_download(frame, [book], "Download Missing", ensure_audio=True)

        frame.enqueue_books.assert_called_once_with([book], {"downloadAudio": True})

    def test_download_choices_persist_without_restart_flags_and_roll_back_on_error(self):
        frame = Mock(settings=deepcopy(DEFAULTS))
        options = {**DEFAULT_DOWNLOAD, "downloadAudio": False, "downloadChapters": True, "restart": True,
                   "destination": "Selected Archive", "folder_template": "{author}/{title}",
                   "conversion": {**DEFAULT_CONVERSION, "format": "m4a"}}
        self.assertTrue(MainFrame.save_download_choices(frame, options))
        frame.save_settings.assert_called_once()
        self.assertEqual(frame.settings["archive_root"], "Selected Archive")
        self.assertEqual(frame.settings["folder_template"], "{author}/{title}")
        self.assertFalse(frame.settings["download"]["downloadAudio"])
        self.assertTrue(frame.settings["download"]["downloadChapters"])
        self.assertNotIn("restart", frame.settings["download"])
        self.assertEqual(frame.settings["conversion"]["format"], "m4a")

        frame.save_settings.side_effect = OSError("Unable to write settings")
        before = deepcopy(frame.settings)
        self.assertFalse(MainFrame.save_download_choices(frame, {**options, "destination": "Another Archive"}))
        self.assertEqual(frame.settings, before)

    def test_preview_uses_selected_template_and_chapter_format(self):
        settings = deepcopy(DEFAULTS)
        settings["conversion"]["chapter_mode"] = "separate"
        book = {"title": "Example Book", "authors": ["Example Author"]}
        with TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            options = {**DEFAULT_DOWNLOAD, "destination": str(root), "folder_template": "{format}/{title}",
                       "convert": True}
            original, chapter = map(Path, download_example_paths(settings, book, options))
            self.assertEqual(original, root / "aax" / "Example Book" / "Example Book.aax")
            self.assertEqual(chapter, root / "m4b" / "Example Book" / "Example Book - 01 - First Chapter.m4b")

            companion_only = {**options, "downloadAudio": False, "downloadPDF": True}
            self.assertEqual(download_example_paths(settings, book, companion_only),
                             [str(root / "extras" / "Example Book")])

    def test_retry_folder_prompt_cancel_keep_switch_and_restart(self):
        job = {"id": "download", "status": "Failed"}
        panel = SimpleNamespace(frame=Mock(settings={"archive_root": "Current"}), selected=lambda: [job],
                                shown_batch=lambda: {"id": "batch", "jobs": [job]}, retry_batch=Mock())
        saved = {"download": "Original"}
        panel.frame.queue.retry_folders.return_value = saved
        with (patch("downaudible_windows.transfer_views.retry_folder_dialog") as prompt,
              patch("downaudible_windows.transfer_views.wx.MessageDialog") as confirm):
            dialog = prompt.return_value.__enter__.return_value
            dialog.ShowModal.side_effect = [wx.ID_CANCEL, wx.ID_NO, wx.ID_YES, wx.ID_NO]
            confirm.return_value.__enter__.return_value.ShowModal.return_value = wx.ID_NO
            TransfersPanel.retry(panel, selected=True)
            TransfersPanel.retry(panel, restart=True)
            panel.retry_batch.assert_not_called()
            TransfersPanel.retry(panel, restart=True)
            panel.retry_batch.assert_called_once_with("batch", {"download"}, restart=True, destination="Current",
                                                      expected_folders=saved)
            TransfersPanel.retry(panel)
            panel.retry_batch.assert_called_with("batch", {"download"}, restart=False, destination=None,
                                                 expected_folders=saved)
            panel.frame.queue.retry_folders.return_value = {"download": "Current/."}
            TransfersPanel.retry(panel)
            self.assertEqual(dialog.ShowModal.call_count, 4)
            confirm.assert_called_once()

    def test_activation_retry_rejects_invalid_input_and_targets_only_selected_aax_jobs(self):
        job = {"id": "aax", "kind": "Conversion", "source": "Book.aax", "status": "Failed"}
        local = {"id": "local", "kind": "Conversion", "source": "Other.m4b", "status": "Failed"}
        completed = {"id": "saved", "kind": "Conversion", "source": "Saved.aax", "status": "Completed"}
        panel = SimpleNamespace(frame=Mock(), shown_batch=lambda: {"id": "batch"},
                                selected=lambda: [job, local, completed],
                                can_retry_with_activation=TransfersPanel.can_retry_with_activation, retry_batch=Mock())
        panel.activation_dialog = partial(TransfersPanel.activation_dialog, panel)
        with patch("downaudible_windows.transfer_views.wx.PasswordEntryDialog") as password_dialog:
            dialog = password_dialog.return_value.__enter__.return_value
            dialog.ShowModal.side_effect = [wx.ID_OK, wx.ID_OK]
            dialog.GetValue.side_effect = ["not a code", " 1a2B3c4D "]
            TransfersPanel.retry_with_activation(panel)
        panel.frame.error.assert_called_once()
        panel.frame.runner.retry_activation_reference.assert_not_called()
        arguments, options = panel.retry_batch.call_args
        self.assertEqual(arguments, ("batch", {"aax"}))
        options["prepare_activation"]()
        panel.frame.runner.retry_activation_reference.assert_called_once_with("1a2B3c4D")

    def test_reveals_all_distinct_existing_selected_outputs_and_partial_folders(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            first, second, missing = (root / name for name in ("Book.m4b", "Picture.jpg", "Missing.m4b"))
            first.touch()
            second.touch()
            first_partial, second_partial = (root / name for name in ("Partial1", "Partial2"))
            for folder in (first_partial, second_partial):
                folder.mkdir()
            jobs = [{"files": [str(first), str(missing)], "partial": first_partial},
                    {"files": [str(first), str(second)], "partial": second_partial},
                    {"files": [str(second)], "partial": second_partial},
                    {"files": [str(missing)], "partial": None}]
            frame = Mock()
            frame.runner.has_partial.side_effect = lambda job, settings: job["partial"] is not None
            frame.runner.stage_for.side_effect = lambda job, settings: SimpleNamespace(path=job["partial"])
            panel = SimpleNamespace(frame=frame, selected=lambda: jobs, shown_batch=lambda: {"settings": {}})

            TransfersPanel.reveal(panel)
            self.assertEqual(frame.show_file.call_args_list, [call(first), call(second)])
            TransfersPanel.reveal_partial(panel)
            self.assertEqual(frame.open_file.call_args_list, [call(first_partial), call(second_partial)])

    def test_restart_selected_keyboard_shortcut_leaves_the_global_accelerator_alone(self):
        panel = SimpleNamespace(frame=SimpleNamespace(guard=lambda callback: callback()),
                                retry=Mock(), reveal=Mock(), reveal_partial=Mock(), copy_errors=Mock())
        event = Mock(**{"GetKeyCode.return_value": ord("T"), "ControlDown.return_value": True,
                        "ShiftDown.return_value": True, "AltDown.return_value": False})
        TransfersPanel._key(panel, event)
        panel.retry.assert_called_once_with(selected=True, restart=True)

        panel.retry.reset_mock()
        event.GetKeyCode.return_value = ord("R")
        event.AltDown.return_value = True
        TransfersPanel._key(panel, event)
        event.Skip.assert_called_once()
        panel.retry.assert_not_called()
