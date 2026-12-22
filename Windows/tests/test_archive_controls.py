"""Exercise the menu bindings in a synthetic profile, with no changes to login settings."""
import os
from importlib.util import find_spec
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch


@unittest.skipUnless(find_spec("wx"), "Requires wxPython")
class LibrarySaveTests(unittest.TestCase):
    def test_background_saves_retry_without_repeating_the_same_alert(self):
        from downaudible_windows.app import MainFrame

        frame = SimpleNamespace(store=Mock(), library=Mock(), settings={}, _moving=False, _closed=False,
                                _last_library_save_error=None, error=Mock())
        frame.save_library = lambda: MainFrame.save_library(frame)
        failure = ValueError("The archive index contains an unsafe file path.")
        frame.store.save.side_effect = [failure, failure, OSError("Disk full"), None, failure]
        for _ in range(5):
            MainFrame._autosave_library(frame)
        self.assertEqual(frame.store.save.call_count, 5)
        self.assertEqual([call.args[0] for call in frame.error.call_args_list], [str(failure), "Disk full", str(failure)])


@unittest.skipUnless(os.name == "nt", "Native Windows menu and notification area")
class ArchiveControlTests(unittest.TestCase):
    def test_file_commands_and_tray(self):
        import wx
        from downaudible_windows import maintenance_views
        from downaudible_windows.app import MainFrame, default_resources
        from downaudible_windows.background import Tray

        resources = default_resources()
        if not resources.is_dir() and (Path.cwd() / "resources").is_dir():
            resources = Path.cwd() / "resources"
        if not (resources / "DownAudible.png").exists():
            self.skipTest("Packaged Windows resources required")
        application = wx.GetApp() or wx.App(False)
        with TemporaryDirectory() as folder:
            frame = MainFrame(Path(folder), resources, test_mode=True, demo=True)
            application.SetTopWindow(frame)
            frame.Show()
            try:
                menu = frame.GetMenuBar().GetMenu(0)
                with patch.object(maintenance_views, "review") as review, patch.object(maintenance_views, "reorganise") as plan:
                    for name in ("Archive Completeness…", "Reorganise Library…", "Undo Reorganisation…"):
                        item = next(i for i in menu.GetMenuItems() if i.GetItemLabelText() == name)
                        menu.ProcessEvent(wx.CommandEvent(wx.EVT_MENU.typeId, item.GetId()))
                    review.assert_called_once_with(frame)
                    self.assertEqual(plan.call_count, 2)
                    plan.assert_called_with(frame, True)
                from downaudible_windows.settings_views import SettingsDialog, PAGES
                with SettingsDialog(frame, "Automation") as settings:
                    page = settings.pages[PAGES.index("Automation")]
                    button = next(item for item in page.GetChildren()
                                  if isinstance(item, wx.Button) and item.GetLabel() == "Check Now")
                    with patch.object(frame.background, "check_now") as check:
                        button.ProcessEvent(wx.CommandEvent(wx.EVT_BUTTON.typeId, button.GetId()))
                        check.assert_called_once()
                request = dict(outputs=[])
                row = dict(asin="A", title="One", original=True, needOriginal=False, pdf=False, hasPDF=False,
                           needPDF=False, audio=["One.m4b"], missing=[], retired=False, plus=False,
                           removedOn=None, estimatedBytes=0, server="Missing")
                rows = [row, dict(row, asin="B", title="Two", server="Different edition")]
                with maintenance_views.ArchiveReview(frame, request, rows) as review:
                    for label, expected in (("Missing on Audiobookshelf", "A"), ("Different edition", "B")):
                        self.assertTrue(review.scope.SetStringSelection(label))
                        review.render()
                        self.assertEqual([r["asin"] for r in review.visible], [expected])
                tray = Tray(frame)
                frame.background.tray = tray
                self.assertTrue(tray.IsIconInstalled())
                popup = tray.CreatePopupMenu()
                titles = [item.GetItemLabelText() for item in popup.GetMenuItems() if not item.IsSeparator()]
                popup.Destroy()
                self.assertEqual(titles[-3:], ["Open DownAudible", "DownAudible Settings…", "Quit DownAudible"])
                frame.settings["background"]["tray"] = True
                frame.Close()
                self.assertFalse(frame.IsShown())
                tray.open()
                self.assertTrue(frame.IsShown())
            finally:
                frame._full_exit = True
                frame.Close()
                application.Yield()
