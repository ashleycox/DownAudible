"""DownAudible's wxPython desktop entry point."""

import logging
import os
import shutil
import subprocess
import sys
from collections import deque
from copy import deepcopy
from pathlib import Path
from threading import Thread
from uuid import uuid4

import wx
import wx.adv

from .localization import tr
from .desktop import FILE_MANAGER, LINUX
from .archive import recorded_file
from .audio_import_views import review
from .audible import AudibleError
from .audiobookshelf import ShelfError, UploadQueue, UploadTarget, stored_token
from .audiobookshelf_views import ShelfUploadsDialog
from .book_file_views import BookFiles
from .book_files import path_key, source_associations
from .dialog_layout import constrain_window
from .download_presets import matching_preset, stored_presets, validate_conversions
from .helpbook import build_help
from .jobs import SECRET_SETTINGS, JobRunner, stable_id
from .library import HIDDEN_TITLES, IGNORED_TITLES, LibraryPanel
from .library_catalog import HIDDEN_BOOKS, IGNORED_BOOKS, SKIP_CONFIRMATIONS, book_has_rule, book_identity, profile_id
from .library_location_views import change_destination, choose, open_library
from .media import MediaTools
from .media_views import MediaViews
from .notification_sounds import duration_ms
from .portable_archive_views import ArchiveTools
from .queue import RETRYABLE, BatchQueue
from .release import installed_release
from .settings_views import SettingsDialog, SetupDialog, place_dialog, save_settings_changes
from .state import (
    DEFAULT_DOWNLOAD,
    FEEDBACK_EVENTS,
    load_settings,
    write_json,
)
from .transfer_views import DownloadDialog, TransfersPanel
from .updater import (
    UpdateError,
    check_update,
    download_verified,
    running_windows_architecture,
    schedule_verified_install,
)
from .archive_files import ArchiveFiles

LOG = logging.getLogger(__name__)
# Some wxPython builds export the notification event IDs without Python binders.
NOTIFICATION_CLICK = wx.PyEventBinder(wx.adv.wxEVT_NOTIFICATION_MESSAGE_CLICK, 1)
NOTIFICATION_DISMISSED = wx.PyEventBinder(wx.adv.wxEVT_NOTIFICATION_MESSAGE_DISMISSED, 1)
CHECKED_DOWNLOAD_OUTPUTS = ("downloadAudio", "downloadPDF", "downloadCover", "downloadChapters", "downloadAnnotations")
RELEASE = installed_release()
VERSION = RELEASE.version
ROOT = Path(__file__).resolve().parents[1]
PROJECT = "https://github.com/ashleycox/DownAudible"
DONATION = "https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE"


def default_resources():
    configured = os.environ.get("DOWNAUDIBLE_RESOURCES")
    return Path(configured) if configured else ROOT / "resources"


def media_tools(resources, *, demo=False):
    if sys.platform == "win32":
        return MediaTools(resources / "Media" / "ffmpeg.exe", resources / "Media" / "ffprobe.exe")
    if LINUX:
        return MediaTools(resources / "Media" / "ffmpeg", resources / "Media" / "ffprobe")
    local = Path("/Applications/DownAudible.app/Contents/Resources/MediaSupport")
    return MediaTools(*(local / tool if not demo and (local / tool).is_file() else Path(shutil.which(tool) or tool)
                        for tool in ("ffmpeg", "ffprobe")))


