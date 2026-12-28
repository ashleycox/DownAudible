"""Native per-book inventory and file actions."""


import wx

from .localization import tr
from .desktop import FILE_MANAGER, TRASH
from .audible_dialogs import button
from .book_files import (
    AUDIO_EXTENSIONS, can_recycle, details, incomplete_kind, inventory, last_backup, link_group, ordered_paths,
    preferred_playable, recycle_group, remove_missing_references, replace_group_references, snapshot,
)
from .dialog_layout import place_window
from .library_catalog import profile_id
from .media import ConversionOptions, OUTPUT_FORMATS
from .media_recycle import recycle_source
from .portable_archive import load_index, prepare_repair
from .report_list import report_list
from .settings_views import save_settings_changes
from .state import read_json

FILE_FILTER = (
    tr("Supported book files") + "|*.m4b;*.m4a;*.mp3;*.aax;*.aaxc;*.aa;*.pdf;*.jpg;*.jpeg;*.png;*.webp;*.json|" + tr("All files") + "|*.*"
)
CHAPTER_MODES = (("single", tr("One file")), ("separate", tr("Separate chapter files")))


def format_size(size):
    if size is None:
        return ""
    if size < 1024:
        return f"{size:,} B"
    if size < 1024 * 1024:
        return f"{size / 1024:,.1f} KB"
    if size < 1024 ** 3:
        return f"{size / 1024 ** 2:,.1f} MB"
    return f"{size / 1024 ** 3:,.1f} GB"


def copy_path(paths):
    if wx.TheClipboard.Open():
        try:
            wx.TheClipboard.SetData(wx.TextDataObject("\n".join(map(str, paths))))
        finally:
            wx.TheClipboard.Close()


