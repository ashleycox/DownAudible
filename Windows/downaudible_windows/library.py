"""Windows Audible library and native library controls."""

from __future__ import annotations

import csv
import io
import json
from pathlib import Path

import wx

from .localization import tr
from .desktop import FILE_MANAGER
from .audible import MARKETPLACES, AudibleClient, AudibleError, demo_books, write_atomic
from .audible_dialogs import (
    NO_ACCOUNTS,
    AccountsDialog,
    ImportAccountDialog,
    SignInDialog,
    accessible_name,
    button,
    show_error,
)
from .cue import supports_cue
from .dialog_layout import place_window
from .library_browsing import (
    book_fields, browse_books, display_cell, filter_candidates, filter_value, label, matching_suggestions,
)
from .library_catalog import (
    ACCESS,
    HIDDEN_BOOKS,
    IGNORED_BOOKS,
    PROGRESS,
    SKIP_CONFIRMATIONS,
    Catalogue,
    book_has_rule,
    book_identity,
    parse_tags,
    profile_id,
    refresh_label,
    tagged_book,
)
from .library_management import PendingBackupsDialog, book_rule_action, confirm_book_rule
from .report_list import report_list
from .settings_views import save_settings_changes, wrap_text
from .spreadsheet import workbook_data
from .state import DEFAULT_DOWNLOAD
from .workspace_layout import WorkspacePanel
from .account_catalogues import AccountCatalogues

FILTER_FIELDS = {
    "Title": "title", "Author": "authors", "Series": "series", "Narrator": "narrators",
    "Genre": "genres", "Language": "language", "Release Year": "releaseYear", "Download Status": "status",
    "Tag": "tags", "Access": "access", "Listening Progress": "listeningProgress",
    "Visibility": "visibility",
}
HIDDEN_TITLES = "Hidden Titles"
IGNORED_TITLES = "Ignored Titles"
TITLE_FILTER_RULES = {HIDDEN_TITLES: HIDDEN_BOOKS, IGNORED_TITLES: IGNORED_BOOKS}
STATUS_ORDER = ("Not downloaded", "Incomplete", "Files missing", "Downloaded", "Matched", "Unavailable")
STATUS_GROUPS = {
    "All Audiobooks": tr("Compare saved audio with the titles Audible offers for download."),
    "To Download": tr("These titles are available from Audible and still need a local copy."),
    "Downloaded": tr("At least one complete audio copy is saved in your archive."),
    "Matched": tr("Audio is available from a file or folder you linked to the Library."),
    "Unavailable": tr("These titles need a local copy and Audible marks them as unavailable to download."),
    "Ignored": tr("These titles are excluded from new audio downloads."),
}
AVAILABILITY = {"podcastSeries": tr("Podcast series"), "offlineRestricted": tr("Offline restricted"), "unpublished": tr("Unpublished")}
COLUMNS = (
    (tr("Title"), "title", 240), (tr("Author"), "authors", 132), (tr("Narrator"), "narrators", 133),
    (tr("Download Status"), "status", 133),
    (tr("Series"), "series", 130), (tr("Purchase Date"), "purchaseDate", 115), (tr("Release Year"), "releaseYear", 92),
    (tr("Length"), "durationSeconds", 85),
    (tr("Account"), "accountName", 145),
)
LEGACY_COLUMN_FIELDS = ("title", "authors", "narrators", "series", "purchaseDate", "releaseYear", "durationSeconds", "status")
EXPORT_COLUMNS = (
    ("ASIN", "asin"), ("Title", "title"), ("Subtitle", "subtitle"), ("Authors", "authors"),
    ("Narrators", "narrators"), ("Series", "series"), ("Series Number", "seriesSequence"),
    ("Publisher", "publisher"), ("Language", "language"), ("Genres", "genres"),
    ("Release Date", "releaseDate"), ("Date Added", "dateAdded"), ("Duration (Seconds)", "durationSeconds"),
    ("Rating", "rating"), ("Rating Count", "ratingCount"), ("Finished", "isFinished"),
    ("Percent Complete", "percentComplete"), ("Cover", "coverURL"), ("Description", "description"),
)
LIBRARY_ONLY_COLUMNS = (("Purchased", "purchaseDate"), ("PDF Available", "hasPDF"), ("Download Available", "isDownloadable"),
                        ("Account", "accountName"), ("Marketplace", "marketplace"), ("Audible Plus", "isAudiblePlus"), ("Tags", "tags"))
EXPORT_FORMATS = ((".json", tr("JSON files")), (".csv", tr("CSV files")), (".tsv", tr("TSV files")),
                  (".xlsx", tr("Excel workbooks")))