class MainFrame(ArchiveFiles, wx.Frame):
    MINIMUM_SIZE = (380, 280)

    def __init__(self, data_dir, resource_dir, *, demo=False, test_mode=False, store=None):
        super().__init__(None, title="DownAudible", size=(1230, 770), name="DownAudible")
        self.data_dir, self.resource_dir, self.demo = data_dir, resource_dir, demo
        self.store = store
        self._last_library_save_error = None
        self.next_library = None
        self._moving = False
        self._maintenance = False
        self._full_exit = False
        if store and store.read_only:
            self.SetTitle(tr("DownAudible — Read Only"))
        icons = ROOT.parent / "AppAssets" if LINUX else resource_dir
        self.app_icon = wx.Icon()
        icon = icons / "DownAudible.ico"
        if icon.is_file():
            self.app_icon = wx.Icon(str(icon), wx.BITMAP_TYPE_ICO)
        elif (icons / "DownAudible.png").is_file():
            thumbnail = wx.Image(str(icons / "DownAudible.png"), wx.BITMAP_TYPE_PNG).Scale(64, 64, wx.IMAGE_QUALITY_HIGH)
            self.app_icon.CopyFromBitmap(wx.Bitmap(thumbnail))
        if self.app_icon.IsOk():
            self.SetIcon(self.app_icon)
        self.test_mode = test_mode
        self.settings_path = data_dir / "Settings.json"
        self.settings = load_settings(self.settings_path)
        wx.ToolTip.Enable(self.settings["show_help_tags"])
        if demo:
            self.settings["archive_root"] = str(data_dir / "Audiobooks")
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.tools = media_tools(resource_dir, demo=demo)
        self._help_root = None
        self._update_checking = False
        self._staged_update = None
        self._staged_release = None
        self._restart_for_update = False
        self._closed = False
        self._exit_pending = False
        self._exit_without_saving = False
        self._notifications = {}
        self._feedback_sounds = deque()
        self._feedback_timer = None
        self._refresh_pending = False
        self._latest_status = None
        self._receipts = {}
        self._pdf_receipts = {}
        self._index_generation = 0
        self._index_pending = False
        self._index_callbacks = []
        self._load_receipts()

        content = wx.Panel(self)
        self.content_sizer = wx.BoxSizer(wx.HORIZONTAL)
        content.SetSizer(self.content_sizer)
        inset = self.FromDIP(12)
        self.sidebar = wx.ListBox(
            content, choices=[tr("Library"), tr("Convert Files"), tr("Downloads")], name=tr("Workspaces"),
            style=wx.LB_SINGLE | wx.BORDER_NONE,
        )
        if wx.Platform == "__WXMSW__":
            self.sidebar.SetLabel(tr("Workspaces"))
        self.sidebar.SetBackgroundColour(content.GetBackgroundColour())
        best = self.sidebar.GetBestSize()
        # Leave room for GTK's scrollbar when the list first measures its rows.
        height = max(best.height, self.FromDIP(96)) if LINUX else best.height
        self.sidebar.SetMinSize((max(self.FromDIP(138), best.width), height))
        self.sidebar.Bind(wx.EVT_LISTBOX, lambda event: self.show_workspace(event.GetSelection(), focus=False))
        self.content_sizer.Add(self.sidebar, 0, wx.ALL, inset)
        self.sidebar_divider = wx.StaticLine(content, style=wx.LI_VERTICAL)
        self.content_sizer.Add(self.sidebar_divider, 0, wx.EXPAND | wx.TOP | wx.BOTTOM, inset)
        self.workspace = wx.Panel(content)
        self.workspace.layout = wx.BoxSizer(wx.VERTICAL)
        self.workspace.SetSizer(self.workspace.layout)
        self.content_sizer.Add(self.workspace, 1, wx.EXPAND | wx.ALL, inset)
        self.library = LibraryPanel(self.workspace, self)
        self.media_views = MediaViews(self)
        self.archive_tools = ArchiveTools(self)
        self.book_files = BookFiles(self)
        self.converter = self.media_views.panel(self.workspace)
        self.transfers = TransfersPanel(self.workspace, self)
        self.pages = [self.library, self.converter, self.transfers]
        for page in self.pages:
            self.workspace.layout.Add(page, 1, wx.EXPAND)
        self.audiobookshelf = UploadQueue(
            data_dir / "Audiobookshelf Uploads.json",
            changed=lambda status, detail: wx.CallAfter(self.shelf_upload_changed, status, detail),
        )
        self.configure_audiobookshelf()
        self.runner = JobRunner(data_dir, self.library.client, self.tools, demo=demo,
                                completed_download=self.queue_audiobookshelf,
                                widevine_enabled=self.library.widevine_enabled_for)
        self.queue = BatchQueue(data_dir / "Queue.json", self.runner.run, self.queue_changed,
                                lambda batch, events, settings: wx.CallAfter(self.finish_batch, batch, events, settings),
                                has_partial=self.runner.has_partial,
                                book_finished=lambda: wx.CallAfter(self.finish_book))
        self.runner.pacer.configure(self.settings.get("daily_download_limit"))
        self.transfers.refresh()
        self.layout = wx.BoxSizer(wx.VERTICAL)
        self.layout.Add(content, 1, wx.EXPAND)
        self.SetSizer(self.layout)

        self.CreateStatusBar()
        self.GetStatusBar().Show(self.settings["show_status"])
        self.sidebar.Show(self.settings["show_sidebar"])
        self.sidebar_divider.Show(self.settings["show_sidebar"])
        self.status = self.GetStatusBar()
        self.set_status(tr("Ready"))
        if self.queue.recovery_warning:
            wx.CallAfter(self.error, self.queue.recovery_warning, tr("Could Not Restore Transfer Queue"))
        if LINUX:
            # GTK initially allocates one pixel to the menu in a hidden frame.
            # Lay out the controls once, with the menu at its measured height.
            content.Hide()
            self.Bind(wx.EVT_PAINT, self._first_paint)
        else:
            self._menu_bar()
        self.show_workspace(0)
        self.Bind(wx.EVT_CLOSE, self.on_close)
        self.fit_display()
        self.Bind(wx.EVT_DPI_CHANGED, self._display_changed)
        self.Bind(wx.EVT_DISPLAY_CHANGED, self._display_changed)
        self.watcher = wx.Timer(self)
        self.Bind(wx.EVT_TIMER, self.monitor_files, self.watcher)
        self.update_timer = wx.Timer(self)
        self.Bind(wx.EVT_TIMER, lambda event: self.check_updates(quiet=True) if self.settings["check_updates"] else None,
                  self.update_timer)
        from .background import Background
        self.background = Background(self)
        self._review_due = False
        self.Bind(wx.EVT_ACTIVATE, self.activation_changed)
        if not demo:
            self.watcher.Start(5000)
            wx.CallAfter(self.monitor_files)
            if not LINUX:
                self.update_timer.Start(6 * 60 * 60 * 1000)
                wx.CallAfter(self.start_update_checks)

    def fit_display(self):
        display = wx.Display.GetFromWindow(self)
        work = wx.Display(0 if display == wx.NOT_FOUND else display).GetClientArea()
        if work.width > 0 and work.height > 0:
            margin = 2 * self.FromDIP(12)
            width = min(self.FromDIP(1230), max(1, work.width - margin))
            height = min(self.FromDIP(770), max(1, work.height - margin))
            minimum = self.FromDIP(self.MINIMUM_SIZE)
            self.SetMinSize((min(minimum.width, width), min(minimum.height, height)))
            self.SetSize((width, height))
            self.SetPosition((work.x + (work.width - width) // 2, work.y + (work.height - height) // 2))

    def _display_changed(self, event):
        event.Skip()
        wx.CallAfter(constrain_window, self, self.MINIMUM_SIZE)

    def guard(self, callback, *args, **kwargs):
        try:
            return callback(*args, **kwargs)
        except Exception as error:
            self.error(str(error) or type(error).__name__)

    def error(self, message, title="DownAudible"):
        if self.test_mode:
            LOG.error("%s: %s", title, message)
        else:
            wx.MessageBox(message, title, wx.OK | wx.ICON_ERROR, self)

    def set_status(self, value):
        if hasattr(self, "status"):
            self.SetStatusText(value)
        self._latest_status = value

    def clear_cache(self):
        from .maintenance_views import confirm
        if self._maintenance or getattr(self, "_review_open", False):
            self.set_status(tr("Wait for file checks to finish."))
            return
        if confirm(self, tr("Clear saved file identities, checksums and dismissed file reviews? Books and accounts are kept."), tr("Clear Cache")):
            for name in ("Cache", "File Identities"):
                folder = self.data_dir / name
                if folder.exists() and not folder.is_symlink() and folder.resolve() == folder:
                    for file in folder.glob("*.sqlite" if name == "Cache" else "*.json"):
                        file.unlink()
            from .book_files import clear_receipt_cache
            clear_receipt_cache()
            self.settings.pop("reviewed_files", None)
            self.save_settings()
            self.background.monitor.close()
            self._load_receipts()
            self.set_status(tr("Cache cleared. The library will be checked again."))

    def review_storage(self):
        from .maintenance_views import storage
        self.guard(storage, self)

    def open_archive_files(self, asin):
        entry = self.library.catalogue.get(self.library.active_account_id) or {}
        book = next((book for book in self.library.books + entry.get("retired", []) if book["asin"] == asin), None)
        if book:
            self.book_files.show(book)

    def choose_library(self, requested=None):
        if (not self.store or self.queue.pending or self.library._refresh_request or self._moving
                or any(entry["status"] == "Uploading" for entry in self.audiobookshelf.snapshot())):
            self.set_status(tr("Wait for active transfers or library checks to finish."))
            return
        if requested is None:
            requested = choose(self.store.home, self)
        if requested:
            self.next_library = requested
            if not self.Close():
                self.next_library = None

    def save_library(self):
        if getattr(self, "store", None) and not self._moving and not self._closed:
            self.store.save(self.settings, self.library.catalogue)
            self._last_library_save_error = None

    def _autosave_library(self):
        try:
            self.save_library()
        except (OSError, ValueError) as error:
            message = str(error) or type(error).__name__
            if message != self._last_library_save_error:
                self._last_library_save_error = message
                self.error(message, tr("Could Not Save Library"))

    def writable_library(self):
        if getattr(self, "store", None):
            try:
                self.store.verify()
            except (ValueError, OSError) as error:
                self.error(str(error), tr("Library Unavailable"))
                return False
        return True

    def save_settings(self):
        if name := self.settings.get("default_download_preset"):
            if not matching_preset(name, stored_presets(self.settings), self.settings["download"], self.settings["conversion"]):
                self.settings.pop("default_download_preset")
        if getattr(self, "store", None) and hasattr(self, "queue"):
            change_destination(self)
            self.save_library()
        write_json(self.settings_path, self.settings)
        if hasattr(self, "library"):
            self.library.configure_background_refresh()
        if hasattr(self, "audiobookshelf"):
            self.configure_audiobookshelf()
        runner = getattr(self, "runner", None)
        if runner is not None and runner.pacer.configure(self.settings.get("daily_download_limit")):
            self.queue.pacing_changed()
        self.sidebar.Show(self.settings["show_sidebar"])
        self.sidebar_divider.Show(self.settings["show_sidebar"])
        self.GetStatusBar().Show(self.settings["show_status"])
        wx.ToolTip.Enable(self.settings["show_help_tags"])
        self.Layout()

    def show_settings(self, page=None):
        was_checking = self.settings["check_updates"]
        with SettingsDialog(self, page) as dialog:
            if dialog.ShowModal() == wx.ID_OK:
                self.converter.sync_settings()
                self.transfers.refresh()
                self.library.render()
                self.scan_archive()
                if self.settings["check_updates"] and not was_checking:
                    self.check_updates(quiet=True)

    def setup(self):
        with SetupDialog(self) as dialog:
            result = dialog.ShowModal()
        if result == wx.ID_HELP:
            self.show_help()
        self.library.update_accounts()
        self.library.render()
        self.converter.sync_settings()

    def configure_audiobookshelf(self):
        settings = self.settings["audiobookshelf"]
        try:
            target = UploadTarget.from_settings(settings)
            token = stored_token(self.library.client, target.server) if target else ""
        except ShelfError as error:
            self.audiobookshelf.configure(None, "")
            wx.CallAfter(self.shelf_upload_changed, "Failed", str(error))
            return
        self.audiobookshelf.configure(target, token, automatic=bool(settings.get("auto_upload")),
                                     include_pdf=bool(settings.get("include_pdf")))

    def queue_audiobookshelf(self, book, receipt):
        try:
            self.audiobookshelf.upload_automatically(book, receipt)
        except (ShelfError, OSError) as error:
            message = str(error) if isinstance(error, ShelfError) else tr("A saved audio file could not be read for upload.")
            wx.CallAfter(self.shelf_upload_changed, "Failed", message)

    def shelf_upload_changed(self, status, detail):
        if status == "Failed" and not self._closed:
            self.set_status(tr("Audiobookshelf upload failed. {0}", detail))

    def show_audiobookshelf(self):
        with ShelfUploadsDialog(self, position=place_dialog) as dialog:
            dialog.ShowModal()

    def _first_paint(self, event):
        event.Skip()
        self.Unbind(wx.EVT_PAINT, handler=self._first_paint)
        wx.CallAfter(self._show_desktop)

    def _show_desktop(self):
        if self and not self._closed:
            self._menu_bar()
            self.workspace.GetParent().Show()
            self.Layout()
            self.show_workspace(self.sidebar.GetSelection())

    def _menu_bar(self):
        self.Bind(wx.EVT_MENU_OPEN, self.refresh_open_menus)
        menubar = wx.MenuBar()
        self._menu_populators = {}

        def item(menu, label, action, *, checked=None):
            entry = menu.Append(wx.ID_ANY, label) if checked is None else menu.AppendCheckItem(wx.ID_ANY, label)
            if checked is not None:
                entry.Check(bool(checked))
            menu.Bind(wx.EVT_MENU, lambda event: self.guard(action), entry)
            return entry

        def live_submenu(parent, title, populate):
            menu = wx.Menu()
            populate(menu)
            parent.AppendSubMenu(menu, title)
            self._menu_populators[menu] = populate

        file = wx.Menu()
        from . import maintenance_views
        item(file, tr("Choose Library…"), self.choose_library)
        item(file, tr("Archive Completeness…") + "\tCtrl+Shift+K", lambda: self.guard(maintenance_views.review, self))
        item(file, tr("Edit Metadata…"), self.edit_metadata)
        item(file, tr("Storage and Cleanup…"), self.review_storage)
        item(file, tr("Reorganise Library…"), lambda: self.guard(maintenance_views.reorganise, self))
        item(file, tr("Undo Reorganisation…"), lambda: self.guard(maintenance_views.reorganise, self, True))
        item(file, tr("Import Audiobooks from Folder…") + "\tCtrl+Shift+F", self.import_folder)
        item(file, tr("Re-scan Files for Changes") + "\tCtrl+Shift+R", lambda: review(self))
        item(file, tr("Show Matched Folder in {0}", tr(FILE_MANAGER)), lambda: self.open_file(self.matched_folder()) if self.matched_folder() else None)
        item(file, tr("Stop Matching This Folder"), self.stop_matching_folder)
        file.AppendSeparator()
        item(file, tr("Add Audio Files…") + "\tCtrl+O", self.add_audio_files)
        item(file, tr("Add Audio Folder…") + "\tCtrl+Shift+O", self.add_audio_folder)
        file.AppendSeparator()
        item(file, tr("Settings…") + "\tCtrl+,", self.show_settings)
        item(file, tr("Exit") + "\tAlt+F4", self.Close)
        menubar.Append(file, tr("&File"))

        view = wx.Menu()
        item(view, tr("Library") + "\tCtrl+1", lambda: self.show_workspace(0))
        item(view, tr("Convert Files") + "\tCtrl+3", lambda: self.show_workspace(1))
        item(view, tr("Downloads") + "\tCtrl+2", self.show_transfers)
        view.AppendSeparator()
        item(view, tr("Find in Library") + "\tCtrl+F", self.find_library)
        item(view, tr("Sort Library"), self.library.show_sort)
        item(view, tr("Reverse Sort Order"), self.library.reverse_sort)
        item(view, tr("Filter Library"), self.library.show_filter)
        self._title_filter_items = {
            scope: item(view, tr("Show {0}", tr(scope)), lambda scope=scope: self.library.toggle_title_filter(scope),
                        checked=self.library.filters.get("visibility") == scope)
            for scope in (HIDDEN_TITLES, IGNORED_TITLES)
        }
        item(view, tr("Clear Filters"), self.library.clear_filters)
        item(view, tr("Library Status…") + "\tCtrl+Shift+S", self.library.show_library_status)
        view.AppendSeparator()
        self._view_checks = {
            key: item(view, label, lambda key=key: self.toggle(key), checked=self.settings[key])
            for key, label in (("show_sidebar", tr("Show Sidebar")), ("show_status", tr("Show Status Bar")))
        }
        item(view, tr("Show DownAudible") + "\tCtrl+0", self.show_main_window)
        menubar.Append(view, tr("&View"))

        books = wx.Menu()
        item(books, tr("Refresh Library") + "\tCtrl+R", self.library.refresh)
        item(books, tr("Refresh All Accounts"), lambda: self.library.refresh(all_accounts=True))
        item(books, tr("Library Changes…"), self.library.show_library_changes)
        live_submenu(books, tr("Saved Views"), self.library.populate_saved_views)
        item(books, tr("Select All Books") + "\tCtrl+Shift+A", self.library.select_all)
        downloads = wx.Menu()
        item(downloads, tr("Download Selected") + "\tCtrl+D", lambda: self.request_selected_downloads(self.library.selected_books()))
        item(downloads, tr("Download Selected As…") + "\tCtrl+Alt+D", lambda: self.review_download(self.library.selected_books()))
        item(downloads, tr("Download Visible Results…"), lambda: self.confirm_bulk_download(
            self.library.visible_books(), tr("Download Visible Results")))
        downloads.AppendSeparator()
        item(downloads, tr("Download Missing") + "\tCtrl+Shift+D", self.request_missing_downloads)
        item(downloads, tr("Download Missing As…") + "\tCtrl+Alt+Shift+D", lambda: self.request_missing_downloads(customizing=True))
        item(downloads, tr("Download Missing PDFs…"), self.request_missing_pdfs)
        item(downloads, tr("Download New Titles…"), self.library.show_pending_backups)
        item(downloads, tr("Download Entire Library") + "\tCtrl+Shift+L", lambda: self.confirm_bulk_download(
            self.library.books, tr("Download Entire Library")))
        item(downloads, tr("Download Entire Library As…") + "\tCtrl+Alt+Shift+L", lambda: self.review_download(
            self.library.books))
        downloads.AppendSeparator()
        item(downloads, tr("Add Selected to Queue…"), lambda: self.review_add(self.library.selected_books()))
        item(downloads, tr("Add Visible Results to Queue…"), lambda: self.review_add(self.library.visible_books()))
        item(downloads, tr("Restart Selected Incomplete Downloads…"), self.library.restart_selected_downloads)
        books.AppendSubMenu(downloads, tr("&Download"))
        live_submenu(books, tr("Selected Books"), lambda menu: self.library.populate_selected_book_actions(
            menu, self.library.selected_books()))
        item(books, tr("Edit Book…") + "\tCtrl+E", self.edit_selected)
        item(books, tr("Verify and Repair Archive…"), self.media_views.verify)
        item(books, tr("Export Archive Index…"), self.archive_tools.export_index)
        item(books, tr("Open Archive…"), self.archive_tools.open_archive)
        item(books, tr("Repair from Backup…"), self.archive_tools.repair_from_backup)
        item(books, tr("Export Library…"), self.library.export_books)
        exports = wx.Menu()
        for extension in (".json", ".csv", ".tsv", ".xlsx"):
            caption = tr("Excel (.xlsx)…") if extension == ".xlsx" else f"{extension[1:].upper()}…"
            item(exports, caption, lambda extension=extension: self.library.export_books(extension=extension))
        books.AppendSubMenu(exports, tr("Export Library Format"))
        item(books, tr("Export Visible Results…"), lambda: self.library.export_books(True))
        item(books, tr("Export Visible Results to Goodreads…"), self.library.export_to_goodreads)
        live_submenu(books, tr("Conversion"), self.populate_conversion_menu)
        menubar.Append(books, tr("&Audiobooks"))

        jobs = wx.Menu()
        self._transfer_commands = {
            key: item(jobs, label, lambda action=action: self.run_transfer_action(action))
            for key, label, action in (
                ("cancel", tr("Cancel Batch") + "\tCtrl+.", self.queue.cancel),
                ("retry", tr("Retry Incomplete") + "\tCtrl+Alt+R", self.transfers.retry),
                ("restart", tr("Restart Incomplete Downloads…") + "\tCtrl+Alt+Shift+R", lambda: self.transfers.retry(restart=True)),
                ("clear", tr("Clear Completed") + "\tCtrl+Alt+K", self.transfers.clear_completed),
            )
        }
        live_submenu(jobs, tr("Selected Transfers"), lambda menu: self.transfers.populate_actions(menu, shortcut_labels=False))
        menubar.Append(jobs, tr("&Downloads"))

        tools = wx.Menu()
        item(tools, tr("Audible Accounts…"), self.library.manage_accounts)
        live_submenu(tools, tr("Account Actions"), self.library.populate_account_actions)
        item(tools, tr("Audible Tools…"), self.library.audible_tools)
        item(tools, tr("Wish List…"), self.library.wishlist)
        item(tools, tr("Listening Statistics…"), self.library.show_listening_stats)
        item(tools, tr("Check for Better-Quality Audio…"), self.library.show_quality_audit)
        item(tools, tr("Audiobookshelf Uploads…"), self.show_audiobookshelf)
        menubar.Append(tools, tr("&Tools"))

        help_menu = wx.Menu()
        item(help_menu, tr("DownAudible Help") + "\tF1", self.show_help)
        item(help_menu, tr("Keyboard Shortcuts"), lambda: self.show_help(10))
        item(help_menu, tr("Settings Reference"), lambda: self.show_help(12))
        item(help_menu, "Widevine Stereo", lambda: self.show_help(13))
        item(help_menu, "Audiobookshelf", lambda: self.show_help(14))
        item(help_menu, tr("Set Up DownAudible…"), self.setup)
        if LINUX:
            item(help_menu, tr("View Releases…"), self.check_updates)
        else:
            item(help_menu, tr("Check for Updates…"), self.check_updates)
        item(help_menu, tr("Donate…"), lambda: wx.LaunchDefaultBrowser(DONATION))
        help_menu.AppendSeparator()
        item(help_menu, tr("About DownAudible"), self.about)
        menubar.Append(help_menu, tr("&Help"))
        self.SetMenuBar(menubar)
        self.refresh_transfer_menu()

    def refresh_open_menus(self, event):
        event.Skip()
        if event.IsPopup() or event.GetMenu() is None:
            return
        for key, entry in self._view_checks.items():
            entry.Check(self.settings[key])
        for scope, entry in self._title_filter_items.items():
            entry.Check(self.library.filters.get("visibility") == scope)
        self.refresh_transfer_menu()
        # wxMSW sends one open event per menu-bar navigation, including moves between menus.
        for submenu, populate in self._menu_populators.items():
            for entry in submenu.GetMenuItems():
                submenu.Unbind(wx.EVT_MENU, id=entry.GetId())
                submenu.DestroyItem(entry)
            populate(submenu)

    def refresh_transfer_menu(self):
        if not self.GetMenuBar():
            return
        busy = self.queue.pending
        batch = self.transfers.shown_batch()
        jobs = batch["jobs"] if batch else ()
        self._transfer_commands["cancel"].Enable(busy)
        self._transfer_commands["retry"].Enable(not busy and any(job["status"] in RETRYABLE for job in jobs))
        self._transfer_commands["restart"].Enable(not busy and any(self.transfers.can_restart(job, batch) for job in jobs))
        self._transfer_commands["clear"].Enable(not busy and any(job["status"] == "Completed" for job in jobs))

    def run_transfer_action(self, action):
        self.show_transfers()
        action()

    def populate_conversion_menu(self, menu):
        converter = self.converter
        selected = converter.selected_files()
        player_ready = any(audio.format in {"m4a", "m4b", "mp3"} for audio in selected)
        entries = (
            (tr("Conversion Options…"), converter.conversion_options, True),
            (tr("Choose Destination…"), converter.choose_destination, not self.settings.get("save_beside_source")),
            (tr("Convert Selected") if selected else tr("Convert All"), converter.convert_selection, converter.convert_button.IsEnabled()),
            (tr("Edit Book…"), converter.edit, converter.edit_button.IsEnabled()),
            (tr("Show in {0}", tr(FILE_MANAGER)), converter.reveal_selection, bool(selected)),
            (tr("Open Audio in Default Player"), converter.open_selection, player_ready),
            (tr("Export CUE Sheet…"), converter.export_cue, converter.can_export_cue()),
            (tr("Copy Path"), converter.copy_paths, bool(selected)),
            (tr("Remove from List"), converter.remove, bool(selected)),
            (tr("Clear List"), converter.clear, converter.clear_button.IsEnabled()),
        )
        for caption, action, enabled in entries:
            self.library._menu_action(menu, caption, action, enabled)

    def toggle(self, key):
        current = self.settings[key]
        try:
            self.settings[key] = not current
            self.save_settings()
        except (OSError, ValueError):
            self.settings[key] = current
            self._view_checks[key].Check(current)
            raise
        self.library.update_status()

    def about(self):
        info = wx.adv.AboutDialogInfo()
        info.SetName("DownAudible")
        info.SetVersion(tr("{0} (build {1})", VERSION, RELEASE.build))
        info.SetDescription(tr("Download, archive and convert audiobooks from your Audible library."))
        info.SetCopyright(tr("Copyright © Ashley Cox"))
        info.SetWebSite(PROJECT, tr("DownAudible on GitHub"))
        info.AddDeveloper("Ashley Cox")
        info.SetLicence(tr("GNU Affero General Public License, version 3"))
        wx.adv.AboutBox(info, self)

    def show_workspace(self, index, *, focus=True):
        self.sidebar.SetSelection(index)
        for position, page in enumerate(self.pages):
            page.Show(position == index)
        self.workspace.Layout()
        if index == 2:
            self.transfers.refresh()
            self.refresh_transfer_menu()
        if not focus:
            return
        if index == 2:
            self.transfers.list.SetFocus()
        elif index == 0:
            self.library.focus_workspace()
        else:
            self.converter.activate()

    def show_converter(self):
        self.show_workspace(1)

    def show_transfers(self):
        self.show_workspace(2)

    def find_library(self):
        self.show_workspace(0)
        self.library.focus_search()

    def add_audio_files(self):
        self.show_workspace(1)
        self.converter.add_files()

    def add_audio_folder(self):
        self.show_workspace(1)
        self.converter.add_folder()

    def downloadable_books(self, books, *, audio=None):
        books = list(books)
        active = self.settings.get("audible_account")
        if audio is None:
            audio = self.settings.get("download", {}).get("downloadAudio", True)
        owners = {profile_id(book, active) for book in books}
        signed_in = {owner for owner in owners if self.library.is_signed_in(owner)}
        return [book for book in books if profile_id(book, active) in signed_in
                and not (audio and book_has_rule(self.settings, IGNORED_BOOKS, book)) and (
            book.get("isDownloadable", True) or self.matched_files(book) or self.settings["existing_files"] == "reuse"
            and any(copy.original and copy.is_complete() for copy in self.archived_audio_copies(book)))]

    def bulk_download_dialog(self, title, count):
        noun = tr("book") if count == 1 else tr("books")
        dialog = wx.Dialog(self, title=title)
        layout = wx.BoxSizer(wx.VERTICAL)
        message = wx.StaticText(dialog, label=tr("Download {0} {1} using your saved download options?", count, noun))
        layout.Add(message, 0, wx.ALL, 16)
        buttons = wx.StdDialogButtonSizer()
        cancel = wx.Button(dialog, wx.ID_CANCEL)
        download = wx.Button(dialog, wx.ID_OK, tr("Download"))
        buttons.AddButton(cancel)
        buttons.AddButton(download)
        buttons.Realize()
        cancel.SetDefault()
        cancel.SetFocus()
        layout.Add(buttons, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, 16)
        dialog.SetSizerAndFit(layout)
        dialog.CentreOnParent()
        return dialog

    def request_missing_downloads(self, *, customizing=False):
        scope = self.library.all_accounts, self.library.active_account_id
        if not self.library.browsing or self.queue.pending:
            self.set_status(tr("Open an Audible library and wait for any active transfers before downloading missing audio."))
            return
        request = object()
        self._missing_download_request = request

        def finish():
            if self._missing_download_request is not request:
                return
            self._missing_download_request = None
            if self._closed or self.queue.pending or (self.library.all_accounts, self.library.active_account_id) != scope:
                return
            missing = self.library.missing_books()
            if not missing:
                self.set_status(tr("Every downloadable title has a saved or matched audio file."))
            elif customizing:
                self.review_download(missing, ensure_audio=True)
            else:
                self.confirm_bulk_download(missing, tr("Download Missing"), ensure_audio=True)

        self.recheck_saved_files(on_complete=finish)

    def request_missing_pdfs(self):
        if self.queue.pending:
            self.set_status(tr("Wait for the current batch before downloading missing PDFs."))
            return
        self._load_receipts()
        root = self.selected_archive_root()
        candidates = [book for book in self.library.books if book.get("hasPDF") is True]
        fallback = self.library.active_account_id
        owners = {profile_id(book, fallback) for book in candidates}
        signed_in = {owner for owner in owners if self.library.is_signed_in(owner)}
        books = []
        for book in candidates:
            owner, asin = book_identity(book, fallback)
            saved = self._pdf_receipts.get((root, owner, asin), ())
            if owner in signed_in and not any(recorded_file(path, sizes) for path, sizes in saved):
                books.append(book)
        if not books:
            self.set_status(tr("No missing PDFs for signed-in accounts in this library view."))
            return
        with wx.MessageDialog(self, tr("Download missing companion PDFs for {0} books? Saved audio stays in place.", f'{len(books):,}'),
                              tr("Download Missing PDFs"), wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION) as confirmation:
            confirmation.SetYesNoLabels(tr("Download PDFs"), tr("Cancel"))
            if confirmation.ShowModal() == wx.ID_YES:
                self.enqueue_books(books, {**DEFAULT_DOWNLOAD, "downloadAudio": False, "downloadPDF": True}, pdf_backfill=True)

    def confirm_bulk_download(self, books, title, *, ensure_audio=False):
        if self.queue.pending:
            self.review_add(books)
            return
        eligible = self.downloadable_books(books, audio=True if ensure_audio else None)
        if not eligible:
            self.set_status(tr("No downloadable books are available for this action."))
            return
        if not ensure_audio and not any(self.settings["download"][key] for key in CHECKED_DOWNLOAD_OUTPUTS):
            self.enqueue_books(eligible)
            return
        with self.bulk_download_dialog(title, len(eligible)) as dialog:
            if dialog.ShowModal() == wx.ID_OK:
                self.enqueue_books(eligible, {"downloadAudio": True} if ensure_audio else None)

    def request_selected_downloads(self, books):
        if self.queue.pending:
            self.review_add(books)
        elif len(books) > 1:
            self.confirm_bulk_download(books, tr("Download Selected"))
        else:
            self.enqueue_books(books)

    def review_download(self, books, *, restart=False, ensure_audio=False):
        eligible = self.downloadable_books(books, audio=ensure_audio or restart)
        if restart:
            eligible = [book for book in eligible if self.has_incomplete_download(book)]
        if not eligible:
            self.set_status(tr("No partial audio is available to restart.") if restart else tr("Select at least one downloadable book."))
            return
        if self.queue.pending:
            if restart:
                self.error(tr("Wait for the current batch before restarting downloads."))
            else:
                self.review_add(eligible)
            return
        options = {"downloadAudio": True} if ensure_audio or restart else {}
        if restart:
            options["restart"] = True
        with DownloadDialog(self, eligible, options, tr("Restart Incomplete Downloads") if restart else tr("Download As")) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
            if dialog.remember.IsChecked() and not self.save_download_choices(dialog.options):
                return
            options = {key: dialog.options[key] for key in DEFAULT_DOWNLOAD}
            self.enqueue_books(eligible, {**options, "restart": restart}, batch_choices=dialog.options)

    def save_download_choices(self, options):
        try:
            with save_settings_changes(self):
                self.settings.update(archive_root=options["destination"], folder_template=options["folder_template"],
                                     conversion=deepcopy(options.get("conversion", self.settings["conversion"])))
                self.settings["download"].update({key: options[key] for key in DEFAULT_DOWNLOAD})
                if name := options.get("default_download_preset"):
                    self.settings["default_download_preset"] = name
                else:
                    self.settings.pop("default_download_preset", None)
        except (OSError, ValueError) as error:
            self.error(str(error), tr("Download Options Could Not Be Saved"))
            return False
        return True

    def can_add_downloads(self):
        return not self.library.all_accounts and self.queue.download_addition_state(self.library.active_account_id) is not None

    def download_queue_additions(self, books, state=None):
        if self.library.all_accounts:
            return []
        state = state or self.queue.download_addition_state(self.library.active_account_id)
        if state is None:
            return []
        audio = self.queue.download_addition_audio(state[0])
        if audio is None:
            return []
        _, existing = state
        loaded = {book["asin"] for book in self.library.books}
        unique = {book["asin"]: book for book in self.downloadable_books(books, audio=audio)}
        return [book for asin, book in unique.items() if asin in loaded and asin not in existing]

    def review_add(self, books):
        account = self.library.active_account_id
        state = self.queue.download_addition_state(account)
        if state is None:
            self.set_status(tr("The current batch cannot accept more downloads from this account."))
            return
        eligible = self.download_queue_additions(books, state)
        if not eligible:
            self.set_status(tr("No new downloadable books are available to add."))
            return
        with wx.MessageDialog(self, tr("Add {0} books using the current batch’s destination and options?", len(eligible)),
                              tr("Add to Download Queue"), wx.YES_NO | wx.ICON_QUESTION) as dialog:
            if dialog.ShowModal() == wx.ID_YES:
                current = self.queue.download_addition_state(account)
                if account != self.library.active_account_id or current is None or current[0] != state[0] or (
                    self.download_queue_additions(eligible, current) != eligible
                ):
                    self.error(tr("The running batch changed or finished. Review the titles and try again."))
                    return
                self.enqueue_books(eligible, expected_batch=state[0])

    def enqueue_books(self, books, options=None, *, reveal=True, expected_batch=None, pdf_backfill=False, upgrade=False,
                      batch_choices=None):
        if not self.writable_library():
            return
        defaults = self.settings["download"]
        if options and options.get("repair"):
            defaults = {**DEFAULT_DOWNLOAD, "convert": defaults["convert"], "keepOriginal": defaults["keepOriginal"]}
        options = {**deepcopy(defaults), **(options or {})}
        account = options.pop("account_id", None) or self.library.active_account_id
        restart = options.pop("restart", False)
        if not account:
            self.error(tr("Connect an Audible account in Settings > Accounts before downloading."))
            return
        if expected_batch is None and not any(options[key] for key in CHECKED_DOWNLOAD_OUTPUTS):
            self.error(tr("Use a Download As command or choose what to save in Downloads settings."), tr("Choose What to Download"))
            return
        if pdf_backfill:
            eligible = [book for book in books if book.get("hasPDF") and self.library.is_signed_in(profile_id(book, account))]
        else:
            audio = self.queue.download_addition_audio(expected_batch) if expected_batch else options["downloadAudio"]
            if expected_batch is not None and audio is None:
                self.error(tr("The running batch changed or finished. Review the titles and try again."))
                return
            eligible = [book for book in self.downloadable_books(books, audio=audio)
                        if not upgrade or book.get("isDownloadable") is True]
        unique = {book_identity(book, account): book for book in eligible}
        use_matches = not (restart or upgrade or options.get("repair"))
        jobs = [{
            "kind": "Download", "title": book["title"], "book": book, "options": options,
            "account_id": owner, "restart": restart, "pdf_backfill": pdf_backfill,
            "matched_sources": [str(path) for path in self.matched_files(book) or self.match_paths(book)] if use_matches else [],
        } for (owner, _asin), book in unique.items()]
        if jobs:
            settings = self.queue_settings()
            if batch_choices is not None:
                settings.update(archive_root=batch_choices["destination"], folder_template=batch_choices["folder_template"],
                                conversion=deepcopy(batch_choices["conversion"]))
            if upgrade:
                settings.update(existing_files="new", api={**settings["api"], "quality": upgrade["quality"],
                                                           "format": upgrade.get("format", "preferAAX")},
                                conversion={**settings["conversion"], "move_aax_to_trash": False},
                                prefer_widevine=upgrade.get("preferWidevine", False))
            elif pdf_backfill:
                settings["existing_files"] = "reuse"
            if expected_batch is None and options["downloadAudio"] and options["convert"]:
                try:
                    validate_conversions(settings["conversion"], require_upload=settings["audiobookshelf"].get("auto_upload"))
                except ValueError as error:
                    self.error(str(error), tr("Check Conversion Settings"))
                    return
            count = self.guard(self.queue.submit, jobs, settings, add=expected_batch is not None,
                               expected_batch=expected_batch)
            if count:
                if reveal:
                    self.show_transfers()
                return count
        else:
            self.set_status(tr("No downloadable books are selected."))

    def queue_settings(self):
        excluded = {"edits", "collections", "reviewed_files", "profile_ids", "library_revision", "matches", "match_folders", "automatic_matches", "audible_accounts", "audible_account", "library_sort",
                    "library_tags", "saved_library_views", "download_presets", "default_download_preset", HIDDEN_BOOKS, IGNORED_BOOKS, SKIP_CONFIRMATIONS}
        return {key: value for key, value in self.settings.items() if key not in excluded}

    def enqueue_conversion(self, paths, options=None):
        if isinstance(paths, (str, Path)):
            paths = [paths]
        paths = [Path(source) for source in paths]
        associations = source_associations(self.data_dir, self.settings, paths) if paths else {}
        options = dict(options or {})
        destination = options.pop("destination", None)
        code = options.pop("activation_bytes", None)
        jobs = []
        for source in paths:
            job = dict(kind="Conversion", title=source.stem, source=str(source), options=options,
                       account_id=self.library.active_account_id)
            if association := associations.get(path_key(source)):
                job.update(book_file=association, account_id=association["account_id"])
            if destination:
                job["destination"] = str(destination)
            jobs.append(job)
        return self.submit_local_jobs(jobs, code)

    def enqueue_book_conversion(self, book, group, options):
        account = profile_id(book, self.library.active_account_id)
        if not account or not group.is_audio or group.is_incomplete or not group.is_available:
            raise ValueError(tr("Select an available audio copy to convert."))
        association = {"account_id": account, "asin": book["asin"], "complete": group.counts_as_backup}
        job = dict(kind="Conversion", title=book["title"], book=book, source=str(group.files[0]),
                   sources=list(map(str, group.files)), options=options, account_id=account, book_file=association)
        return self.submit_local_jobs([job], None)

    def enqueue_edit(self, path, data):
        data = dict(data)
        source = Path(path[0] if isinstance(path, (list, tuple)) else path)
        stat = source.stat()
        code = data.pop("activation_bytes", None)
        for key in SECRET_SETTINGS:
            data.pop(key, None)
        book = data.get("book")
        account = self.library.active_account_id
        if isinstance(book, dict):
            account = profile_id(book, account)
        job = dict(data, kind="Edit", title=data.get("title", source.stem), source=str(source),
                   revision=[stat.st_size, stat.st_mtime_ns], account_id=account)
        if account and isinstance(book, dict) and book.get("asin"):
            job["book_file"] = {"account_id": account, "asin": book["asin"], "complete": False}
        elif association := source_associations(self.data_dir, self.settings, [source]).get(path_key(source)):
            job.update(book_file=association, account_id=association["account_id"])
        return self.submit_local_jobs([job], code)

    def submit_local_jobs(self, jobs, activation_code):
        if not self.writable_library():
            return False
        if not jobs:
            return False
        reference = None
        try:
            if activation_code:
                reference = "activation-" + uuid4().hex
                self.library.client.save_session(reference, activation_code)
                for job in jobs:
                    job["activation_reference"] = reference
            count = self.queue.submit(jobs, self.queue_settings())
        except (AudibleError, OSError, ValueError, RuntimeError) as error:
            if reference:
                self.guard(self.library.client.remove_session, reference)
            self.error(str(error) or type(error).__name__)
            return False
        if count:
            self.show_transfers()
        return bool(count)

    def edit_metadata(self):
        from .maintenance_views import edit_metadata
        selection = self.library.selected_books()
        if len(selection) != 1 or self.library.all_accounts:
            raise ValueError(tr("Select one book in the active account."))
        edit_metadata(self, selection[0])

    def edit_selected(self):
        if self.converter.IsShown():
            self.converter.edit()
            return
        books = self.library.selected_books()
        if len(books) == 1 and profile_id(books[0], self.library.active_account_id) == self.library.active_account_id:
            self.media_views.edit(books[0])
        else:
            self.set_status(tr("Select one book to edit."))

    def queue_changed(self):
        if not self._refresh_pending and not self._closed:
            self._refresh_pending = True
            wx.CallAfter(self._refresh_queue)

    def _refresh_queue(self):
        self._refresh_pending = False
        if self._closed:
            return
        state = self.queue.snapshot()
        self.transfers.refresh(state)
        self.refresh_transfer_menu()
        if getattr(self, "converter", None) is not None:
            self.converter.refresh_actions()
        summary = tuple((job["id"], job["status"]) for job in state["current"]["jobs"]) if state["current"] else ()
        if summary != getattr(self, "_last_queue_summary", None):
            self._last_queue_summary = summary
            self._load_receipts()
            if getattr(self, "store", None) and not self.queue.active:
                self.guard(self._autosave_library)
            if state["current"] is not None:
                self.library.clear_finished_backups(state["current"])
            self.library.render()
        if self.queue.persistence_error:
            self.set_status(tr("The transfer queue could not be saved."))
        if self._restart_for_update and not self.queue.pending and not self._exit_pending:
            self.Close()

    def finish_book(self):
        if self._closed:
            return
        config = self.settings["notifications"].get("bookFinished", {})
        if config.get("delivery") == "soundOnly":
            self._feedback_sounds.append((config.get("sound", "softBell"), config.get("custom_sound", "")))
            if self._feedback_timer is None:
                self._play_next_feedback()

    def finish_batch(self, batch_id, events, _settings):
        if self._closed:
            return
        self._load_receipts()
        self.library.render()
        if getattr(self, "store", None):
            self.guard(self._autosave_library)
        state = self.queue.snapshot()
        batch = next((item for item in (state["current"], *state["history"]) if item and item["id"] == batch_id), None)
        if batch is None or not any(job["status"] in {"Completed", "Warning", "Failed"} for job in batch["jobs"]):
            return
        if batch.get("settings", {}).get("automated"):
            done = sum(job["status"] == "Completed" for job in batch["jobs"])
            self.set_status(tr("Automatic backup finished. {0} completed, {1} need attention.", done, len(batch['jobs']) - done))
        sounds = []
        for event, label in FEEDBACK_EVENTS.items():
            identifiers = events.get(event, ())
            if event != "queueFinished" and not identifiers:
                continue
            config = self.settings["notifications"].get(event, {})
            delivery = config.get("delivery", "off")
            if delivery in {"notificationOnly", "both"} and identifiers:
                jobs = [job for job in batch["jobs"] if job["id"] in identifiers]
                message = jobs[0]["title"] if len(jobs) == 1 else tr("{0} jobs. Open Downloads for details.", f'{len(identifiers):,}')
                self.notify(message, tr(label),
                            on_click=lambda b=batch_id, i=identifiers: self.open_notification(b, i))
            if delivery in {"soundOnly", "both"}:
                sounds.append((config.get("sound", "softBell"), config.get("custom_sound", self.settings.get("custom_sound", ""))))
        self._feedback_sounds.extend(sounds)
        if self._feedback_timer is None:
            self._play_next_feedback()

    def _play_next_feedback(self):
        self._feedback_timer = None
        if self._closed:
            return
        while self._feedback_sounds:
            if delay := self.play_sound(*self._feedback_sounds.popleft()):
                self._feedback_timer = wx.CallLater(delay + 30, self._play_next_feedback)
                return

    def open_notification(self, batch_id, identifiers):
        if self._closed:
            return
        self.transfers.active_batch = batch_id
        self.show_transfers()
        first = None
        for index, job in enumerate(self.transfers.rows):
            selected = job["id"] in identifiers
            self.transfers.list.Select(index, selected)
            if first is None and selected:
                first = index
        if first is not None:
            self.transfers.list.Focus(first)
            self.transfers.list.EnsureVisible(first)
            self.transfers.list.SetFocus()
        self.show_main_window()

    def show_main_window(self):
        if self.IsIconized():
            self.Iconize(False)
        self.Show()
        self.Raise()

    def sounds(self):
        return {
            "softBell": "Soft Bell", "wind": "Airy Sweep", "brightPing": "Bright Ping",
            "fallingNotes": "Falling Notes", "gentlePulse": "Gentle Pulse", "marimba": "Marimba",
            "risingNotes": "Rising Notes", "twoTone": "Two Tone", "warmChord": "Warm Chord", "woodTap": "Wood Tap",
        }

    def play_sound(self, key, custom=""):
        sound_path = self.resource_dir / "Sounds" / f"Completion-{key if key != 'wind' else 'airySweep'}.wav"
        if not sound_path.exists() and (LINUX or sys.platform == "darwin"):
            sound_path = ROOT.parent / "DownAudible" / "Resources" / sound_path.name
        if key == "custom" and custom:
            sound_path = Path(custom)
        if key == "system":
            wx.Bell()
            return 600
        length = duration_ms(sound_path)
        if length and wx.adv.Sound.PlaySound(str(sound_path), wx.adv.SOUND_ASYNC):
            return length
        return 0

    def notify(self, message, title="DownAudible", on_click=None):
        if self.test_mode:
            self.set_status(message)
            return
        notice = wx.adv.NotificationMessage(title, message, parent=self)
        token = id(notice)

        def release(_event, *, clicked=False):
            retained = self._notifications.pop(token, None)
            if clicked and retained is not None and on_click and not self._closed:
                on_click()

        notice.Bind(NOTIFICATION_CLICK, lambda event: release(event, clicked=True))
        notice.Bind(NOTIFICATION_DISMISSED, release)
        self._notifications[token] = notice
        if notice.Show():
            self.set_status(message)
        else:
            self._notifications.pop(token, None)
            self.set_status(tr("Could not show the notification. Check your notification settings."))

    def open_notification_settings(self):
        if os.name == "nt":
            os.startfile("ms-settings:notifications")
        else:
            self.set_status(tr("Windows notification settings are available in Windows."))

    def show_help(self, chapter=None):
        if self._help_root is None:
            bundled = self.resource_dir / "Help"
            if (bundled / "README.html").is_file():
                self._help_root = bundled
            else:
                source = self.resource_dir / "Manual"
                if not source.is_dir():
                    source = ROOT / "Manual"
                self._help_root = build_help(source, self.data_dir / "Help", linux=LINUX).parent
        path = self._help_root / "README.html"
        if chapter is not None:
            matches = (list(self._help_root.glob(f"help-{chapter:02d}-*.html")) if isinstance(chapter, int)
                       else list(self._help_root.glob(f"*{chapter}*.html")))
            if matches:
                path = matches[0]
        wx.LaunchDefaultBrowser(path.resolve().as_uri())

    def open_file(self, path):
        if os.name == "nt":
            os.startfile(Path(path))
        else:
            wx.LaunchDefaultApplication(str(path))

    def show_file(self, path):
        if os.name == "nt":
            subprocess.Popen(["explorer.exe", f"/select,{Path(path)}"])
        elif LINUX:
            self.open_file(Path(path).absolute().parent)
        else:
            subprocess.Popen(["open", "-R", str(path)])

    def _update_dialog(self, title, text, confirm, decline):
        dialog = wx.Dialog(self, title=title)
        layout = wx.BoxSizer(wx.VERTICAL)
        message = wx.StaticText(dialog, label=text)
        message.Wrap(dialog.FromDIP(360))
        layout.Add(message, 0, wx.ALL, 16)
        accept = wx.Button(dialog, wx.ID_OK, confirm)
        reject = wx.Button(dialog, wx.ID_NO, decline)
        reject.Bind(wx.EVT_BUTTON, lambda event: dialog.EndModal(wx.ID_NO))
        buttons = wx.StdDialogButtonSizer()
        buttons.AddButton(reject)
        buttons.AddButton(accept)
        buttons.Realize()
        reject.SetDefault()
        reject.SetFocus()
        layout.Add(buttons, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, 16)
        dialog.SetSizerAndFit(layout)
        dialog.CentreOnParent()
        return dialog

    def update_choice_dialog(self):
        return self._update_dialog(tr("Check for Updates Automatically"), tr("Allow DownAudible to check for updates automatically?"),
                                   tr("Check Automatically"), tr("Don’t Check"))

    def start_update_checks(self):
        if self._closed or not self.settings["setup_complete"]:
            return
        if not self.settings["update_choice_made"]:
            with self.update_choice_dialog() as dialog:
                answer = dialog.ShowModal()
            if answer not in {wx.ID_OK, wx.ID_NO}:
                return
            self.settings.update(update_choice_made=True, check_updates=answer == wx.ID_OK)
            try:
                self.save_settings()
            except OSError as error:
                self.settings.update(update_choice_made=False, check_updates=False)
                self.error(str(error), tr("Update Settings Could Not Be Saved"))
                return
        if self.settings["check_updates"]:
            self.check_updates(quiet=True)

    def check_updates(self, quiet=False):
        if LINUX:
            if not quiet:
                wx.LaunchDefaultBrowser(PROJECT + "/releases")
            return
        if self.demo:
            self.set_status(tr("The demo session uses sample data and does not contact GitHub."))
            return
        if self._update_checking:
            self.set_status(tr("DownAudible is checking for updates…"))
            return
        self._update_checking = True
        if not quiet:
            self.set_status(tr("Checking for updates…"))

        def check():
            try:
                update = check_update(VERSION, running_windows_architecture())
                wx.CallAfter(self._update_result, update, quiet)
            except UpdateError as error:
                wx.CallAfter(self._update_error, str(error), quiet)

        Thread(target=check, daemon=True, name=tr("Update check")).start()

    def update_publisher(self):
        if os.name != "nt" or self.demo or not (self.resource_dir.parent / "Uninstall.exe").is_file():
            return ""
        try:
            return (self.resource_dir / "UpdatePublisher.txt").read_text(encoding="utf-8").strip()
        except OSError:
            return ""

    def _update_error(self, message, quiet):
        self._update_checking = False
        if not self._closed and not quiet:
            self.error(message, tr("DownAudible Update"))

    def _update_result(self, update, quiet):
        self._update_checking = False
        if self._closed:
            return
        if update is None:
            if not quiet:
                self.notify(tr("No newer Windows installer was found."), tr("DownAudible Update"))
            return
        publisher = self.update_publisher()
        if quiet and publisher and self.settings["check_updates"] and self.settings["install_updates"]:
            self._download_update(update, publisher, restart=False)
        else:
            self._offer_update(update, publisher)

    def update_available_dialog(self, version, can_install):
        message = tr("DownAudible {0} is available for Windows.", version)
        if can_install:
            message += tr(" DownAudible will finish any active transfers before installing the update and reopening.")
            action = tr("Download and Install")
        else:
            message += tr(" Open the release page to get the new version.")
            action = tr("Open Release Page")
        return self._update_dialog(tr("DownAudible Update"), message, action, tr("Later"))

    def _offer_update(self, update, publisher):
        with self.update_available_dialog(update.version, bool(publisher)) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
        if publisher:
            self._download_update(update, publisher, restart=True)
        else:
            wx.LaunchDefaultBrowser(update.release_url)

    def _download_update(self, update, publisher, *, restart):
        installer = self._staged_update
        if self._staged_release == update and installer and installer.is_file():
            if restart:
                self._update_staged(update, installer, restart)
            return
        self._staged_update = None
        self._staged_release = None
        self._restart_for_update = False
        self._update_checking = True
        if restart:
            self.set_status(tr("Downloading DownAudible {0}…", update.version))

        def stage():
            try:
                installer = download_verified(update, self.data_dir / "Updates", expected_publisher=publisher)
                wx.CallAfter(self._update_staged, update, installer, restart)
            except UpdateError as error:
                wx.CallAfter(self._update_error, str(error), not restart)

        Thread(target=stage, daemon=True, name=tr("Update download")).start()

    def _update_staged(self, update, installer, restart):
        self._update_checking = False
        if self._closed:
            return
        self._staged_update = installer
        self._staged_release = update
        if restart:
            self._restart_for_update = True
            if self.queue.pending:
                self.set_status(tr("The update will install after the current transfers finish."))
            else:
                self.Close()
        elif self.settings["check_updates"] and self.settings["install_updates"]:
            self.notify(tr("DownAudible {0} is ready to install when you exit.", update.version), tr("DownAudible Update"))

    def install_on_exit(self, *, restart):
        automatic = self.settings["check_updates"] and self.settings["install_updates"]
        if not self._staged_update or not (automatic or restart):
            return True
        launcher = os.environ.get("DOWNAUDIBLE_LAUNCHER_PID", "")
        if not launcher.isdecimal():
            self.error(tr("DownAudible could not locate the installed app’s launcher."), tr("DownAudible Update"))
            return False
        try:
            self.queue.save()
        except OSError as error:
            self.error(tr("DownAudible could not save its transfer queue before updating.\n\n{0}", error),
                       tr("DownAudible Update"))
            return False
        try:
            schedule_verified_install(self._staged_update, self.resource_dir.parent, expected_publisher=self.update_publisher(),
                                      launcher_pid=int(launcher), restart=restart)
        except UpdateError as error:
            self.error(str(error), tr("DownAudible Update"))
            return False
        return True

    def on_close(self, event):
        active = self.queue.active
        can_veto = event.CanVeto()
        if can_veto and getattr(self, "_maintenance", False):
            event.Veto()
            return
        if (can_veto and getattr(self, "background", None) and self.background.tray and not self._full_exit
                and self.settings["background"]["tray"] and not self.next_library and not self._restart_for_update
                and not self._exit_pending):
            event.Veto()
            self.Hide()
            return
        if self._exit_pending and can_veto:
            event.Veto()
            return
        if self.queue.pending and can_veto and not self.test_mode:
            with wx.MessageDialog(self, tr("A batch has unfinished work. Save your progress and exit DownAudible?"),
                                  tr("Exit DownAudible"), wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION) as dialog:
                dialog.SetYesNoLabels(tr("Exit and Save Progress"), tr("Keep DownAudible Open"))
                if dialog.ShowModal() != wx.ID_YES:
                    event.Veto()
                    return
            event.Veto()
            save = True
            while True:
                try:
                    self.queue.prepare_close(save=save)
                    break
                except OSError as error:
                    choice = self._quit_save_choice(error)
                    if choice == wx.ID_CANCEL:
                        return
                    save = choice == wx.ID_YES
            self._exit_pending = True
            self.set_status(tr("Stopping transfers and saving progress…") if save else tr("Stopping transfers…"))
            wx.CallLater(100, self._finish_transfer_close, save)
            return
        if self.library.save_columns():
            self.guard(self.save_settings)
        if can_veto and not active and not self._exit_without_saving:
            restart = self._restart_for_update
            self._restart_for_update = False
            if not self.install_on_exit(restart=restart) and restart:
                self.queue.reopen()
                event.Veto()
                return
        if getattr(self, "store", None):
            try:
                self.save_library()
            except (OSError, ValueError) as exc:
                self.error(str(exc), tr("Could Not Save Library"))
        self._closed = True
        if getattr(self, "background", None):
            self.background.close()
        self.library.close_catalogue()
        self.watcher.Stop()
        self.update_timer.Stop()
        if hasattr(self, "open_window_timer"):
            self.open_window_timer.Stop()
        if hasattr(self, "audiobookshelf"):
            self.audiobookshelf.close()
        if self.queue.pending:
            self.queue.cancel(closing=True)
        self.queue.close()
        event.Skip()

    def _quit_save_choice(self, error):
        with wx.MessageDialog(self, tr("DownAudible could not save the transfer queue.\n\n{0}", error),
                              tr("Could Not Save Progress"), wx.YES_NO | wx.CANCEL | wx.CANCEL_DEFAULT | wx.ICON_WARNING) as dialog:
            dialog.SetYesNoCancelLabels(tr("Try Saving Again"), tr("Exit Without Saving"), tr("Keep DownAudible Open"))
            return dialog.ShowModal()

    def _finish_transfer_close(self, save):
        if self._closed:
            return
        if self.queue.active:
            wx.CallLater(100, self._finish_transfer_close, save)
            return
        while save:
            try:
                self.queue.save()
                break
            except OSError as error:
                choice = self._quit_save_choice(error)
                if choice == wx.ID_CANCEL:
                    self.queue.reopen()
                    self._exit_pending = False
                    self.set_status(tr("DownAudible is still open. Retry interrupted transfers from Downloads."))
                    return
                save = choice == wx.ID_YES
        self._exit_pending = False
        self._exit_without_saving = not save
        self.Close()


def main(args, data, demo):
    data.mkdir(parents=True, exist_ok=True)
    logging.basicConfig(filename=data / "Application.log", level=logging.INFO,
                        format="%(asctime)s %(levelname)s %(message)s", encoding="utf-8")
    app = wx.App(False)
    app.SetAppName("DownAudible")
    app.SetVendorName("Ashley Cox")
    profile_key = stable_id(os.path.normcase(str(data.resolve())))[:32]
    from .background import LinuxOpenWindowSignal, OpenWindowSignal
    if LINUX:
        signal = LinuxOpenWindowSignal(profile_key)
        already_open = not signal.claim()
    else:
        signal = OpenWindowSignal(profile_key) if os.name == "nt" else None
        profile_lock = wx.SingleInstanceChecker(f"DownAudible-{profile_key}", str(data))
        already_open = profile_lock.IsAnotherRunning()
    if already_open:
        message = tr("DownAudible is already open for this profile.")
        signalled = False
        if signal:
            try:
                if not args.capture_help and not args.smoke_test:
                    signalled = signal.request()
            finally:
                signal.close()
        if signalled:
            return
        if args.capture_help or args.smoke_test:
            raise RuntimeError(message)
        wx.MessageBox(message, "DownAudible", wx.OK | wx.ICON_INFORMATION)
        return
    if os.name == "nt" and not demo:
        wx.adv.NotificationMessage.MSWUseToasts("DownAudible.lnk", "AshleyCox.DownAudible")
    try:
        requested = None
        while True:
            store = None if demo else open_library(data, requested)
            if not demo and store is None:
                return
            try:
                frame = MainFrame(store.data if store else data, default_resources(), demo=demo, store=store,
                                  test_mode=args.capture_help is not None or args.smoke_test is not None)
                app.SetTopWindow(frame)
                if signal:
                    signal.listen(frame)
                if (demo or not frame.settings["setup_complete"] or not frame.settings["background"]["hidden"]
                        or not frame.background.tray or (LINUX and not args.login)):
                    frame.Show()
                if args.capture_help or args.smoke_test:
                    from .capture import run_capture, run_smoke
                    if args.capture_help:
                        wx.CallLater(750, run_capture, frame, args.capture_help, args.smoke_test)
                    else:
                        wx.CallLater(750, run_smoke, frame, args.smoke_test)
                elif not frame.settings["setup_complete"] and not demo:
                    wx.CallAfter(frame.setup)
                app.MainLoop()
                requested = frame.next_library
                if requested is None:
                    break
            finally:
                if store:
                    store.close()
    except Exception:
        LOG.exception(tr("DownAudible could not start"))
        raise
    finally:
        if signal:
            signal.close()