class BookFiles:
    def __init__(self, frame):
        self.frame = frame

    def owner(self, book):
        return profile_id(book, self.frame.library.active_account_id)

    def groups(self, book):
        return inventory(self.frame.data_dir, self.frame.settings, self.owner(book), book["asin"])

    def show(self, book):
        if self.owner(book):
            with BookFilesDialog(self.frame, book) as dialog:
                wx.CallAfter(dialog.review_missing)
                dialog.ShowModal()

    def ensure_idle(self):
        if self.frame.queue.pending:
            raise ValueError(tr("Wait for the current transfers to finish before changing book file records."))

    def unlink(self, book, group):
        self.ensure_idle()
        if not group.linked:
            return
        if group.receipt:
            value = read_json(group.receipt)
            if not value or value.get("origin") != "linked":
                raise ValueError(tr("This link has changed. Refresh the list and try again."))
            group.receipt.unlink()
        else:
            with save_settings_changes(self.frame):
                self.frame.settings["matches"].setdefault(self.owner(book), {})[book["asin"]] = []
        self.changed(tr("File link removed."))

    def changed(self, status):
        self.frame._load_receipts()
        self.frame.library.render()
        self.frame.set_status(status)

    def link(self, book, paths):
        self.ensure_idle()
        by_kind = {}
        for path in paths:
            suffix = path.suffix.casefold()
            if suffix in AUDIO_EXTENSIONS:
                kind = "linked_audio"
            elif suffix == ".pdf":
                kind = "pdf"
            elif suffix in {".jpg", ".jpeg", ".png", ".webp"}:
                kind = "cover"
            elif suffix == ".json":
                kind = "json"
            else:
                raise ValueError(tr("{0} is not a supported book file.", path.name))
            by_kind.setdefault(kind, []).append(path)
        for kind, files in by_kind.items():
            link_group(self.frame.data_dir, self.owner(book), book["asin"], files, kind)
        self.changed(tr("Files linked to the book."))

    def locate(self, book, group, selected):
        self.ensure_idle()
        chosen = [path.resolve(strict=True) for path in selected]
        missing = [path for path in group.files if not group.available(path)]
        if len(chosen) == len(missing) == 1 and chosen[0].suffix.casefold() == missing[0].suffix.casefold():
            replacements = {missing[0].name.casefold(): chosen[0]}
        else:
            replacements = {path.name.casefold(): path for path in chosen}
        if len(replacements) != len(selected):
            raise ValueError(tr("Choose one replacement for each missing filename."))
        files = []
        for path in group.files:
            candidate = path if group.available(path) else replacements.pop(path.name.casefold(), None)
            expected = group.sizes.get(str(path))
            if not candidate or not candidate.is_file() or (expected is not None and candidate.stat().st_size != expected):
                raise ValueError(tr("Choose a matching file for {0}.", path.name))
            files.append(candidate)
        if replacements or len(set(files)) != len(files):
            raise ValueError(tr("Choose only the missing files for this copy."))
        owner, asin = self.owner(book), book["asin"]
        if group.receipt is None:
            with save_settings_changes(self.frame):
                self.frame.settings["matches"].setdefault(owner, {})[asin] = list(map(str, files))
        else:
            in_archive = group.root is not None and all(file.is_relative_to(group.root) for file in files)
            if not group.linked and not in_archive:
                link_group(self.frame.data_dir, owner, asin, files, group.kind, complete=group.counts_as_backup)
                files = ()
            replace_group_references(self.frame.data_dir, owner, asin, group, files)
        self.changed(tr("Located the book files."))

    def remove_missing(self, book, group):
        self.ensure_idle()
        owner, asin = self.owner(book), book["asin"]
        if group.receipt is None:
            missing = set(group.missing_files)
            if not missing:
                return False
            surviving = [path for path in group.files if path not in missing]
            if surviving:
                link_group(self.frame.data_dir, owner, asin, surviving, incomplete_kind(group.kind), complete=False)
            with save_settings_changes(self.frame):
                self.frame.settings["matches"].setdefault(owner, {})[asin] = []
        elif not remove_missing_references(self.frame.data_dir, owner, asin, group):
            return False
        self.changed(tr("Missing file entries removed."))
        return True

    def restore(self, book, group, parent):
        tools = self.frame.archive_tools
        if group.root is None or not tools.idle():
            return
        backup = tools.choose_folder(tr("Choose Backup Archive"), parent=parent)
        if backup is None:
            return
        account = next((row for row in self.frame.settings["audible_accounts"] if row["id"] == self.owner(book)), {})

        def plan(cancel):
            expected = {path.relative_to(group.root).as_posix().casefold() for path in group.files}
            matches = [title for title in load_index(backup) if title.asin == book["asin"]
                       and title.marketplace == account.get("marketplace", book.get("marketplace"))]
            indexed = {member.path.casefold() for title in matches for member in title.members}
            if not expected & indexed:
                raise ValueError(tr("The backup index has no matching files for the selected copy."))
            copies, skipped = prepare_repair(backup, group.root, matches, cancel, paths=expected)
            skipped.extend(tr("No backup entry for {0}", name) for name in sorted(expected - indexed))
            return copies, skipped

        copies = tools.run(tr("Check Book Backup"), plan, parent=parent)
        if copies is not None:
            tools.confirm_copies(tr("Restore Book Files"), tr("Restore Files"), group.root, copies, repair=True, parent=parent)


