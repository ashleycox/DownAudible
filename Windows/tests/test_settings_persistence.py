"""Exercise how Settings and Setup read, apply, and discard control values."""

from importlib.util import find_spec
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase, skipUnless
from unittest.mock import Mock, patch

from downaudible_windows.media import ConversionOptions, MediaError


@skipUnless(find_spec("wx"), "Settings forms require wxPython")
class SettingsPersistenceTests(TestCase):
    def setUp(self):
        from downaudible_windows import settings_views

        self.views = settings_views
        self.alert = self.enterContext(patch.object(settings_views.wx, "MessageBox"))
        self.settings = {"setup_complete": False, "folder_template": "{title}", "conversion": {"format": "m4b"}}
        self.frame = SimpleNamespace(settings=self.settings, save_settings=Mock())
        self.dialog = SimpleNamespace(
            frame=self.frame,
            panel=Mock(),
            index=4,
            configure=Mock(),
            EndModal=Mock(),
        )

    def test_rescan_only_saves_confirmed_files_settings_and_never_scans_after_a_failed_move(self):
        self.frame.library = SimpleNamespace(all_accounts=False, books=[{"asin": "demo"}])
        self.frame.queue = SimpleNamespace(pending=False)
        self.settings["archive_root"] = "Original"
        page = SimpleNamespace(frame=self.frame, settings=self.settings,
                               values_for=lambda settings: dict(settings, archive_root="New"),
                               apply=lambda: self.settings.update(archive_root="New"))
        with (patch.object(self.views, "confirmation_dialog") as prompt, patch.object(self.views, "review") as review):
            prompt.return_value.__enter__.return_value.ShowModal.side_effect = [
                self.views.wx.ID_CANCEL, self.views.wx.ID_OK, self.views.wx.ID_OK]
            self.views.SettingsPage.rescan_files(page)
            self.frame.save_settings.assert_not_called()
            self.frame.save_settings.side_effect = [ValueError("Cancelled move"), None]
            self.views.SettingsPage.rescan_files(page)
            review.assert_not_called()
            self.assertEqual(self.settings["archive_root"], "Original")
            self.views.SettingsPage.rescan_files(page)
            self.assertEqual(self.settings["archive_root"], "New")
            review.assert_called_once_with(self.frame, parent=page)
            self.views.SettingsPage.rescan_files(page)
            self.assertEqual(review.call_count, 2)
            self.assertEqual(prompt.call_count, 3)
            self.assertEqual(self.frame.save_settings.call_count, 2)
            self.frame.queue.pending = True
            self.views.SettingsPage.rescan_files(page)
            self.assertEqual(review.call_count, 2)

    def test_rejected_setup_step_leaves_live_settings_and_bindings_intact(self):
        conversion = self.settings["conversion"]

        def apply():
            self.settings["folder_template"] = "../{title}"
            self.settings["new_value"] = True
            conversion["format"] = "mp3"
            raise ValueError("Check the folder template.")

        self.dialog.panel.apply.side_effect = apply
        self.views.SetupDialog.move(self.dialog, 1)
        self.alert.assert_called_once()
        self.assertEqual(self.settings["folder_template"], "{title}")
        self.assertNotIn("new_value", self.settings)
        self.assertIs(self.settings["conversion"], conversion)
        self.assertEqual(conversion, {"format": "m4b"})
        self.assertEqual(self.dialog.index, 4)
        self.frame.save_settings.assert_not_called()
        self.dialog.configure.assert_not_called()

    def test_failed_setup_finish_can_be_retried(self):
        self.frame.save_settings.side_effect = [PermissionError("Read-only profile"), None]
        self.views.SetupDialog.finish(self.dialog)
        self.alert.assert_called_once()
        self.assertFalse(self.settings["setup_complete"])
        self.dialog.EndModal.assert_not_called()

        self.views.SetupDialog.finish(self.dialog, help_requested=True)
        self.assertTrue(self.settings["setup_complete"])
        self.dialog.EndModal.assert_called_once_with(self.views.wx.ID_HELP)

    def test_view_toggle_preserves_the_saved_setting_when_writing_fails(self):
        from downaudible_windows.app import MainFrame

        command = Mock()
        frame = SimpleNamespace(settings={"show_sidebar": True}, _view_checks={"show_sidebar": command},
                                save_settings=Mock(side_effect=PermissionError("Read-only profile")), library=Mock())

        with self.assertRaises(PermissionError):
            MainFrame.toggle(frame, "show_sidebar")

        self.assertTrue(frame.settings["show_sidebar"])
        command.Check.assert_called_once_with(True)
        frame.library.update_status.assert_not_called()

    def test_back_from_skipped_setup_returns_to_the_page_that_was_visited(self):
        start = self.dialog.index
        self.dialog.history = [-1, 0, 1, 2, 3]
        self.views.SetupDialog.move(self.dialog, len(self.views.PAGES) - start)
        self.assertEqual(self.dialog.index, len(self.views.PAGES))
        self.views.SetupDialog.move(self.dialog, -1)
        self.assertEqual(self.dialog.index, start)

    def test_template_preview_uses_unapplied_files_and_conversion_controls(self):
        with TemporaryDirectory() as folder:
            archive = Path(folder).resolve()
            settings = {
                **self.settings, "archive_root": str(archive), "filename_case": "original",
                "chapter_filename_template": "{title}", "filename_spaces": "keep",
            }
            profile = settings["conversion"]
            mode = "separate"
            conversion = Mock()
            conversion.bindings = [
                (profile, "format", lambda: "mp3"),
                (profile, "chapter_mode", lambda: mode),
            ]
            conversion.values_for.side_effect = lambda data: self.views.Form.values_for(conversion, data)
            modal = SimpleNamespace(frame=SimpleNamespace(settings=settings), pages=[None] * len(self.views.PAGES))
            modal.pages[self.views.PAGES.index("Conversion")] = conversion
            page = SimpleNamespace(
                settings=settings,
                preview_conversion=lambda: self.views.SettingsDialog.conversion_values(modal),
                bindings=[
                    (settings, "folder_template", lambda: r"{format}\{author}"),
                    (settings, "chapter_filename_template", lambda: "{chapterNumber} {chapter}"),
                    (settings, "filename_spaces", lambda: "underscore"),
                    (settings, "filename_case", lambda: "uppercase"),
                    (settings, "filename_template", lambda: "{asin} {title}"),
                ],
            )
            page.values_for = lambda data: self.views.Form.values_for(page, data)

            self.views.SettingsPage.preview_files(page)
            self.assertIn(str(archive / "MP3" / "EXAMPLE_AUTHOR" / "01_THE_BEGINNING.mp3"),
                          self.alert.call_args.args[0])
            mode = "single"
            conversion.bindings.append((profile, "additional", lambda: [{"format": "m4b", "chapter_mode": "single"}]))
            self.views.SettingsPage.preview_files(page)
            self.assertIn(str(archive / "M4B" / "EXAMPLE_AUTHOR" / "B000000001_DEMO_BOOK.m4b"),
                          self.alert.call_args.args[0])
            self.assertIn(str(archive / "MP3" / "EXAMPLE_AUTHOR" / "B000000001_DEMO_BOOK.mp3"),
                          self.alert.call_args.args[0])
            self.assertEqual(settings["folder_template"], "{title}")
            self.assertEqual(settings["chapter_filename_template"], "{title}")
            self.assertEqual(profile, {"format": "m4b"})


