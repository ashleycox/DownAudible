"""Native dialogs for local library rules and pending backups."""

import wx

from .localization import tr
from .audible_dialogs import button
from .dialog_layout import place_window
from .library_catalog import HIDDEN_BOOKS
from .report_list import report_list


def book_rule_action(key, count, *, enabled=True, multiple_selection=False):
    if key == HIDDEN_BOOKS:
        if enabled:
            return tr("Hide Book") if count == 1 else tr("Hide {0} Books", f'{count:,}')
        return tr("Unhide") if count == 1 else tr("Unhide {0} Books", f'{count:,}')
    if count == 1:
        return tr("Ignore 1 Book") if multiple_selection else tr("Ignore Downloads")
    return tr("Ignore {0} Books", f'{count:,}')


def book_rule_dialog(parent, key, books):
    count = len(books)
    title = book_rule_action(key, count)
    subject = f'“{books[0].get("title") or books[0]["asin"]}”' if count == 1 else tr("{0} books", f'{count:,}')
    if key == HIDDEN_BOOKS:
        question = tr("Hide {0} from the Library?", subject)
        effect = tr("To see hidden books again, choose the Hidden Titles filter and select Unhide.")
    else:
        question = tr("Ignore downloads for {0}?", subject)
        target = tr("this book") if count == 1 else tr("these books")
        effect = tr("Future audio downloads skip {0}. Clear the check mark in the book menu to include {1} again.", target, target)
    dialog = wx.Dialog(parent, title=title, style=wx.DEFAULT_DIALOG_STYLE)
    margin = dialog.FromDIP(12)
    layout = wx.BoxSizer(wx.VERTICAL)
    message = wx.StaticText(dialog, label=f"{question}\n\n{effect}")
    message.Wrap(dialog.FromDIP(390))
    layout.Add(message, 0, wx.EXPAND | wx.ALL, margin)
    remember = wx.CheckBox(dialog, label=tr("Don't ask again"))
    layout.Add(remember, 0, wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
    controls = dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
    dialog.FindWindow(wx.ID_OK).SetLabel(title)
    cancel = dialog.FindWindow(wx.ID_CANCEL)
    cancel.SetDefault()
    layout.Add(controls, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
    dialog.SetSizerAndFit(layout)
    dialog.CentreOnParent()
    cancel.SetFocus()
    return dialog, remember


def confirm_book_rule(parent, key, books):
    dialog, remember = book_rule_dialog(parent, key, books)
    with dialog:
        return dialog.ShowModal() == wx.ID_OK, remember.IsChecked()


def selected_entries(control, entries):
    selected = []
    index = control.GetFirstSelected()
    while index != wx.NOT_FOUND:
        selected.append(entries[index])
        index = control.GetNextSelected(index)
    return selected


class PendingBackupsDialog(wx.Dialog):
    def __init__(self, parent, library):
        super().__init__(parent, title=tr("Download New Titles"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.library = library
        margin = self.FromDIP(10)
        layout = wx.BoxSizer(wx.VERTICAL)
        self.summary = wx.StaticText(self)
        layout.Add(self.summary, 0, wx.EXPAND | wx.ALL, margin)
        self.entries = []
        self.rows = report_list(self, tr("Titles awaiting backup"), ((tr("Title"), 270), (tr("Account"), 150), (tr("Status"), 170)), fill=0)
        self.rows.Bind(wx.EVT_LIST_ITEM_SELECTED, self.update_actions)
        self.rows.Bind(wx.EVT_LIST_ITEM_DESELECTED, self.update_actions)
        layout.Add(self.rows, 1, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
        actions = wx.WrapSizer(wx.HORIZONTAL, 0)
        self.dismiss_titles = button(self, tr("Dismiss Selected"), self.dismiss_selected)
        actions.Add(self.dismiss_titles, 0, wx.RIGHT, margin)
        actions.AddStretchSpacer()
        self.download = button(self, tr("Download Selected"), self.download_selected)
        actions.Add(self.download, 0, wx.RIGHT, margin)
        close = button(self, tr("Close"), lambda: self.EndModal(wx.ID_CLOSE))
        self.SetEscapeId(close.GetId())
        close.SetDefault()
        actions.Add(close)
        layout.Add(actions, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, margin)
        self.SetSizer(layout)
        place_window(self, (670, 420), (445, 290))
        self.populate()
        (self.rows if self.entries else close).SetFocus()

    def populate(self):
        self.rows.DeleteAllItems()
        self.entries = self.library.pending_backup_entries()
        for entry in self.entries:
            index = self.rows.InsertItem(self.rows.GetItemCount(), entry["title"])
            self.rows.SetItem(index, 1, entry["accountName"])
            self.rows.SetItem(index, 2, entry["status"])
            if entry["ready"]:
                self.rows.Select(index)
        self.summary.SetLabel(tr("Review the new titles and which ones you want to back up.")
                              if self.entries else tr("No new titles are waiting to be backed up."))
        self.update_actions()
        self.Layout()

    def update_actions(self, _event=None):
        selected = selected_entries(self.rows, self.entries)
        self.dismiss_titles.Enable(bool(selected))
        self.download.Enable(not self.library.frame.queue.pending and any(item["ready"] for item in selected))

    def dismiss_selected(self):
        selected = selected_entries(self.rows, self.entries)
        self.library.frame.guard(lambda: self.library.dismiss_pending_backups(selected))
        self.populate()

    def download_selected(self):
        selected = selected_entries(self.rows, self.entries)
        if self.library.frame.guard(lambda: self.library.queue_pending_backups(selected)):
            self.EndModal(wx.ID_OK)
        else:
            self.populate()