class BookCopyConversionDialog(wx.Dialog):
    def __init__(self, parent, frame):
        super().__init__(parent, title=tr("Convert Book Copy"), style=wx.DEFAULT_DIALOG_STYLE)
        self.options = dict(frame.settings["conversion"], move_aax_to_trash=False)
        gap = self.FromDIP(8)
        layout = wx.BoxSizer(wx.VERTICAL)
        note = wx.StaticText(self, label=tr("Save a new copy and track it with this book."))
        layout.Add(note, 0, wx.EXPAND | wx.ALL, gap)
        self.use_all = wx.CheckBox(self, label=tr("Use all configured conversions"))
        self.use_all.SetValue(bool(self.options.get("additional")))
        self.use_all.Show(self.use_all.IsChecked())
        layout.Add(self.use_all, 0, wx.ALL, gap)
        choices = wx.FlexGridSizer(cols=2, vgap=gap, hgap=gap)
        choices.AddGrowableCol(1)
        self.format = wx.Choice(self, choices=[name.upper() for name in sorted(OUTPUT_FORMATS)], name=tr("Output format"))
        self.format.SetStringSelection(self.options["format"].upper())
        self.chapters = wx.Choice(self, choices=[name for _, name in CHAPTER_MODES], name=tr("Chapters"))
        self.chapters.SetSelection(1 if self.options["chapter_mode"] == "separate" else 0)
        for name, control in ((tr("Output format"), self.format), (tr("Chapters"), self.chapters)):
            choices.Add(wx.StaticText(self, label=name), 0, wx.ALIGN_CENTER_VERTICAL)
            if wx.Platform == "__WXMSW__":
                control.SetAccessibleName(name)
            choices.Add(control, 1, wx.EXPAND)
        def update(_event=None):
            self.format.Enable(not self.use_all.IsChecked())
            self.chapters.Enable(not self.use_all.IsChecked())

        self.use_all.Bind(wx.EVT_CHECKBOX, update)
        update()
        layout.Add(choices, 0, wx.EXPAND | wx.ALL, gap)
        controls = self.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
        accept = self.FindWindowById(wx.ID_OK)
        accept.SetLabel(tr("Convert"))
        accept.Bind(wx.EVT_BUTTON, self.accept)
        self.SetEscapeId(wx.ID_CANCEL)
        layout.Add(controls, 0, wx.EXPAND | wx.ALL, gap)
        self.SetSizerAndFit(layout)
        self.CentreOnParent()
        self.format.SetFocus()

    def accept(self, _event):
        if not self.use_all.IsChecked():
            self.options["additional"] = []
        self.options.update(format=self.format.GetStringSelection().lower(),
                            chapter_mode=CHAPTER_MODES[self.chapters.GetSelection()][0])
        try:
            ConversionOptions.read(self.options).validate()
        except ValueError as error:
            wx.MessageBox(str(error), tr("Check Conversion Options"), wx.OK | wx.ICON_WARNING, self)
            return
        self.EndModal(wx.ID_OK)


