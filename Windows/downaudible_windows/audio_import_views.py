"""Review suggestions before linking, copying or moving any files."""
from copy import deepcopy
from threading import Thread

import wx

from .localization import tr
from .archive import ArchiveLayout
from .audio_import import apply, discover


class ReviewDialog(wx.Dialog):
    ACTIONS = ("Copy", "Move", "Link in Place")

    def __init__(self, frame, choices, books, layout):
        super().__init__(frame, title=tr("Review Audiobooks"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.choices, self.books, self.layout = choices, books, layout
        self.asins = [None] + list(books)
        box = wx.BoxSizer(wx.VERTICAL)
        self.action = wx.RadioBox(self, label=tr("Selected files"), choices=[tr(action) for action in self.ACTIONS])
        self.list = wx.CheckListBox(self, name=tr("Audiobooks to import"),
                                    choices=[f"{c.files[0].path.name} — {tr(c.reason)}" if len(c.files) == 1 else
                                             tr("{0} ({1} files) — {2}", c.files[0].path.name, len(c.files), tr(c.reason)) for c in choices])
        self.picker = wx.Choice(self, name=tr("Match"), choices=[tr("Skip")] + [
            f"{book['title']} — {', '.join(book.get('authors', []))} ({asin})" for asin, book in books.items()])
        self.preview = wx.TextCtrl(self, name=tr("File locations"), style=wx.TE_READONLY | wx.TE_MULTILINE)
        buttons = self.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
        self.ok = self.FindWindowById(wx.ID_OK)
        self.ok.SetLabel(tr("Import Selected"))
        for control, stretch in ((self.action, 0), (self.list, 2), (wx.StaticText(self, label=tr("Match")), 0),
                                 (self.picker, 0), (self.preview, 1), (buttons, 0)):
            box.Add(control, stretch, wx.ALL | wx.EXPAND, self.FromDIP(6))
        for i, choice in enumerate(choices):
            self.list.Check(i, choice.selected)
        self.list.SetSelection(0)
        self.list.Bind(wx.EVT_LISTBOX, self.update_selection)
        self.list.Bind(wx.EVT_CHECKLISTBOX, self.check)
        self.picker.Bind(wx.EVT_CHOICE, self.match)
        self.action.Bind(wx.EVT_RADIOBOX, self.update_selection)
        self.SetSizer(box)
        self.SetSize(self.FromDIP((720, 540)))
        self.CentreOnParent()
        self.update_selection()

    def match(self, event):
        index = self.list.GetSelection()
        choice = self.choices[index]
        choice.asin = self.asins[event.GetSelection()]
        choice.selected = bool(choice.asin)
        self.list.Check(index, choice.selected)
        self.update_selection()

    def check(self, event):
        index = event.GetInt()
        self.list.SetSelection(index)
        choice = self.choices[index]
        choice.selected = bool(self.list.IsChecked(index) and choice.asin and not choice.incomplete)
        self.list.Check(index, choice.selected)
        self.update_selection()

    def update_selection(self, event=None):
        choice = self.choices[self.list.GetSelection()]
        self.picker.SetSelection(self.asins.index(choice.asin))
        self.picker.Enable(not choice.incomplete)
        paths = [file.path for file in choice.files]
        if choice.asin and self.ACTIONS[self.action.GetSelection()] != "Link in Place":
            try:
                paths = choice.destinations(self.layout, self.books[choice.asin])
            except ValueError as error:
                paths = [error]
        self.preview.SetValue(str(choice.files[0].path) + "\n" + "\n".join(map(str, paths)))
        self.ok.Enable(any(c.selected for c in self.choices))


def can_review(frame):
    return (not frame.library.all_accounts and bool(frame.library.books) and not frame.queue.pending
            and not getattr(frame, "_review_open", False) and not getattr(frame, "_moving", False)
            and not getattr(frame.library, "_refresh_request", None))


def review(frame, *, folder=None, automatic=False, parent=None):
    if frame._closed or (frame.demo and automatic) or (not automatic and not frame.writable_library()):
        return

    def report(message):
        frame.set_status(message)
        if parent is not None:
            wx.MessageBox(message, tr("Re-scan Files for Changes"), wx.OK | wx.ICON_INFORMATION, parent)

    if not can_review(frame) or (automatic and wx.GetActiveWindow() != frame):
        if not automatic:
            report(tr("Select one loaded account and wait for transfers and library refreshes to finish before scanning."))
        return
    settings = deepcopy(frame.settings)
    layout = ArchiveLayout.from_settings(settings)
    if not automatic and folder is None:
        frame.recheck_saved_files()
    folder = folder or layout.root
    owner = frame.library.active_account_id
    books = {book["asin"]: book for book in frame.library.books}
    frame._review_open = True

    def scan(cancel=None):
        return discover(frame.tools, folder, frame.data_dir, settings, owner, list(books.values()), automatic, cancel)

    def finish(choices):
        try:
            if (frame._closed or frame.library.active_account_id != owner or frame.queue.pending
                    or frame.library.all_accounts or frame.settings["archive_root"] != settings["archive_root"]):
                return
            if not choices:
                if not automatic and choices is not None:
                    report(tr("No unrecognised audiobook files were found."))
                return
            reviewed = frame.settings.setdefault("reviewed_files", {}).setdefault(owner, {})
            for choice in choices:
                reviewed.update({str(f.path): r for f, r in zip(choice.files, choice.revisions)})
            frame.save_settings()
            with ReviewDialog(parent or frame, choices, books, layout) as dialog:
                if dialog.ShowModal() != wx.ID_OK:
                    return
                action = dialog.ACTIONS[dialog.action.GetSelection()]

            def import_selected(cancel):
                for choice in choices:
                    if choice.selected:
                        apply(frame.data_dir, owner, layout, choice, books[choice.asin], action, cancel, frame.save_library, frame.library.client)
                return True

            if frame.archive_tools.run(tr("Import Audiobooks"), import_selected, parent=parent):
                frame.set_status(tr("Import complete."))
            frame.save_library()
            frame.recheck_saved_files()
        except (OSError, ValueError) as exc:
            frame.error(str(exc), tr("Could Not Review Audiobooks"))
        finally:
            frame._review_open = False

    def background():
        try:
            result = scan()
        except (OSError, ValueError, RuntimeError):
            result = None
        wx.CallAfter(finish, result)

    if automatic:
        if folder.is_dir():
            Thread(target=background, daemon=True, name=tr("Discover audiobooks")).start()
        else:
            frame._review_open = False
    else:
        finish(frame.archive_tools.run(tr("Scan Audiobooks"), scan, parent=parent))