@skipUnless(find_spec("wx"), "Settings forms require wxPython")
class DownloadConversionSettingsTests(TestCase):
    def demo_frame(self):
        import wx
        from downaudible_windows.app import MainFrame

        self.application = wx.GetApp() or wx.App(False)
        path = Path(self.enterContext(TemporaryDirectory()))
        frame = MainFrame(path, path, demo=True, test_mode=True)
        self.addCleanup(frame.Close, True)
        self.application.SetTopWindow(frame)
        frame.Show()
        return frame

    def test_language_is_shared_between_setup_and_settings_and_cancel_discards_it(self):
        from downaudible_windows import settings_views as views
        from downaudible_windows.localization import preference

        frame = self.demo_frame()
        index = views.PAGES.index("General")
        with views.SettingsDialog(frame) as dialog:
            dialog.pages[index].setters["code"]("fr")
        self.assertEqual(preference(frame.data_dir), "system")
        with views.SetupDialog(frame, index) as setup:
            setup.panel.setters["code"]("de")
            setup.move(1)
        self.assertEqual(preference(frame.data_dir), "de")
        with views.SettingsDialog(frame) as dialog, patch.object(dialog, "EndModal"):
            self.assertEqual(dialog.pages[index].language["code"], "de")
            dialog.pages[index].setters["code"]("system")
            dialog.on_apply(None)
        self.assertEqual(preference(frame.data_dir), "system")

    def test_restore_all_settings_confirms_and_preserves_the_library(self):
        import wx
        from copy import deepcopy
        from downaudible_windows import settings_views as views
        from downaudible_windows.download_presets import preset_values
        from downaudible_windows.state import DEFAULTS, load_settings

        frame = self.demo_frame()
        settings = frame.settings
        settings.update(archive_root=str(frame.data_dir / "My books"), keep_library_together=True,
                        setup_complete=True, background_library_refresh=False, show_sidebar=False,
                        default_download_preset="Road",
                        library_sort={"demo-account": {"field": "author"}}, library_columns=["title"],
                        library_tags={"demo-account": {"book": ["Tag"]}}, skip_library_confirmations={"hide": True})
        settings["conversion"]["additional"] = [dict(DEFAULTS["conversion"], format="mp3", output_id="other")]
        settings["download_presets"]["Road"] = preset_values(settings["download"], settings["conversion"])
        settings["background"].update(login=True, purchases=True, staged=True)
        settings["audiobookshelf"].update(server="https://example.com", auto_upload=True, include_pdf=True)
        with views.SettingsDialog(frame, "General") as dialog:
            general = dialog.pages[views.PAGES.index("General")]
            with views.reset_settings_dialog(general) as confirmation:
                self.assertEqual(confirmation.GetDefaultItem().GetId(), wx.ID_CANCEL)
            # On Windows the library saves its column order as focus moves to Settings.
            before = deepcopy(settings)
            self.assertEqual(before["default_download_preset"], "Road")
            with patch.object(views, "reset_settings_dialog") as prompt, patch.object(dialog, "EndModal") as close:
                result = prompt.return_value.__enter__.return_value
                result.ShowModal.return_value = wx.ID_CANCEL
                general.confirm_reset()
                close.assert_not_called()
                self.assertEqual(settings, before)
                result.ShowModal.return_value = wx.ID_OK
                general.confirm_reset()
                close.assert_called_once_with(wx.ID_OK)
        saved = load_settings(frame.settings_path)
        for key in ("archive_root", "keep_library_together", "setup_complete", "library_tags",
                    "audible_accounts", "audible_account"):
            self.assertEqual(saved[key], before[key])
        for key in ("conversion", "background", "show_sidebar", "background_library_refresh",
                    "skip_library_confirmations", "download_presets"):
            self.assertEqual(saved[key], DEFAULTS[key])
        self.assertEqual(saved["audiobookshelf"], dict(before["audiobookshelf"], auto_upload=False, include_pdf=False))
        for key in ("default_download_preset", "library_sort", "library_columns"):
            self.assertNotIn(key, saved)

    def test_setup_rebuilds_general_after_confirming_a_reset(self):
        import wx
        from downaudible_windows import settings_views as views

        frame = self.demo_frame()
        frame.settings.update(setup_complete=False, show_help_tags=False)
        with views.SetupDialog(frame, index=views.PAGES.index("General")) as setup:
            old_page = setup.panel
            with patch.object(views, "reset_settings_dialog") as prompt:
                prompt.return_value.__enter__.return_value.ShowModal.return_value = wx.ID_OK
                old_page.confirm_reset()
            self.assertIsNot(setup.panel, old_page)
            setup.panel.apply()
            self.assertTrue(frame.settings["show_help_tags"])
            self.assertFalse(frame.settings["setup_complete"])

    def test_reset_refuses_busy_library_and_rolls_back_failed_save(self):
        from copy import deepcopy
        from downaudible_windows.settings_views import reset_settings

        frame = self.demo_frame()
        frame.settings["background"].update(login=True, convert=True)
        frame.settings["download_presets"] = {"My preset": {}}
        before = deepcopy(frame.settings)
        frame._maintenance = True
        with self.assertRaises(ValueError):
            reset_settings(frame)
        frame._maintenance = False
        self.assertEqual(frame.settings, before)
        with patch.object(frame, "save_settings", side_effect=PermissionError()), \
                patch("downaudible_windows.background.login") as login:
            with self.assertRaises(PermissionError):
                reset_settings(frame)
            self.assertEqual(login.call_count, 2)
        self.assertEqual(frame.settings, before)

    def test_default_preset_and_batch_share_outputs_and_keep_edits_isolated(self):
        import wx
        from copy import deepcopy
        from downaudible_windows.settings_views import PAGES, SettingsDialog, PresetEditor
        from downaudible_windows.transfer_views import DownloadDialog
        from downaudible_windows.state import load_settings

        frame = self.demo_frame()
        before = deepcopy(frame.settings)
        with SettingsDialog(frame, "Downloads") as dialog:
            downloads = dialog.pages[PAGES.index("Downloads")]
            downloads.apply_preset("M4B + MP3 by chapter")
            self.assertEqual(downloads.convert_downloads.GetLabel(), "Convert downloads to M4B + MP3")
            self.assertEqual(len(dialog.conversion_values()["additional"]), 1)
            self.assertEqual(before["conversion"], frame.settings["conversion"])
        self.assertEqual(before["download"], frame.settings["download"])

        with SettingsDialog(frame, "Downloads") as dialog:
            downloads = dialog.pages[PAGES.index("Downloads")]
            downloads.apply_preset("M4B + MP3 by chapter")
            dialog.notebook.SetSelection(PAGES.index("Conversion"))
            conversion = dialog.pages[PAGES.index("Conversion")]
            conversion.setters["name"]("Home")
            conversion.select_output(1)
            conversion.setters["name"]("Car")
            conversion.setters["bitrate"](96)
            dialog.notebook.SetSelection(PAGES.index("Audiobookshelf"))
            shelf = dialog.pages[PAGES.index("Audiobookshelf")]
            shelf.upload.SetSelection(1)
            dialog.notebook.SetSelection(PAGES.index("Downloads"))
            with patch.object(downloads, "ask_preset_name", return_value="Players"):
                downloads.save_preset(None)
            downloads.apply_preset("MP3 by chapter")
            downloads.apply_preset("Players")
            self.assertEqual(shelf.upload.GetSelection(), 1)
            self.assertEqual(conversion.conversions.GetCount(), 2)
            self.assertEqual(dialog.conversion_values()["name"], "Home")
            self.assertNotIn("Players", frame.settings["download_presets"])
            with patch.object(dialog, "EndModal") as close, patch("wx.MessageBox") as alert:
                dialog.on_apply(None)
                alert.assert_not_called()
                close.assert_called_once_with(wx.ID_OK)
        saved = load_settings(frame.settings_path)
        self.assertEqual(saved["default_download_preset"], "Players")
        self.assertEqual(saved["conversion"]["additional"][0]["name"], "Car")
        self.assertEqual(saved["conversion"]["additional"][0]["bitrate"], 96)
        self.assertEqual(saved["conversion"]["upload_id"], saved["conversion"]["additional"][0]["output_id"])

        with DownloadDialog(frame, [frame.library.books[0]]) as batch:
            batch.apply_preset("M4B only")
            self.assertTrue(batch.output_format.IsShown())
            self.assertFalse(batch.outputs.IsShown())
            batch.template.ChangeValue("{title}")
            batch.remember.SetValue(True)
            batch.apply_defaults()
            self.assertEqual(batch.current_preset(), "Players")
            self.assertEqual(batch.upload.GetSelection(), 1)
            self.assertFalse(batch.output_format.IsShown())
            self.assertTrue(batch.outputs.IsShown())
            self.assertIn("Car", batch.outputs.GetValue())
            self.assertFalse(batch.remember.IsChecked())
            self.assertEqual(batch.options["folder_template"], frame.settings["folder_template"])
            self.assertIn(".mp3", batch.preview.GetValue())
            self.assertIn(".m4b", batch.preview.GetValue())
            batch.conversion["additional"][0]["name"] = "One off"
            self.assertIsNone(batch.current_preset())
            self.assertEqual(frame.settings["conversion"]["additional"][0]["name"], "Car")

        with SettingsDialog(frame, "Downloads") as dialog:
            downloads = dialog.pages[PAGES.index("Downloads")]
            with PresetEditor(dialog, frame, "Players", downloads.presets["Players"], True) as editor:
                editor.page.select_output(1)
                editor.page.setters["bitrate"](128)
                with patch.object(editor, "EndModal") as close:
                    editor.save(None)
                    close.assert_called_once_with(wx.ID_OK)
                downloads.write_presets({"Players": editor.result}, changed="Players", renamed="Players")
            self.assertEqual(dialog.conversion_values()["additional"][0]["bitrate"], 128)
            self.assertEqual(frame.settings["conversion"]["additional"][0]["bitrate"], 96)
            downloads.write_presets({"Player": downloads.presets["Players"]}, changed="Players", renamed="Player")
            self.assertEqual(downloads.current_preset(), "Player")
            downloads.write_presets({}, changed="Player")
            self.assertIsNone(downloads.current_preset())
            self.assertEqual(dialog.conversion_values()["additional"][0]["bitrate"], 128)

    def test_setup_applies_pair_and_restart_always_includes_audio(self):
        from downaudible_windows.settings_views import PAGES, SetupDialog
        from downaudible_windows.transfer_views import DownloadDialog

        frame = self.demo_frame()
        with SetupDialog(frame, PAGES.index("Downloads")) as setup:
            setup.panel.apply_preset("M4B + MP3 by chapter")
            setup.move(1)
            self.assertEqual(setup.panel.conversions.GetCount(), 2)
            self.assertEqual(frame.settings["default_download_preset"], "M4B + MP3 by chapter")
            setup.panel.select_output(1)
            setup.panel.setters["bitrate"](128)
            setup.move(-1)
            self.assertIsNone(frame.settings.get("default_download_preset"))
        frame.settings["download"].update(downloadAudio=False, downloadPDF=True)
        with DownloadDialog(frame, [frame.library.books[0]], {"restart": True}) as batch:
            batch.apply_preset("MP3 by chapter")
            batch.apply_defaults()
            self.assertTrue(batch.options["downloadAudio"])
            self.assertFalse(batch.download_audio.IsEnabled())
            self.assertEqual(len(batch.conversion["additional"]), 1)

    def test_downloads_label_tracks_settings_draft_and_saved_setup_choice(self):
        import wx

        from downaudible_windows.app import MainFrame
        from downaudible_windows.settings_views import PAGES, SettingsDialog, SetupDialog
        from downaudible_windows.transfer_views import DownloadDialog

        application = wx.GetApp() or wx.App(False)
        directory = self.enterContext(TemporaryDirectory())
        path = Path(directory)
        frame = MainFrame(path, path, demo=True, test_mode=True)
        self.addCleanup(frame.Close, True)
        application.SetTopWindow(frame)
        frame.Show()
        downloads = PAGES.index("Downloads")
        conversion = PAGES.index("Conversion")

        with SettingsDialog(frame, "Downloads") as settings:
            settings.Show()
            wx.YieldIfNeeded()
            downloads_page = settings.pages[downloads]
            checkbox = downloads_page.convert_downloads
            self.assertEqual(checkbox.GetLabel(), "Convert downloads to M4B")
            settings.notebook.SetSelection(conversion)
            output = wx.Window.FindWindowByName("Output format", settings.pages[conversion])
            self.assertTrue(output.SetStringSelection("MP3"))
            settings.notebook.SetSelection(downloads)
            wx.YieldIfNeeded()
            self.assertEqual(checkbox.GetLabel(), "Convert downloads to MP3")
            self.assertEqual(checkbox.GetName(), checkbox.GetLabel())
            self.assertEqual(frame.settings["conversion"]["format"], "m4b")

        with SettingsDialog(frame, "Downloads") as settings:
            self.assertEqual(settings.pages[downloads].convert_downloads.GetLabel(), "Convert downloads to M4B")

        with SetupDialog(frame, downloads) as setup:
            setup.move(1)
            self.assertEqual(setup.index, conversion)
            output = wx.Window.FindWindowByName("Output format", setup.panel)
            self.assertTrue(output.SetStringSelection("M4A"))
            setup.move(-1)
            self.assertEqual(setup.index, downloads)
            self.assertEqual(setup.panel.convert_downloads.GetLabel(), "Convert downloads to M4A")
            self.assertEqual(frame.settings["conversion"]["format"], "m4a")

        with DownloadDialog(frame, [frame.library.books[0]]) as download:
            self.assertEqual(download.convert.GetLabel(), "Convert to M4A")


class ConversionPreferenceTests(TestCase):
    def test_rejects_impossible_explicit_encoding_combinations(self):
        for options in (
            ConversionOptions(format="mp3", bitrate=320, sample_rate=16000),
            ConversionOptions(format="m4b", bitrate=128, sample_rate=8000, channels=1),
        ):
            with self.subTest(options=options):
                self.assertTrue(options.has_incompatible_bitrate)
                with self.assertRaisesRegex(MediaError, "lower bitrate or a higher sample rate"):
                    options.validate()

    def test_keeps_source_dependent_and_variable_bitrate_choices(self):
        for options in (
            ConversionOptions(format="m4b", bitrate=128, sample_rate=8000),
            ConversionOptions(format="mp3", bitrate=320, sample_rate=16000, mp3_bitrate_mode="variable"),
        ):
            with self.subTest(options=options):
                self.assertFalse(options.has_incompatible_bitrate)
                options.validate()