class BookFilesMissingDialog(wx.Dialog):
    def __init__(self, parent, groups):
        super().__init__(parent, title=tr("Book Files Are Missing"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.groups = groups
        self.remove_id = wx.NewIdRef()
        gap = self.FromDIP(10)
        layout = wx.BoxSizer(wx.VERTICAL)
        message = wx.StaticText(self, label=(
            tr("DownAudible could not find some files at their saved locations. "
            "Choose a copy to browse for its files or remove its missing entries. "
            "Removing entries keeps the files on disk.")
        ))
        message.Wrap(self.FromDIP(450))
        layout.Add(message, 0, wx.EXPAND | wx.ALL, gap)
        self.copies = wx.ListBox(self, choices=[
            tr("{0} ({1}) · {2} missing · {3}", group.label, group.format, len(group.missing_files), group.location) for group in groups
        ], name=tr("Copies with missing files"), style=wx.LB_SINGLE | wx.LB_HSCROLL)
        if wx.Platform == "__WXMSW__":
            self.copies.SetAccessibleName(tr("Copies with missing files"))
        self.copies.SetSelection(0)
        layout.Add(self.copies, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, gap)
        actions = wx.WrapSizer(wx.HORIZONTAL, flags=wx.REMOVE_LEADING_SPACES)
        locate = wx.Button(self, wx.ID_OK, label=tr("Locate Files…"))
        remove = wx.Button(self, self.remove_id, label=tr("Remove Missing Entries"))
        remove.Bind(wx.EVT_BUTTON, lambda _event: self.EndModal(int(self.remove_id)))
        keep = wx.Button(self, wx.ID_CANCEL, label=tr("Keep for Later"))
        keep.SetDefault()
        self.SetEscapeId(wx.ID_CANCEL)
        for control in (locate, remove, keep):
            actions.Add(control, 0, wx.RIGHT | wx.BOTTOM, self.FromDIP(5))
        layout.Add(actions, 0, wx.EXPAND | wx.ALL, gap)
        self.SetSizer(layout)
        place_window(self, (530, 250), (480, 230))
        self.copies.SetFocus()

    @property
    def selected(self):
        selection = self.copies.GetSelection()
        return self.groups[selection] if 0 <= selection < len(self.groups) else None


class BookFilesDialog(wx.Dialog):
    def __init__(self, frame, book):
        super().__init__(frame, title=tr("Manage Book Files"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.frame, self.book, self.tools = frame, book, frame.book_files
        self.groups = []
        self.missing_review_open = False
        self.seen_missing = set()
        gap = self.FromDIP(10)
        layout = wx.BoxSizer(wx.VERTICAL)
        title = wx.StaticText(self, style=wx.ST_ELLIPSIZE_END)
        title.SetLabelText(book["title"])
        title.SetFont(title.GetFont().Bold())
        title.SetToolTip(book["title"])
        layout.Add(title, 0, wx.EXPAND | wx.ALL, gap)
        self.copies = report_list(self, tr("Saved copies and companion files"),
                                  ((tr("Copy"), 146), (tr("Format"), 70), (tr("Status"), 84), (tr("Size"), 75), (tr("Folder"), 130)),
                                  fill=4, style=wx.LC_SINGLE_SEL)
        self.copies.Bind(wx.EVT_LIST_ITEM_SELECTED, self.show_group)
        self.copies.Bind(wx.EVT_LIST_ITEM_DESELECTED, self.show_group)
        self.copies.Bind(wx.EVT_CONTEXT_MENU, self.action_menu)
        layout.Add(self.copies, 5, wx.EXPAND | wx.LEFT | wx.RIGHT, gap)
        self.summary = wx.StaticText(self, label=tr("Files in the selected copy"))
        layout.Add(self.summary, 0, wx.EXPAND | wx.ALL, gap)
        self.files = report_list(self, tr("Files in the selected copy, in playback order"),
                                  ((tr("File"), 130), (tr("Status"), 84), (tr("Size"), 75), (tr("Modified"), 150)),
                                  fill=0, style=wx.LC_SINGLE_SEL)
        self.files.Bind(wx.EVT_LIST_ITEM_SELECTED, self.refresh_actions)
        self.files.Bind(wx.EVT_LIST_ITEM_DESELECTED, self.refresh_actions)
        self.files.Bind(wx.EVT_LIST_ITEM_ACTIVATED, lambda _event: self.frame.guard(self.open_file))
        self.files.Bind(wx.EVT_CONTEXT_MENU, self.action_menu)
        layout.Add(self.files, 3, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, gap)
        actions = wx.WrapSizer(wx.HORIZONTAL, flags=wx.REMOVE_LEADING_SPACES)
        self.open_button = button(self, tr("Open File"), lambda: self.frame.guard(self.open_file))
        self.reveal = button(self, tr("Show in {0}", tr(FILE_MANAGER)), lambda: self.frame.guard(self.reveal_file))
        self.device = button(self, tr("Copy to Device or Drive…"), lambda: self.frame.guard(self.copy_device))
        self.more = wx.Button(self, label=tr("File Actions"))
        self.more.Bind(wx.EVT_BUTTON, self.action_menu)
        self.link_button = button(self, tr("Link Files…"), lambda: self.frame.guard(self.link))
        close = wx.Button(self, wx.ID_CANCEL, label=tr("Close"))
        self.SetEscapeId(wx.ID_CANCEL)
        for control in (self.open_button, self.reveal, self.device, self.link_button, self.more, close):
            actions.Add(control, 0, wx.RIGHT | wx.BOTTOM, self.FromDIP(5))
        layout.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, gap)
        self.SetSizer(layout)
        place_window(self, (870, 550), (480, 340))
        self.Bind(wx.EVT_ACTIVATE, self.activated)
        self.reload()
        (self.copies if self.groups else self.link_button).SetFocus()

    @property
    def selected(self):
        index = self.copies.GetFirstSelected()
        return self.groups[index] if 0 <= index < len(self.groups) else None

    @property
    def selected_path(self):
        group = self.selected
        if group is None:
            return None
        index = self.files.GetFirstSelected()
        return group.files[index] if 0 <= index < len(group.files) else group.files[0]

    def reload(self):
        identity = self.selected.identity if self.selected else None
        self.copies.Freeze()
        try:
            self.copies.DeleteAllItems()
            self.groups = self.tools.groups(self.book)
            selected = -1
            for item, group in enumerate(self.groups):
                size, _date = details(group.files, group.sizes)
                index = self.copies.InsertItem(item, group.label)
                for column, value in enumerate((group.format, group.status, format_size(size), group.location), 1):
                    self.copies.SetItem(index, column, value)
                if group.identity == identity:
                    selected = index
            if selected >= 0:
                self.copies.Select(selected)
                self.copies.EnsureVisible(selected)
        finally:
            self.copies.Thaw()
        self.show_group()

    def show_group(self, event=None):
        group = self.selected
        self.files.DeleteAllItems()
        if group is None:
            self.summary.SetLabel(tr("Select a copy to see its files.") if self.groups else tr("No known files for this book."))
        else:
            summary = f"{group.label} · {len(group.files)} {tr('file') if len(group.files) == 1 else tr('files')}"
            if group.saved:
                summary += tr(" · Saved {0}", group.saved)
            self.summary.SetLabel(summary)
            missing = set(group.missing_files)
            for item, path in enumerate(group.files):
                size, date = details((path,), group.sizes)
                index = self.files.InsertItem(item, path.name if len(group.files) == 1 else f"{item + 1}. {path.name}")
                if group.available(path):
                    status = tr("Available")
                elif path in missing:
                    status = tr("Missing")
                else:
                    status = tr("Changed") if snapshot(path) is not None else tr("Unavailable")
                for column, value in enumerate((status, format_size(size), date), 1):
                    self.files.SetItem(index, column, value)
            if group.files:
                self.files.Select(0)
        self.refresh_actions()
        if event is not None:
            event.Skip()

    def refresh_actions(self, event=None):
        group, path = self.selected, self.selected_path
        self.open_button.Enable(bool(path and group.available(path)))
        self.reveal.Enable(bool(path and path.parent.is_dir()))
        copy = group if group is not None else preferred_playable(self.groups)
        idle = not self.frame.queue.pending
        self.device.Enable(bool(idle and copy and copy.playable and copy.is_available))
        self.link_button.Enable(idle)
        if event is not None:
            event.Skip()

    def action_menu(self, event):
        group, path = self.selected, self.selected_path
        audio = bool(group and group.is_audio and not group.is_incomplete and group.is_available)
        idle = not self.frame.queue.pending
        actions = (
            (tr("Open File"), self.open_file, self.open_button.IsEnabled()),
            (tr("Play This Copy"), lambda: self.frame.open_file(group.files[0]), audio and group.playable),
            (tr("Show in {0}", tr(FILE_MANAGER)), self.reveal_file, self.reveal.IsEnabled()),
            (tr("Copy Path"), lambda: copy_path([path]), path is not None),
            (tr("Copy All Paths in This Copy"), lambda: copy_path(group.files), group is not None),
            (tr("Edit This Copy…"), self.edit, idle and audio),
            (tr("Convert This Copy…"), self.convert, idle and audio),
            (tr("Locate Files…"), self.locate, bool(idle and group and not group.is_available)),
            (tr("Review Missing Files…"), lambda: self.review_missing(force=True, group=group),
             bool(idle and group and group.missing_files)),
            (tr("Restore from Backup…"), self.restore, bool(group and group.root and idle)),
            (tr("Remove File Link"), self.unlink, bool(idle and group and group.linked)),
            (tr("Move to {0}…", tr(TRASH)), self.recycle, bool(idle and group and can_recycle(
                group, self.frame.data_dir, self.frame.settings))),
            (tr("Refresh Book Files"), lambda: self.review_missing(force=True), True),
        )
        menu = wx.Menu()
        try:
            for label, handler, enabled in actions:
                item = menu.Append(wx.ID_ANY, label)
                item.Enable(enabled)
                menu.Bind(wx.EVT_MENU, lambda _event, handler=handler: self.frame.guard(handler), item)
            control = event.GetEventObject()
            control.PopupMenu(menu)
        finally:
            menu.Destroy()

    def choose_files(self, title):
        with wx.FileDialog(self, title, wildcard=FILE_FILTER,
                           style=wx.FD_OPEN | wx.FD_FILE_MUST_EXIST | wx.FD_MULTIPLE) as dialog:
            return ordered_paths(dialog.GetPaths()) if dialog.ShowModal() == wx.ID_OK else ()

    def open_file(self):
        path, group = self.selected_path, self.selected
        if path and group and group.available(path):
            self.frame.open_file(path)

    def reveal_file(self):
        if path := self.selected_path:
            if path.is_file():
                self.frame.show_file(path)
            elif path.parent.is_dir():
                self.frame.open_file(path.parent)

    def copy_device(self):
        self.frame.archive_tools.copy_to_device([self.book], selected=self.selected, parent=self)

    def edit(self):
        group = self.selected
        if group and group.is_audio and not group.is_incomplete and group.is_available and not self.frame.queue.pending:
            if self.frame.media_views.edit_copy(self.book, group.files, parent=self):
                self.EndModal(wx.ID_OK)

    def convert(self):
        group = self.selected
        if not group or not group.is_audio or group.is_incomplete or not group.is_available or self.frame.queue.pending:
            return
        with BookCopyConversionDialog(self, self.frame) as dialog:
            if dialog.ShowModal() == wx.ID_OK and self.frame.enqueue_book_conversion(self.book, group, dialog.options):
                self.EndModal(wx.ID_OK)

    def link(self):
        if files := self.choose_files(tr("Link Existing Book Files")):
            self.tools.link(self.book, files)
            self.reload()

    def locate(self, group=None):
        group = group or self.selected
        if group and (files := self.choose_files(tr("Locate Missing Book Files"))):
            self.tools.locate(self.book, group, files)
            self.reload()

    def activated(self, event):
        event.Skip()
        if event.GetActive() and self.IsModal() and not self.missing_review_open:
            wx.CallAfter(self.review_missing)

    def review_missing(self, force=False, group=None):
        if not self or not self.IsModal() or self.missing_review_open:
            return
        self.reload()
        if self.frame.queue.pending:
            return
        groups, active = [], set()
        for item in self.groups:
            missing = item.missing_files
            token = item.identity, missing
            if not missing:
                continue
            active.add(token)
            if (group is None or item.identity == group.identity) and (force or token not in self.seen_missing):
                groups.append(item)
                self.seen_missing.add(token)
        self.seen_missing.intersection_update(active)
        if not groups:
            return
        self.missing_review_open = True
        try:
            with BookFilesMissingDialog(self, groups) as dialog:
                choice = dialog.ShowModal()
                selected = dialog.selected
                if selected is None:
                    return
                if choice == wx.ID_OK:
                    self.frame.guard(self.locate, selected)
                elif choice == int(dialog.remove_id):
                    changed = self.frame.guard(self.tools.remove_missing, self.book, selected)
                    if changed is False:
                        self.frame.set_status(tr("The saved files are available again."))
                    self.reload()
        finally:
            self.missing_review_open = False

    def restore(self):
        if group := self.selected:
            self.tools.restore(self.book, group, self)
            self.reload()

    def unlink(self):
        if group := self.selected:
            self.tools.unlink(self.book, group)
            self.reload()

    def recycle(self):
        group = self.selected
        if not group or self.frame.queue.pending or not can_recycle(group, self.frame.data_dir, self.frame.settings):
            return
        message = tr("Move {0} files from this copy to the {1}?", len(group.files), tr(TRASH))
        if last_backup(group, self.groups):
            message += tr("\n\nThis is the last complete audio copy tracked for this book.")
        with wx.MessageDialog(self, message, tr("Move Book Files to the {0}", tr(TRASH)),
                              wx.YES_NO | wx.NO_DEFAULT | wx.ICON_WARNING) as dialog:
            dialog.SetYesNoLabels(tr("Move to {0}", tr(TRASH)), tr("Cancel"))
            if dialog.ShowModal() != wx.ID_YES:
                return
        try:
            self.tools.ensure_idle()
            recycle_group(group, self.frame.data_dir, self.frame.settings, recycle_source)
            self.tools.changed(tr("Book files moved to the {0}.", tr(TRASH)))
        finally:
            self.reload()