def export_data(books, extension, *, wishlist=False):
    if extension == ".json":
        titles = [{key: value for key, value in book.items() if value is not None and not key.startswith("_")} for book in books]
        return (json.dumps(titles, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode("utf-8")
    columns = EXPORT_COLUMNS if wishlist else EXPORT_COLUMNS + LIBRARY_ONLY_COLUMNS
    headers = [title for title, _ in columns]
    if extension == ".xlsx":
        rows = ((_spreadsheet_value(book.get(key)) for _, key in columns) for book in books)
        return workbook_data(headers, rows, title="Wish List" if wishlist else "Library")
    if extension not in {".csv", ".tsv"}:
        raise ValueError(extension)
    output = io.StringIO(newline="")
    writer = csv.writer(output, delimiter="," if extension == ".csv" else "\t")
    writer.writerow(headers)
    writer.writerows([label(book.get(key)) for _, key in columns] for book in books)
    return output.getvalue().encode("utf-8")


def _spreadsheet_value(value):
    return value if value is None or isinstance(value, (str, int, float, bool)) else label(value)


def export_dialog(parent, books, *, wishlist=False, title=None, extension=None):
    formats = [(suffix, label) for suffix, label in EXPORT_FORMATS if extension is None or extension == suffix]
    if not formats:
        raise ValueError(tr("Choose JSON, CSV, TSV, or Excel for export."))
    choices = [suffix for suffix, _label in formats]
    filenames = "|".join(f"{label} (*{suffix})|*{suffix}" for suffix, label in formats)
    name = (tr("DownAudible Wish List") if wishlist else tr("DownAudible Library")) + (extension or "")
    with wx.FileDialog(parent, title or tr("Export Library"), defaultFile=name, wildcard=filenames,
                       style=wx.FD_SAVE | wx.FD_OVERWRITE_PROMPT) as dialog:
        if dialog.ShowModal() != wx.ID_OK:
            return
        path = Path(dialog.GetPath())
        if path.suffix.lower() not in choices:
            path = path.with_suffix(choices[dialog.GetFilterIndex()])
        try:
            write_atomic(path, export_data(books, path.suffix.lower(), wishlist=wishlist))
        except OSError:
            show_error(parent, AudibleError("fileAccess"))
        except ValueError as error:
            wx.MessageBox(str(error), tr("Could Not Export"), wx.OK | wx.ICON_ERROR, parent)


def selected_rows(control):
    index = control.GetFirstSelected()
    while index != wx.NOT_FOUND:
        yield index
        index = control.GetNextSelected(index)


class BookList(wx.ListCtrl):
    def __init__(self, parent, *, name=tr("Audiobooks"), columns=COLUMNS, select_all_action=None):
        super().__init__(parent, style=wx.LC_REPORT | wx.LC_HRULES | wx.BORDER_SUNKEN, name=name)
        if wx.Platform == "__WXMSW__":
            self.SetLabel(name)
        self.columns = columns
        self.rows = []
        self._cells = []
        self.select_all_action = select_all_action or self.select_all
        self.Bind(wx.EVT_CHAR_HOOK, self.on_key)
        for index, (title, field, width) in enumerate(columns):
            minimum = self.GetTextExtent(title).width + self.FromDIP(24)
            if field == "status":
                minimum = max(minimum, *(self.GetTextExtent(text).width + self.FromDIP(14)
                                         for text in (tr("Files missing"), tr("Not downloaded"), tr("Downloaded"))))
            self.InsertColumn(index, title, width=max(self.FromDIP(width), minimum))

    def set_books(self, books, status_for):
        rows = list(books)
        keys = [book_identity(book) for book in rows]
        cells = [tuple(display_cell(book, field, status_for) for _, field, _ in self.columns) for book in rows]
        if keys == [book_identity(book) for book in self.rows]:
            self.rows = rows
            for index, (previous, current) in enumerate(zip(self._cells, cells, strict=True)):
                if previous != current:
                    for column, (before, after) in enumerate(zip(previous, current, strict=True)):
                        if before != after:
                            self.SetItem(index, column, after)
            self._cells = cells
            return
        selected = {book_identity(book) for book in self.selected_books()}
        original = self.GetFocusedItem()
        focused = book_identity(self.rows[original]) if 0 <= original < len(self.rows) else None
        self.Freeze()
        try:
            self.DeleteAllItems()
            self.rows, self._cells = rows, cells
            for index, (key, texts) in enumerate(zip(keys, cells, strict=True)):
                self.InsertItem(index, texts[0])
                for column, value in enumerate(texts[1:], start=1):
                    self.SetItem(index, column, value)
                if key in selected:
                    self.Select(index)
                if key == focused:
                    self.Focus(index)
        finally:
            self.Thaw()

    def selected_books(self):
        return [self.rows[index] for index in selected_rows(self) if index < len(self.rows)]

    def focus_result(self, _event=None):
        if not self.GetItemCount():
            return
        index = self.GetFocusedItem()
        if index == wx.NOT_FOUND:
            index = max(self.GetFirstSelected(), 0)
        self.SetFocus()
        self.Focus(index)
        if self.GetSelectedItemCount() == 0:
            self.Select(index)
        self.EnsureVisible(index)

    def on_key(self, event):
        if event.GetModifiers() == wx.MOD_CMD and event.GetKeyCode() == ord("A"):
            self.select_all_action()
        else:
            event.Skip()

    def select_all(self):
        self.Freeze()
        try:
            for index in range(self.GetItemCount()):
                self.Select(index)
        finally:
            self.Thaw()


class LibraryFilterDialog(wx.Dialog):
    def __init__(self, parent, field, caption, current="", values=()):
        super().__init__(parent, title=tr("Filter by {0}", caption))
        self.field = field
        self.candidates = filter_candidates(values)
        self.value = None
        box = wx.BoxSizer(wx.VERTICAL)
        prompt = f"{caption} (1–9999)" if field == "releaseYear" else f"{caption} contains"
        box.Add(wx.StaticText(self, label=prompt), 0, wx.LEFT | wx.RIGHT | wx.TOP, self.FromDIP(12))
        self.condition = wx.TextCtrl(self, value=current, name=caption, style=wx.TE_PROCESS_ENTER)
        accessible_name(self.condition, prompt)
        box.Add(self.condition, 0, wx.EXPAND | wx.ALL, self.FromDIP(12))
        suggested = wx.BoxSizer(wx.VERTICAL)
        suggested.Add(wx.StaticText(self, label=tr("Suggestions")), 0, wx.BOTTOM, self.FromDIP(6))
        self.suggestions = wx.ListBox(self, style=wx.LB_SINGLE, size=self.FromDIP((-1, 112)))
        accessible_name(self.suggestions, tr("Filter suggestions"))
        suggested.Add(self.suggestions, 0, wx.EXPAND)
        self.suggestion_group = box.Add(suggested, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, self.FromDIP(12))
        box.AddStretchSpacer()
        if current:
            box.Add(button(self, tr("Remove Filter"), lambda: self.finish("")), 0, wx.LEFT | wx.RIGHT | wx.BOTTOM, self.FromDIP(12))
        buttons = self.CreateSeparatedButtonSizer(wx.OK | wx.CANCEL)
        self.apply_button = self.FindWindowById(wx.ID_OK)
        self.apply_button.SetLabel(tr("Apply Filter"))
        self.apply_button.SetDefault()
        box.Add(buttons, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, self.FromDIP(12))
        self.SetSizer(box)
        minimum = box.CalcMin()
        self.SetClientSize((max(self.FromDIP(430), minimum.width), max(self.FromDIP(270), minimum.height)))
        self.condition.Bind(wx.EVT_TEXT, self.render_suggestions)
        self.condition.Bind(wx.EVT_CHAR_HOOK, self.text_keys)
        self.condition.Bind(wx.EVT_TEXT_ENTER, lambda event: self.apply())
        self.suggestions.Bind(wx.EVT_LISTBOX_DCLICK, lambda event: self.apply_suggestion())
        self.suggestions.Bind(wx.EVT_CHAR_HOOK, self.suggestion_keys)
        self.Bind(wx.EVT_BUTTON, lambda event: self.apply(), id=wx.ID_OK)
        self.render_suggestions()
        self.condition.SetFocus()

    def render_suggestions(self, _event=None):
        text = self.condition.GetValue()
        matches = matching_suggestions(self.candidates, text)
        self.suggestions.Set(matches)
        self.suggestion_group.Show(bool(matches))
        try:
            value = filter_value(self.field, text)
        except ValueError:
            value = ""
        self.apply_button.Enable(bool(value))
        self.Layout()

    def text_keys(self, event):
        key = event.GetKeyCode()
        if not event.HasModifiers() and key in {wx.WXK_UP, wx.WXK_DOWN} and self.suggestions.GetCount():
            self.suggestions.SetSelection(0 if key == wx.WXK_DOWN else self.suggestions.GetCount() - 1)
            self.suggestions.SetFocus()
        else:
            event.Skip()

    def suggestion_keys(self, event):
        if not event.HasModifiers() and event.GetKeyCode() in {wx.WXK_RETURN, wx.WXK_NUMPAD_ENTER}:
            self.apply_suggestion()
        else:
            event.Skip()

    def apply_suggestion(self):
        if selection := self.suggestions.GetStringSelection():
            self.finish(filter_value(self.field, selection))

    def apply(self):
        if self.suggestions.GetSelection() != wx.NOT_FOUND:
            self.apply_suggestion()
        elif self.apply_button.IsEnabled():
            self.finish(filter_value(self.field, self.condition.GetValue()))

    def finish(self, value):
        self.value = value
        self.EndModal(wx.ID_OK)


class LibraryPanel(AccountCatalogues, WorkspacePanel):
    def __init__(self, parent, frame):
        super().__init__(parent, name=tr("Library"))
        self.frame = frame
        self.client = AudibleClient(frame.resource_dir, frame.data_dir, demo=frame.demo)
        self.catalogue = Catalogue(frame.data_dir / "Library Snapshots")
        self.all_accounts = False
        self.books = []
        self.filters = {}
        self.sort_field = "title"
        self.sort_reverse = False
        self._refresh_request = None
        self._windows = {}
        self._rendering = False
        self._missing_count = 0
        self._unfiltered_count = 0
        self._fetch_message = ""
        self._fetch_error = False
        self._status_message = ""
        if frame.demo and not self.accounts:
            frame.settings["audible_accounts"] = [
                {"id": "demo-account", "name": "Demo Account", "marketplace": "uk"},
                {"id": "demo-account-2", "name": tr("Demo Account 2"), "marketplace": "us"},
            ]
            frame.settings["audible_account"] = "demo-account"
        self.signed_in = self.is_signed_in(self.active_account_id)
        self.restore_sort()

        top = wx.BoxSizer(wx.VERTICAL)
        gap = self.FromDIP(8)
        row_gap = self.FromDIP(4)
        toolbar_flags = wx.ALIGN_CENTER_VERTICAL | wx.RIGHT | wx.BOTTOM
        row = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        self.account = wx.Choice(self, name=tr("Active Audible account"))
        self.account.Bind(wx.EVT_CHOICE, self.account_changed)
        row.Add(self.account, 0, toolbar_flags, row_gap)
        row.Add(button(self, tr("Accounts…"), self.manage_accounts), 0, toolbar_flags, row_gap)
        self.refresh_button = button(self, tr("Refresh Library"), self.refresh)
        row.Add(self.refresh_button, 0, toolbar_flags, row_gap)
        self.search = wx.SearchCtrl(self, name=tr("Find in Library"), style=wx.TE_PROCESS_ENTER)
        accessible_name(self.search, tr("Find in Library"))
        self.search.ShowCancelButton(True)
        self.search.SetDescriptiveText(tr("Find in Library"))
        self.search.Bind(wx.EVT_TEXT, lambda event: self.render())
        self.search.Bind(wx.EVT_SEARCHCTRL_CANCEL_BTN, lambda event: self.search.Clear())
        self.search.Bind(wx.EVT_TEXT_ENTER, self.focus_results)
        self.account.SetToolTip(tr("Browse one saved Audible account or all accounts together."))
        self.refresh_button.SetToolTip(tr("Load the latest titles in the current library view."))
        self.search.SetToolTip(tr("Search titles, authors, narrators, series, and ASINs."))
        row.Add(self.search, 1, wx.ALIGN_CENTER_VERTICAL | wx.BOTTOM, row_gap)
        top.Add(row, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.TOP, gap)
        actions = wx.WrapSizer(wx.HORIZONTAL, wx.REMOVE_LEADING_SPACES)
        self.download_button = button(self, tr("Download Selected…"), self.download_selection)
        self.missing_button = button(self, tr("Download Missing…"), self.download_missing)
        self.sort_button = button(self, tr("Sort Library"), self.show_sort)
        self.filter_button = button(self, tr("Filter Library"), self.show_filter)
        self.actions_button = button(self, tr("Library Actions"), self.show_actions)
        self.download_button.SetToolTip(tr("Review what to save for the selected audiobooks."))
        self.missing_button.SetToolTip(tr("Check for audiobooks without a complete saved or matched copy."))
        self.sort_button.SetToolTip(tr("Choose how the audiobooks are ordered."))
        self.filter_button.SetToolTip(tr("Narrow the library by metadata, tags, access, progress, download status, or visibility."))
        self.actions_button.SetToolTip(tr("Open library status, matching, export, and other library commands."))
        for control in (self.download_button, self.missing_button, self.sort_button, self.filter_button, self.actions_button):
            actions.Add(control, 0, toolbar_flags, row_gap)
        top.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT, gap)
        filter_row = wx.BoxSizer(wx.HORIZONTAL)
        self.filter_summary = wx.StaticText(self, style=wx.ST_NO_AUTORESIZE | wx.ST_ELLIPSIZE_END)
        filter_row.Add(self.filter_summary, 1, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT, gap)
        self.title_filter_buttons = {}
        for scope, caption, help_text in (
            (HIDDEN_TITLES, tr("Unhide"), tr("Show the selected titles in the Library again.")),
            (IGNORED_TITLES, tr("Include"), tr("Include the selected titles in future audio downloads.")),
        ):
            control = button(self, caption, lambda scope=scope: self.frame.guard(self.restore_filtered_titles, scope))
            control.SetToolTip(help_text)
            filter_row.Add(control, 0, wx.ALIGN_CENTER_VERTICAL | wx.RIGHT, row_gap)
            self.title_filter_buttons[scope] = control
        self.clear_filter_button = button(self, tr("Clear Filters"), self.clear_filters)
        filter_row.Add(self.clear_filter_button)
        self.filter_row = top.Add(filter_row, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, gap)
        self.filter_row.Show(False)
        self.sign_in_panel = wx.Panel(self, name=tr("Connect Audible account"))
        welcome = wx.BoxSizer(wx.VERTICAL)
        heading = wx.StaticText(self.sign_in_panel, label=tr("Your Audible Library"))
        heading.SetFont(heading.GetFont().Scale(1.25).Bold())
        welcome.AddStretchSpacer()
        welcome.Add(heading, 0, wx.ALIGN_CENTER | wx.BOTTOM, gap)
        self.sign_in_message = tr("Sign in to see your audiobooks and choose what to download.")
        self.sign_in_note = wx.StaticText(self.sign_in_panel, label=self.sign_in_message, style=wx.ALIGN_CENTER)
        welcome.Add(self.sign_in_note, 0, wx.EXPAND | wx.BOTTOM, self.FromDIP(16))
        self.connect_button = button(self.sign_in_panel, tr("Sign In…"), self.reconnect)
        welcome.Add(self.connect_button, 0, wx.ALIGN_CENTER | wx.BOTTOM, self.FromDIP(6))
        welcome.Add(button(self.sign_in_panel, tr("Import Account…"), self.import_account), 0, wx.ALIGN_CENTER)
        welcome.AddStretchSpacer()
        self.sign_in_panel.SetSizer(welcome)
        top.Add(self.sign_in_panel, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, gap)
        self.load_error_panel = wx.Panel(self)
        load_error = wx.BoxSizer(wx.VERTICAL)
        heading = wx.StaticText(self.load_error_panel, label=tr("Could Not Load Library"))
        heading.SetFont(heading.GetFont().Bold())
        self.load_error = wx.StaticText(self.load_error_panel)
        self.retry_button = button(self.load_error_panel, tr("Retry"), self.refresh)
        self.retry_button.SetToolTip(tr("Try to load the active Audible account’s library again."))
        load_error.AddStretchSpacer()
        for control in (heading, self.load_error, self.retry_button):
            load_error.Add(control, 0, wx.ALIGN_CENTER | wx.ALL, self.FromDIP(8))
        load_error.AddStretchSpacer()
        self.load_error_panel.SetSizer(load_error)
        top.Add(self.load_error_panel, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, gap)
        self.list = BookList(self, name=tr("Audible Library"), select_all_action=self.select_all)
        self.list.SetMinSize(self.FromDIP((100, 100)))
        self.list.Bind(wx.EVT_LIST_COL_CLICK, self.column_clicked)
        self.list.Bind(wx.EVT_LIST_ITEM_SELECTED, lambda event: self.update_status())
        self.list.Bind(wx.EVT_LIST_ITEM_DESELECTED, lambda event: self.update_status())
        self.list.Bind(wx.EVT_LIST_ITEM_ACTIVATED, self.activate_result)
        self.list.Bind(wx.EVT_CONTEXT_MENU, self.context_menu)
        if wx.Platform == "__WXMSW__":
            order = self.restore_columns()
            if order:
                self.list.SetColumnsOrder(order)
            self.list.Bind(wx.EVT_KILL_FOCUS, self.save_columns_on_focus)
        top.Add(self.list, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, gap)
        self.status = wx.StaticText(self, label=" ", name=tr("Library status"))
        top.Add(self.status, 0, wx.EXPAND | wx.ALL, gap)
        self.set_content(top)
        self.Bind(wx.EVT_SIZE, self.resize_messages)
        self.catalogue_timer = wx.Timer(self)
        self.Bind(wx.EVT_TIMER, lambda _event: self.refresh(all_accounts=True, background=True), self.catalogue_timer)
        self.update_accounts()
        if frame.demo:
            for index, account in enumerate(self.accounts):
                books = demo_books()
                self.catalogue.record(account["id"], books[:3] if index else books, self.library_options(), persist=False)
        self.show_cached_catalogue()
        self.configure_background_refresh()
        if not frame.demo and frame.settings.get("background_library_refresh"):
            wx.CallAfter(self.refresh, background=True)

    def update_accounts(self):
        accounts = self.accounts
        labels = [item["name"] for item in accounts]
        self.all_accounts = self.all_accounts and len(accounts) > 1
        self.account.Set([*labels, tr("All Accounts")] if len(accounts) > 1 else labels or [NO_ACCOUNTS])
        width = min(self.account.GetBestSize().width, self.FromDIP(185))
        self.account.SetMinSize((width, -1))
        index = len(accounts) if self.all_accounts else next(
            (index for index, item in enumerate(accounts) if item["id"] == self.active_account_id), 0)
        self.account.SetSelection(index)
        self.account.Enable(bool(accounts))
        accessible_name(self.account, tr("Library account view") if accounts else NO_ACCOUNTS)
        account_column = len(COLUMNS) - 1
        self.list.SetColumnWidth(account_column, self.FromDIP(COLUMNS[-1][2]) if self.all_accounts else 0)
        if wx.Platform == "__WXMSW__":
            order = self.restore_columns() or list(range(len(COLUMNS)))
            if self.all_accounts:
                order.remove(account_column)
                order.insert(order.index(0) + 1, account_column)
            self.list.SetColumnsOrder(order)
        self.Layout()

    def restore_sort(self):
        setting = self.frame.settings.get("library_sort", {}).get(self.library_view_scope(), {})
        supported = {field for _, field, _ in COLUMNS}
        field = setting.get("field")
        self.sort_field = field if isinstance(field, str) and field in supported else "title"
        self.sort_reverse = setting.get("reverse") is True

    def status_for(self, book):
        return self.frame.status_for(book)

    def render(self):
        status = {book_identity(book, self.active_account_id): self.status_for(book) for book in self.books}

        def cached_status(book):
            return status[book_identity(book, self.active_account_id)]

        filters = {field: value for field, value in self.filters.items() if field != "visibility"}
        displayed = self.displayed_library_books()
        self._unfiltered_count = len(displayed)
        rows = browse_books(displayed, self.search.GetValue(), filters, self.sort_field,
                            self.sort_reverse, cached_status)
        transfers = self.frame.library_transfers()
        owners = self.signed_in_displayed_accounts()
        self._missing_count = sum(self.eligible_as_missing(book, cached_status, transfers, owners) for book in self.books)
        self._rendering = True
        try:
            self.list.set_books(rows, lambda book: self.display_status(book, cached_status(book)))
        finally:
            self._rendering = False
        for column, (title, field, _width) in enumerate(COLUMNS):
            item = self.list.GetColumn(column)
            direction = " ↓" if self.sort_reverse else " ↑"
            heading = f"{title}{direction}" if field == self.sort_field else title
            if item.GetText() != heading:
                item.SetText(heading)
                self.list.SetColumn(column, item)
        self.update_filter_summary()
        if status_window := self._windows.get("status"):
            status_window.render()
        if accounts_window := self._windows.get("accounts"):
            accounts_window.update_actions()
        self.update_status()

    def update_visibility(self):
        for control in (self.search, self.refresh_button, self.sort_button, self.filter_button,
                        self.actions_button, self.download_button, self.missing_button):
            control.Show(self.browsing)
        failed = self.browsing and self._fetch_error and not self.books
        self.list.Show(self.browsing and not failed)
        self.load_error_panel.Show(failed)
        self.sign_in_panel.Show(not self.browsing)
        self.update_filter_summary()
        self.wrap_messages()
        self.Layout()
        if failed:
            self.retry_button.SetFocus()
        if not self.browsing:
            self.connect_button.SetFocus()

    def resize_messages(self, event):
        self.wrap_messages()
        event.Skip()

    def wrap_messages(self):
        width = max(1, self.GetClientSize().width - self.FromDIP(40))
        if self.sign_in_panel.IsShown():
            wrap_text(self.sign_in_note, self.sign_in_message, width)
        if self.load_error_panel.IsShown():
            wrap_text(self.load_error, self._fetch_message, width)
        if self.status.IsShown():
            wrap_text(self.status, self._status_message, max(1, self.GetClientSize().width - self.FromDIP(16)))

    def update_filter_summary(self):
        if self.filters:
            predicates = []
            for title, field in FILTER_FIELDS.items():
                if field in self.filters:
                    value = self.filters[field]
                    if field in ("visibility", "access", "status", "listeningProgress"):
                        value = tr(value)
                    predicates.append(f'{tr(title)} “{value}”')
            summary = tr("Active filters: ") + ", ".join(predicates)
            self.filter_summary.SetLabel(summary)
            self.filter_summary.SetToolTip(summary)
            self.filter_button.SetLabel(tr("Filter Library ({0})", len(self.filters)))
        else:
            self.filter_button.SetLabel(tr("Filter Library"))
        show = self.browsing and bool(self.filters)
        changed = self.filter_row.IsShown() != show
        if changed:
            self.filter_row.Show(show)
        for scope, control in self.title_filter_buttons.items():
            changed = control.Show(show and self.filters.get("visibility") == scope) or changed
        if changed:
            self.Layout()

    def update_status(self):
        if self._rendering:
            return
        selected = self.selected_books()
        total = self._unfiltered_count
        shown = len(self.list.rows)
        total_label = f"{shown} of {total}" if shown != total else str(total)
        status = self._fetch_message or tr("{0} audiobooks   |   {1} selected   |   {2} to download", total_label, len(selected), self._missing_count)
        if not self._fetch_message and not self.all_accounts and self.catalogue.get(self.active_account_id):
            status += f"   |   {refresh_label(self.catalogue.get(self.active_account_id))}"
        self._status_message = status
        show_status = self.browsing and not self.load_error_panel.IsShown()
        status_changed = self.status.Show(show_status and (bool(self._fetch_message) or self.frame.settings.get("show_status", True)))
        if status_changed or self.status.IsShown():
            self.wrap_messages()
            self.Layout()
        queue = getattr(self.frame, "queue", None)
        active = queue is not None and queue.pending
        adding = active and self.frame.can_add_downloads()
        caption = tr("Add Selected to Queue…") if adding else tr("Download Selected…")
        if self.download_button.GetLabel() != caption:
            self.download_button.SetLabel(caption)
            self.download_button.SetToolTip(tr("Add books using the current batch’s options.") if adding else
                                            tr("Review what to save for the selected audiobooks."))
            self.Layout()
        eligible = self.frame.download_queue_additions(selected) if adding else self.frame.downloadable_books(selected, audio=False)
        self.download_button.Enable(bool(eligible) and (adding or not active))
        self.missing_button.Enable(self._missing_count > 0 and not active)
        for scope, control in self.title_filter_buttons.items():
            control.Enable(self.filters.get("visibility") == scope and bool(selected))

    def focus_search(self):
        if self.browsing:
            self.search.SetFocus()
            self.search.SelectAll()
        else:
            self.connect_button.SetFocus()

    def focus_workspace(self):
        if self.load_error_panel.IsShown():
            self.retry_button.SetFocus()
        else:
            (self.list if self.browsing else self.connect_button).SetFocus()

    def focus_results(self, _event=None):
        self.list.focus_result()
        self.update_status()

    def activate_result(self, event):
        index = event.GetIndex()
        if 0 <= index < len(self.list.rows) and self.list.GetSelectedItemCount() == 0:
            self.list.Select(index)
        self.download_selection()

    def selected_books(self):
        return self.list.selected_books()

    def displayed_library_books(self):
        rule = TITLE_FILTER_RULES.get(self.filters.get("visibility"))
        if rule:
            return [book for book in self.books if book_has_rule(self.frame.settings, rule, book)]
        return [book for book in self.books if not book_has_rule(self.frame.settings, HIDDEN_BOOKS, book)]

    def toggle_title_filter(self, scope):
        self.set_filter("visibility", "" if self.filters.get("visibility") == scope else scope)

    def restore_filtered_titles(self, scope):
        if self.filters.get("visibility") == scope:
            self.change_book_rule(TITLE_FILTER_RULES[scope], self.selected_books(), enabled=False)
            if self.list.rows:
                self.list.focus_result()
            else:
                self.filter_button.SetFocus()

    def visible_books(self):
        return list(self.list.rows)

    def select_all(self):
        self._rendering = True
        try:
            self.list.select_all()
        finally:
            self._rendering = False
        self.update_status()

    def missing_books(self):
        transfers = self.frame.library_transfers()
        owners = self.signed_in_displayed_accounts()
        return [book for book in self.books if self.eligible_as_missing(book, self.status_for, transfers, owners)]

    def signed_in_displayed_accounts(self):
        return {account["id"] for account in self.displayed_accounts() if self.is_signed_in(account["id"])}

    def eligible_as_missing(self, book, status_for, transfers, owners):
        owner = profile_id(book, self.active_account_id)
        return ((owner, book["asin"]) not in transfers and owner in owners and bool(book.get("isDownloadable"))
                and not book_has_rule(self.frame.settings, IGNORED_BOOKS, book)
                and status_for(book) in {"Not downloaded", "Incomplete", "Files missing"})

    def download_selection(self):
        books = self.selected_books()
        if self.frame.can_add_downloads():
            self.frame.review_add(books)
        else:
            self.frame.review_download(books)

    def download_missing(self):
        self.frame.request_missing_downloads()

    def display_status(self, book, status):
        if status == "Files missing":
            missing = sorted({path.name for path in self.frame.missing_output_files(book)}, key=str.casefold)
            if missing:
                count = len(missing)
                status = (tr("1 file missing: {0}", missing[0]) if count == 1 else
                          tr("{0} files missing: {1}", count, ", ".join(missing)))
        if book_has_rule(self.frame.settings, IGNORED_BOOKS, book):
            return tr("Ignored") if status == "Not downloaded" else tr("Ignored · {0}", tr(status))
        return tr(status)

    def set_sort(self, key, reverse=False):
        self.sort_field, self.sort_reverse = key, reverse
        self.frame.settings.setdefault("library_sort", {})[self.library_view_scope()] = {"field": key, "reverse": reverse}
        self.frame.save_settings()
        self.render()

    def reverse_sort(self):
        if self.browsing:
            self.set_sort(self.sort_field, not self.sort_reverse)

    def column_clicked(self, event):
        column = event.GetColumn()
        if 0 <= column < len(COLUMNS):
            field = COLUMNS[column][1]
            self.set_sort(field, not self.sort_reverse if field == self.sort_field else False)

    def save_columns(self):
        if wx.Platform != "__WXMSW__":
            return False
        order = list(self.list.GetColumnsOrder())
        if len(order) != len(COLUMNS):
            return False
        fields = [COLUMNS[index][1] for index in order]
        if fields == self.frame.settings.get("library_columns", []):
            return False
        self.frame.settings["library_columns"] = fields
        return True

    def restore_columns(self):
        order = self.frame.settings.get("library_columns", [])
        if not isinstance(order, list):
            return []
        if all(isinstance(index, int) for index in order) and sorted(order) == list(range(len(LEGACY_COLUMN_FIELDS))):
            if order == list(range(len(LEGACY_COLUMN_FIELDS))):
                return []
            order = [LEGACY_COLUMN_FIELDS[index] for index in order]
        fields = [field for _title, field, _width in COLUMNS]
        if not all(isinstance(field, str) for field in order):
            return []
        if set(order) == set(fields[:-1]):
            order = [*order, fields[-1]]
        if sorted(order) != sorted(fields):
            return []
        return [fields.index(field) for field in order]

    def save_columns_on_focus(self, event):
        event.Skip()
        if not self.frame.IsBeingDeleted() and self.save_columns():
            self.frame.save_settings()

    def show_sort(self):
        if not self.browsing:
            return
        menu = wx.Menu()
        try:
            for title, field, _width in COLUMNS:
                item = menu.AppendCheckItem(wx.ID_ANY, title)
                item.Check(field == self.sort_field)
                menu.Bind(wx.EVT_MENU, lambda event, key=field: self.set_sort(key, self.sort_reverse), item)
            menu.AppendSeparator()
            orders = {
                "purchaseDate": (tr("Oldest First"), tr("Newest First")),
                "releaseYear": (tr("Oldest First"), tr("Newest First")),
                "durationSeconds": (tr("Shortest First"), tr("Longest First")),
            }.get(self.sort_field, (tr("A to Z"), tr("Z to A")))
            for direction, title in enumerate(orders):
                item = menu.AppendCheckItem(wx.ID_ANY, title)
                item.Check(bool(direction) == self.sort_reverse)
                menu.Bind(wx.EVT_MENU, lambda event, reverse=bool(direction): self.set_sort(self.sort_field, reverse), item)
            self._menu_action(menu, tr("Reverse Sort Order"), self.reverse_sort)
            self.sort_button.PopupMenu(menu)
        finally:
            menu.Destroy()

    def show_filter(self):
        if not self.browsing:
            return
        menu = wx.Menu()
        try:
            for title, field in FILTER_FIELDS.items():
                if field in {"status", "access", "listeningProgress", "visibility"}:
                    continue
                title = tr(title)
                current = self.filters.get(field)
                item = menu.Append(wx.ID_ANY, f"{title} ({current})…" if current else f"{title}…")
                menu.Bind(wx.EVT_MENU, lambda event, key=field, caption=title: self.edit_filter(key, caption), item)
            for caption, field, default, values in (
                (tr("Download Status"), "status", tr("Any Download Status"), STATUS_ORDER),
                (tr("Access"), "access", tr("Any Access"), ACCESS),
                (tr("Listening Progress"), "listeningProgress", tr("Any Listening Progress"), PROGRESS),
                (tr("Visibility"), "visibility", tr("Visible Titles"), tuple(TITLE_FILTER_RULES)),
            ):
                options = wx.Menu()
                for value in ("", *values):
                    item = options.AppendCheckItem(wx.ID_ANY, tr(value) if value else default)
                    item.Check(self.filters.get(field, "") == value)
                    options.Bind(wx.EVT_MENU, lambda event, key=field, selected=value: self.set_filter(key, selected), item)
                menu.AppendSubMenu(options, caption)
            menu.AppendSeparator()
            self._menu_action(menu, tr("Clear Filters"), self.clear_filters, bool(self.filters))
            self.filter_button.PopupMenu(menu)
        finally:
            menu.Destroy()

    def edit_filter(self, field, caption):
        values = []
        if self.frame.settings.get("filter_suggestions", True):
            other_filters = {key: value for key, value in self.filters.items() if key not in {field, "visibility"}}
            matching = browse_books(self.displayed_library_books(), self.search.GetValue(), other_filters,
                                    "title", False, self.status_for)
            values = [value for book in matching for value in book_fields(book, field, self.status_for)]
        with LibraryFilterDialog(self, field, caption, self.filters.get(field, ""), values) as dialog:
            if dialog.ShowModal() == wx.ID_OK and dialog.value is not None:
                self.set_filter(field, dialog.value)

    def set_filter(self, field, value):
        if value:
            self.filters[field] = value
        else:
            self.filters.pop(field, None)
        self.render()

    def clear_filters(self):
        if wx.Window.FindFocus() is self.clear_filter_button:
            self.filter_button.SetFocus()
        self.filters.clear()
        self.render()

    def export_books(self, visible=False, extension=None):
        books = self.visible_books() if visible else self.books
        if books:
            export_dialog(self, books, title=tr("Export Visible Results") if visible else tr("Export Library"), extension=extension)

    def export_to_goodreads(self, books=None):
        from .reading_views import GoodreadsDialog

        books = self.visible_books() if books is None else books
        if books:
            with GoodreadsDialog(self.frame, books) as dialog:
                dialog.ShowModal()

    def library_view_scope(self):
        return "all_accounts" if self.all_accounts else self.active_account_id or ""

    def saved_views(self):
        saved = self.frame.settings.get("saved_library_views")
        current = saved.get(self.library_view_scope()) if isinstance(saved, dict) else None
        return dict(current) if isinstance(current, dict) else {}

    def save_views(self, updated):
        scopes = self.frame.settings.get("saved_library_views")
        scopes = dict(scopes) if isinstance(scopes, dict) else {}
        scopes[self.library_view_scope()] = updated
        self.save_organisation("saved_library_views", scopes)

    def populate_saved_views(self, menu):
        saved = self.saved_views()
        for name in sorted(saved, key=str.casefold):
            self._menu_action(menu, name.replace("&", "&&"), lambda selected=name: self.apply_saved_view(selected), self.browsing)
        if saved:
            menu.AppendSeparator()
        self._menu_action(menu, tr("Save Current View…"), self.save_current_view, self.browsing)
        self._menu_action(menu, tr("Manage Saved Views…"), self.manage_saved_views, bool(saved))

    def save_current_view(self):
        saved = self.saved_views()
        name = self.prompt_view_name(tr("Save Current View"), saved)
        if name:
            saved[name] = {"search": self.search.GetValue(), "filters": dict(self.filters),
                           "sort": self.sort_field, "reverse": self.sort_reverse}
            self.save_views(saved)

    def prompt_view_name(self, title, saved, current=""):
        with wx.TextEntryDialog(self, tr("Enter a name for this library view."), title, value=current) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return ""
            name = " ".join(dialog.GetValue().split())
        if not name or len(name) > 72 or any(key != current and key.casefold() == name.casefold() for key in saved):
            raise ValueError(tr("Enter a unique view name with up to 72 characters."))
        return name

    def apply_saved_view(self, name):
        view = self.saved_views().get(name)
        if not isinstance(view, dict):
            return
        self.search.ChangeValue(view.get("search") if isinstance(view.get("search"), str) else "")
        values = view.get("filters")
        self.filters = {key: value for key, value in values.items() if key in FILTER_FIELDS.values() and isinstance(value, str)} if isinstance(values, dict) else {}
        sort = view.get("sort")
        self.set_sort(sort if sort in {field for _, field, _ in COLUMNS} else "title", view.get("reverse") is True)

    def manage_saved_views(self):
        saved = self.saved_views()
        if not saved:
            return
        with wx.SingleChoiceDialog(self, tr("Choose a saved view."), tr("Manage Saved Views"), sorted(saved, key=str.casefold)) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
            selected = dialog.GetStringSelection()
        with wx.MessageDialog(self, tr("Choose how to manage “{0}”.", selected), tr("Manage Saved Views"),
                              wx.YES_NO | wx.CANCEL | wx.CANCEL_DEFAULT) as actions:
            actions.SetYesNoLabels(tr("Rename…"), tr("Delete"))
            choice = actions.ShowModal()
        if choice == wx.ID_CANCEL:
            return
        if choice == wx.ID_YES:
            name = self.prompt_view_name(tr("Rename Saved View"), saved, selected)
            if not name or name == selected:
                return
            saved[name] = saved[selected]
        del saved[selected]
        self.save_views(saved)

    def save_organisation(self, key, updated):
        previous = self.frame.settings.get(key, {})
        self.frame.settings[key] = updated
        try:
            self.frame.save_settings()
        except OSError:
            self.frame.settings[key] = previous
            raise

    def edit_tags(self, books):
        if not books:
            return
        current = ", ".join(books[0].get("tags", [])) if len(books) == 1 else ""
        with wx.TextEntryDialog(self, tr("Enter comma-separated tags for the selected books. Clear the field to remove tags."),
                                tr("Tags"), value=current) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
            tags = parse_tags(dialog.GetValue())
        previous = self.frame.settings.get("library_tags", {})
        updated = {owner: dict(entries) for owner, entries in previous.items()}
        for book in books:
            owner, asin = book_identity(book, self.active_account_id)
            entries = updated.setdefault(owner, {})
            if tags:
                entries[asin] = tags
            else:
                entries.pop(asin, None)
        self.save_organisation("library_tags", updated)
        self.books = [dict(book, tags=updated.get(profile_id(book, self.active_account_id), {}).get(book["asin"], []))
                      for book in self.books]
        self.render()

    def change_book_rule(self, key, books, *, enabled):
        settings = self.frame.settings
        owners = {account["id"] for account in self.accounts}
        changed = [book for book in books if profile_id(book, self.active_account_id) in owners
                   and book_has_rule(settings, key, book) != enabled]
        if not changed:
            return
        remember = False
        suppressed = settings.get(SKIP_CONFIRMATIONS, {})
        if enabled and not suppressed.get(key):
            accepted, remember = confirm_book_rule(self, key, changed)
            if not accepted:
                return
        updated = {owner: dict(entries) for owner, entries in settings.get(key, {}).items()}
        for book in changed:
            owner, asin = book_identity(book, self.active_account_id)
            entries = updated.setdefault(owner, {})
            if enabled:
                entries[asin] = book.get("title") or asin
            else:
                entries.pop(asin, None)
        with save_settings_changes(self.frame):
            settings[key] = {owner: entries for owner, entries in updated.items() if entries}
            if remember:
                settings[SKIP_CONFIRMATIONS] = {**suppressed, key: True}
        self.render()

    def reset_book_rule_confirmations(self):
        self.save_organisation(SKIP_CONFIRMATIONS, {})
        self.frame.set_status(tr("Library confirmations reset."))

    def pending_backup_entries(self):
        rows = []
        transfers = self.frame.library_transfers()
        for account in self.accounts:
            owner = account["id"]
            snapshot = self.catalogue.get(owner) or {}
            current = {book["asin"]: book for book in snapshot.get("books", ())}
            signed_in = self.is_signed_in(owner)
            ignored = self.frame.settings.get(IGNORED_BOOKS, {}).get(owner, {})
            complete = set()
            for asin, title in snapshot.get("pending", {}).items():
                book = (tagged_book(current[asin], account, self.frame.settings.get("library_tags", {}))
                        if asin in current else None)
                if book is not None and self.status_for(book) in {"Downloaded", "Matched"}:
                    complete.add(asin)
                    continue
                ready = False
                if asin in ignored:
                    status = tr("Ignored for downloads")
                elif (owner, asin) in transfers:
                    status = tr("In download queue")
                elif not signed_in:
                    status = tr("Sign in to download")
                elif book is None:
                    status = tr("Not in current library")
                elif not book.get("isDownloadable", True):
                    status = "Unavailable"
                else:
                    ready, status = True, tr("Ready to download")
                rows.append({"_account_id": owner, "asin": asin, "title": title, "accountName": account["name"],
                             "status": status, "ready": ready, "book": book})
            if complete:
                self.catalogue.clear_pending(owner, complete, persist=not self.frame.demo)
        return sorted(rows, key=lambda entry: (entry["title"].casefold(), entry["accountName"].casefold(), entry["asin"]))

    def clear_finished_backups(self, batch):
        archive = batch["settings"].get("archive_root")
        if not isinstance(archive, str) or not archive:
            return
        root = Path(archive).resolve()
        completed = {}
        for job in batch["jobs"]:
            if (job["kind"] != "Download" or job["status"] not in {"Completed", "Warning"}
                    or not job.get("options", {}).get("downloadAudio")):
                continue
            owner, asin = job.get("account_id"), job["book"]["asin"]
            snapshot = self.catalogue.get(owner)
            if snapshot is None or asin not in snapshot["pending"]:
                continue
            book = dict(job["book"], _account_id=owner)
            if any(copy.is_complete() for copy in self.frame.archived_audio_copies(book, root=root)):
                completed.setdefault(owner, set()).add(asin)
        for owner, asins in completed.items():
            try:
                self.catalogue.clear_pending(owner, asins, persist=not self.frame.demo)
            except OSError as error:
                self.frame.set_status(tr("Could not update new titles: {0}", error))

    def dismiss_pending_backups(self, entries):
        grouped = {}
        for entry in entries:
            owner, asin = book_identity(entry)
            grouped.setdefault(owner, set()).add(asin)
        for owner, asins in grouped.items():
            self.catalogue.clear_pending(owner, asins, persist=not self.frame.demo)

    def queue_pending_backups(self, entries):
        if self.frame.queue.pending:
            self.frame.set_status(tr("Wait for the current batch before downloading new titles."))
            return False
        selected = {book_identity(entry) for entry in entries}
        books = [entry["book"] for entry in self.pending_backup_entries()
                 if entry["ready"] and book_identity(entry) in selected]
        return bool(self.frame.enqueue_books(books, {"downloadAudio": True})) if books else False

    def show_pending_backups(self, parent=None):
        with PendingBackupsDialog(parent or self, self) as dialog:
            return dialog.ShowModal() == wx.ID_OK

    def show_library_changes(self):
        with self.library_changes_dialog() as dialog:
            dialog.ShowModal()

    def library_changes_dialog(self):
        dialog = wx.Dialog(self, title=tr("Library Changes"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        layout = wx.BoxSizer(wx.VERTICAL)
        rows = report_list(dialog, tr("Library changes"), ((tr("Account"), 155), (tr("Last successful refresh"), 175),
                                                      (tr("Change"), 135), (tr("Title"), 220)), fill=3)
        for account in self.accounts:
            entry = self.catalogue.get(account["id"])
            changes = entry.get("changes", []) if entry else []
            for change in changes or [{"change": tr("No changes") if entry else tr("Awaiting refresh"), "title": ""}]:
                index = rows.InsertItem(rows.GetItemCount(), account["name"])
                for column, text in enumerate((refresh_label(entry, ""), tr(change["change"]), change["title"]), 1):
                    rows.SetItem(index, column, text)
        layout.Add(rows, 1, wx.EXPAND | wx.ALL, dialog.FromDIP(12))
        def new_titles():
            if self.show_pending_backups(dialog):
                dialog.EndModal(wx.ID_OK)

        actions = wx.WrapSizer(wx.HORIZONTAL, 0)
        actions.Add(button(dialog, tr("Download New Titles…"), lambda: self.frame.guard(new_titles)),
                    0, wx.RIGHT, dialog.FromDIP(8))
        actions.AddStretchSpacer()
        close = button(dialog, tr("Close"), lambda: dialog.EndModal(wx.ID_CLOSE))
        dialog.SetEscapeId(close.GetId())
        actions.Add(close)
        layout.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, dialog.FromDIP(12))
        dialog.SetSizer(layout)
        place_window(dialog, (760, 430), (450, 285))
        rows.SetFocus()
        return dialog

    def choose_insight_account(self, title):
        if not self.all_accounts:
            return self.active_account if self.signed_in else None
        available = [account for account in self.accounts if self.is_signed_in(account["id"])]
        if len(available) <= 1:
            return available[0] if available else None
        choices = [f'{account["name"]} ({MARKETPLACES.get(account["marketplace"], account["marketplace"])})'
                   for account in available]
        with wx.SingleChoiceDialog(self, tr("Choose an Audible account."), title, choices) as dialog:
            if dialog.ShowModal() == wx.ID_OK:
                return available[dialog.GetSelection()]
        return None

    def title_offer_options(self, account):
        return dict(self.library_options(), preferWidevine=bool(account.get("widevine_enabled")))

    def show_title_check(self, book):
        from .insights import show_title_check

        account = self.book_account(book)
        if account and self.is_signed_in(account["id"]):
            show_title_check(self.frame, self.client, account, book, self.title_offer_options(account))

    def show_annotations(self, book):
        from .reading_views import AnnotationsDialog

        account = self.book_account(book)
        if account and self.is_signed_in(account["id"]):
            with AnnotationsDialog(self.frame, self.client, account["id"], book, self.library_options(),
                                   account_name=account["name"]) as dialog:
                dialog.ShowModal()

    def show_quality_audit(self):
        from .insights import show_quality_audit

        account = self.choose_insight_account(tr("Check for Better-Quality Audio"))
        if account:
            books = [book for book in self.books if profile_id(book, self.active_account_id) == account["id"]]
            available = [(book, paths) for book in books if (paths := self.frame.files_for_book(book))]
            options = dict(self.title_offer_options(account), quality="best")
            options["preferWidevine"] = options["format"] in ("auto", "preferAAX") and options["preferWidevine"]
            if options["preferWidevine"]:
                try:
                    options["preferWidevine"] = bool(self.client.widevine_cdm(account["id"]))
                except AudibleError as error:
                    show_error(self, error)
                    return
            show_quality_audit(self.frame, self.client, account, available, options,
                               lambda chosen: self.frame.enqueue_books(chosen, DEFAULT_DOWNLOAD, upgrade=options))

    def show_listening_stats(self):
        from .insights import show_listening_stats

        available = [account for account in self.accounts if self.is_signed_in(account["id"])]
        current = next((account for account in available if account["id"] == self.active_account_id), None)
        if current or available:
            show_listening_stats(self.frame, self.client, current or available[0], accounts=available)

    def close_catalogue(self):
        self.catalogue_timer.Stop()
        if self._refresh_request is not None:
            self._refresh_request.set()

    def _menu_action(self, menu, title, action, enabled=True, *, checked=None):
        item = menu.Append(wx.ID_ANY, title) if checked is None else menu.AppendCheckItem(wx.ID_ANY, title)
        if checked is not None:
            item.Check(checked)
        item.Enable(enabled)
        menu.Bind(wx.EVT_MENU, lambda event: self.frame.guard(action), item)

    def populate_title_rule_actions(self, menu, books):
        if not books:
            return
        settings = self.frame.settings
        hidden = sum(book_has_rule(settings, HIDDEN_BOOKS, book) for book in books)
        visible = len(books) - hidden
        if visible:
            self._menu_action(menu, book_rule_action(HIDDEN_BOOKS, visible),
                              lambda: self.change_book_rule(HIDDEN_BOOKS, books, enabled=True))
        if hidden:
            self._menu_action(menu, book_rule_action(HIDDEN_BOOKS, hidden, enabled=False),
                              lambda: self.change_book_rule(HIDDEN_BOOKS, books, enabled=False))
        ignored = sum(book_has_rule(settings, IGNORED_BOOKS, book) for book in books)
        all_ignored = ignored == len(books)
        affected = ignored if all_ignored else len(books) - ignored
        self._menu_action(menu, book_rule_action(IGNORED_BOOKS, affected, multiple_selection=len(books) > 1),
                          lambda: self.change_book_rule(IGNORED_BOOKS, books, enabled=not all_ignored), checked=all_ignored)

    def populate_folder_actions(self, menu):
        folder = self.frame.matched_folder()
        from .audio_import_views import review
        self._menu_action(menu, tr("Import Audiobooks from Folder…"), self.frame.import_folder,
                          self.browsing and not self.all_accounts)
        self._menu_action(menu, tr("Re-scan Files for Changes"), lambda: review(self.frame),
                          self.browsing and not self.all_accounts)
        if folder is None:
            return
        self._menu_action(menu, tr("Show Matched Folder in {0}", tr(FILE_MANAGER)), lambda: self.frame.open_file(folder),
                          self.signed_in and folder is not None and folder.is_dir())
        self._menu_action(menu, tr("Stop Matching This Folder"), self.frame.stop_matching_folder,
                          self.signed_in and folder is not None)

    def populate_selected_book_actions(self, menu, books, *, title_rules=True):
        book = books[0] if len(books) == 1 else None
        matches = self.frame.match_paths(book) if book else []
        owners = {profile_id(selected, self.active_account_id) for selected in books}
        active_only = owners == {self.active_account_id}
        from .maintenance_views import edit_metadata
        self._menu_action(menu, tr("Edit Metadata…"), lambda: self.frame.guard(edit_metadata, self.frame, book), book is not None and active_only)
        self._menu_action(menu, tr("Edit Book…"), lambda: self.frame.media_views.edit(book), book is not None and active_only)
        if book is not None:
            self._menu_action(menu, tr("Manage Book Files…"), lambda: self.frame.book_files.show(book))
        caption = tr("Change Matched Files…") if matches else tr("Match to Audio Files…")
        self._menu_action(menu, caption, lambda: self.frame.match_files(books), book is not None and active_only)
        self._menu_action(menu, tr("Remove File Match"), lambda: self.frame.remove_matches(books), bool(matches) and active_only)
        if book is not None:
            signed_in = self.is_signed_in(profile_id(book, self.active_account_id))
            self._menu_action(menu, tr("Check This Title…"), lambda: self.show_title_check(book), signed_in)
            self._menu_action(menu, tr("View Annotations…"), lambda: self.show_annotations(book), signed_in)
        self._menu_action(menu, tr("Tags…"), lambda: self.edit_tags(books), bool(books))
        if title_rules:
            self.populate_title_rule_actions(menu, books)
        self._menu_action(menu, tr("Export Selected to Goodreads…"), lambda: self.export_to_goodreads(books), bool(books))
        files = sorted({path for selected in books for path in self.frame.files_for_book(selected) if path.is_file()})
        cue_files = [path for path in files if supports_cue(path)]
        if book is not None and len(cue_files) == 1:
            self._menu_action(menu, tr("Export CUE Sheet…"), lambda: self.frame.media_views.export_cue(cue_files[0]),
                              not self.frame.media_views.cue_work.running)
        self._menu_action(menu, tr("Show Audio in {0}", tr(FILE_MANAGER)), lambda: self.open_paths(files, self.frame.show_file), bool(files))
        self._menu_action(menu, tr("Open Audio in Default Player"), lambda: self.open_paths(files, self.frame.open_file), bool(files))
        self._menu_action(menu, tr("Copy to Device or Drive…"), lambda: self.frame.archive_tools.copy_to_device(books),
                          bool(books))
        menu.AppendSeparator()
        self._menu_action(menu, tr("Copy Title"), lambda: self.copy_value(books, "title"), book is not None)
        self._menu_action(menu, tr("Copy ASINs") if len(books) > 1 else tr("Copy ASIN"),
                          lambda: self.copy_value(books, "asin"), bool(books))

    def populate_account_actions(self, menu):
        self._menu_action(menu, tr("Add Account…") if self.signed_in else tr("Sign In…"), self.connect_account)
        self._menu_action(menu, tr("Import Account…"), self.import_account)
        self._menu_action(menu, tr("Sign Out"), self.sign_out_active, self.signed_in and self.can_remove_accounts())

    def show_actions(self):
        menu = wx.Menu()
        try:
            signed_in = self.is_signed_in(self.active_account_id)
            self._menu_action(menu, tr("Find in Library"), self.focus_search, self.browsing)
            self._menu_action(menu, tr("Refresh All Accounts"), lambda: self.refresh(all_accounts=True), bool(self.accounts))
            self._menu_action(menu, tr("Library Changes…"), self.show_library_changes, bool(self.accounts))
            self._menu_action(menu, tr("Download New Titles…"), self.show_pending_backups, bool(self.accounts))
            saved = wx.Menu()
            self.populate_saved_views(saved)
            menu.AppendSubMenu(saved, tr("Saved Views"))
            menu.AppendSeparator()
            self.populate_folder_actions(menu)
            self._menu_action(menu, tr("Verify and Repair Archive…"), self.frame.media_views.verify, signed_in and not self.all_accounts)
            self._menu_action(menu, tr("Export Archive Index…"), self.frame.archive_tools.export_index, signed_in)
            self._menu_action(menu, tr("Open Archive…"), self.frame.archive_tools.open_archive)
            self._menu_action(menu, tr("Repair from Backup…"), self.frame.archive_tools.repair_from_backup)
            menu.AppendSeparator()
            self._menu_action(menu, tr("Export Library…"), self.export_books, bool(self.books))
            self._menu_action(menu, tr("Export Visible Results…"), lambda: self.export_books(True), bool(self.list.rows))
            self._menu_action(menu, tr("Export Visible Results to Goodreads…"), self.export_to_goodreads, bool(self.list.rows))
            self._menu_action(menu, tr("Library Status…"), self.show_library_status)
            self._menu_action(menu, tr("Audible Tools…"), self.audible_tools, signed_in)
            self._menu_action(menu, tr("Download Missing PDFs…"), self.frame.request_missing_pdfs, bool(self.books))
            if books := self.selected_books():
                selected = wx.Menu()
                self.populate_selected_book_actions(selected, books, title_rules=False)
                menu.AppendSubMenu(selected, tr("Selected Books"))
            self.actions_button.PopupMenu(menu)
        finally:
            menu.Destroy()

    def context_menu(self, event):
        position = event.GetPosition()
        if position == wx.DefaultPosition:
            index = self.list.GetFocusedItem()
        else:
            index, _flags, _column = self.list.HitTestSubItem(self.list.ScreenToClient(position))
            if index == wx.NOT_FOUND:
                return
        if index != wx.NOT_FOUND and not self.list.IsSelected(index):
            for selected in list(selected_rows(self.list)):
                self.list.Select(selected, False)
            self.list.Select(index)
            self.list.Focus(index)
        books = self.selected_books()
        if not books:
            return
        menu = wx.Menu()
        try:
            downloadable = self.frame.downloadable_books(books)
            if self.frame.can_add_downloads():
                additions = self.frame.download_queue_additions(books)
                self._menu_action(menu, tr("Add Selected to Queue…"), lambda: self.frame.review_add(additions), bool(additions))
            else:
                ready = bool(downloadable) and not self.frame.queue.pending
                can_review = bool(self.frame.downloadable_books(books, audio=False)) and not self.frame.queue.pending
                self._menu_action(menu, tr("Download Selected"), lambda: self.frame.request_selected_downloads(books), ready)
                self._menu_action(menu, tr("Download Selected As…"), lambda: self.frame.review_download(books), can_review)
                partial = any(book.get("isDownloadable") and self.frame.has_incomplete_download(book)
                              for book in self.frame.downloadable_books(books, audio=True))
                self._menu_action(menu, tr("Restart Incomplete Downloads…"), self.restart_selected_downloads,
                                  partial and not self.frame.queue.pending)
            menu.AppendSeparator()
            self.populate_selected_book_actions(menu, books)
            self.list.PopupMenu(menu)
        finally:
            menu.Destroy()

    def open_paths(self, paths, action):
        for path in paths:
            self.frame.guard(action, path)

    def copy_value(self, books, key):
        if wx.TheClipboard.Open():
            try:
                wx.TheClipboard.SetData(wx.TextDataObject("\n".join(label(book.get(key)) for book in books)))
            finally:
                wx.TheClipboard.Close()

    def _show_window(self, key, factory):
        dialog = self._windows.get(key)
        if dialog:
            dialog.Raise()
        else:
            dialog = factory()
            self._windows[key] = dialog

            def close(_event):
                self._windows.pop(key, None)
                dialog.Destroy()

            dialog.Bind(wx.EVT_CLOSE, close)
            dialog.Show()
        return dialog

    def manage_accounts(self):
        return self._show_window("accounts", lambda: AccountsDialog(self.frame, self))

    def restart_selected_downloads(self):
        books = [book for book in self.selected_books() if book.get("isDownloadable")]
        self.frame.review_download(books, restart=True)

    def connect_account(self):
        return self.add_account() if self.signed_in else self.reconnect()

    def add_account(self):
        return self.open_account_dialog(SignInDialog)

    def reconnect(self):
        return self.open_account_dialog(SignInDialog, self.active_account)

    def sign_out_active(self):
        if self.signed_in and self.can_remove_accounts():
            self.sign_out(self.active_account_id)

    def import_account(self):
        return self.open_account_dialog(ImportAccountDialog)

    def open_account_dialog(self, dialog_class, *args):
        parent = wx.GetActiveWindow() or self.frame
        with dialog_class(parent, self, *args) as dialog:
            if dialog.ShowModal() == wx.ID_OK:
                if accounts := self._windows.get("accounts"):
                    accounts.refresh(dialog.account_id)

    def audible_tools(self):
        from .audible_tools import AudibleToolsDialog

        return self._show_window("tools", lambda: AudibleToolsDialog(self.frame, self))

    def wishlist(self):
        dialog = self.audible_tools()
        dialog.tabs.SetSelection(0)
        return dialog

    def show_library_status(self):
        return self._show_window("status", lambda: LibraryStatusDialog(self.frame, self))


class LibraryStatusDialog(wx.Dialog):
    def __init__(self, parent, library):
        super().__init__(parent, title=tr("Library Status"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.library = library
        self.sort_field, self.sort_reverse = "title", False
        self.statuses = wx.ListBox(self, choices=list(map(tr, STATUS_GROUPS)), name=tr("Library status categories"),
                                   size=self.FromDIP((170, -1)))
        self.statuses.SetSelection(0)
        self.statuses.Bind(wx.EVT_LISTBOX, lambda event: self.render())
        self.list = BookList(self, name=tr("Library status books"), columns=(
            (tr("Title"), "title", 177), (tr("Author"), "authors", 107), (tr("Local Audio"), "status", 113),
            (tr("Audible Download"), "availability", 125), (tr("Transfer"), "transfer", 80),
        ))
        self.list.SetMinSize(self.FromDIP((120, 100)))
        self.list.Bind(wx.EVT_LIST_COL_CLICK, self.sort_column)
        self.summary = wx.StaticText(self, label=" ", name=tr("Library status details"))
        self.account = wx.StaticText(self, label=" ")
        detail = wx.BoxSizer(wx.VERTICAL)
        detail.Add(self.account, 0, wx.BOTTOM, self.FromDIP(6))
        detail.Add(self.summary, 0, wx.EXPAND | wx.BOTTOM, self.FromDIP(8))
        detail.Add(self.list, 1, wx.EXPAND)
        content = wx.BoxSizer(wx.HORIZONTAL)
        gap = self.FromDIP(10)
        content.Add(self.statuses, 0, wx.EXPAND | wx.RIGHT, gap)
        content.Add(detail, 1, wx.EXPAND)
        box = wx.BoxSizer(wx.VERTICAL)
        box.Add(content, 1, wx.EXPAND | wx.ALL, gap)
        close = button(self, tr("Close"), self.Close)
        self.SetEscapeId(close.GetId())
        box.Add(close, 0, wx.ALIGN_RIGHT | wx.RIGHT | wx.BOTTOM, gap)
        self.SetSizer(box)
        place_window(self, (860, 455), (500, 335))
        self.render()

    def sort_column(self, event):
        _, field, _ = self.list.columns[event.GetColumn()]
        self.sort_reverse = not self.sort_reverse if field == self.sort_field else False
        self.sort_field = field
        self.render()

    def render(self):
        selected = max(self.statuses.GetSelection(), 0)
        names = list(STATUS_GROUPS)
        filter_by = names[selected]
        transfers = self.library.frame.library_transfers()
        groups = {name: [] for name in names}
        for book in self.library.displayed_library_books():
            status = self.library.status_for(book)
            downloadable = book.get("isDownloadable")
            ignored = book_has_rule(self.library.frame.settings, IGNORED_BOOKS, book)
            availability = tr("Available") if downloadable else AVAILABILITY.get(book.get("downloadUnavailableReason"), tr("Unavailable"))
            row = dict(book, local_audio=tr("No local audio") if status == "Unavailable" else status,
                       availability=availability, transfer=transfers.get(book_identity(book, self.library.active_account_id), ""))
            groups["All Audiobooks"].append(row)
            if ignored:
                groups["Ignored"].append(row)
            if status in {"Downloaded", "Matched"}:
                groups[status].append(row)
            elif not ignored:
                groups["To Download" if downloadable else "Unavailable"].append(row)
        labels = [f"{tr(name)} ({len(groups[name])})" for name in names]
        if self.statuses.GetStrings() != labels:
            self.statuses.Set(labels)
            self.statuses.SetSelection(selected)
        matching = browse_books(groups[filter_by], "", {}, self.sort_field, self.sort_reverse, lambda book: book["local_audio"])
        self.list.set_books(matching, lambda book: self.library.display_status(book, book["local_audio"]))
        for column, (title, field, _) in enumerate(self.list.columns):
            item = self.list.GetColumn(column)
            arrow = " ↓" if self.sort_reverse else " ↑"
            heading = title + arrow if field == self.sort_field else title
            if item.GetText() != heading:
                item.SetText(heading)
                self.list.SetColumn(column, item)
        account = tr("All Accounts") if self.library.all_accounts else next(
            (item["name"] for item in self.library.accounts if item["id"] == self.library.active_account_id), "")
        self.account.SetLabel(account)
        if not self.library.browsing:
            self.summary.SetLabel(tr("Sign in to see your audiobook status."))
        elif matching:
            self.summary.SetLabel(STATUS_GROUPS[filter_by])
        else:
            self.summary.SetLabel(tr("No audiobooks in this category."))
        self.summary.Wrap(max(self.GetClientSize().GetWidth() - 200, 300))
        self.Layout()
