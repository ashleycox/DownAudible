"""Native dialogs for moving, repairing and copying an audiobook archive."""

from collections import defaultdict
from pathlib import Path
from threading import Event, Thread

import wx

from .localization import tr
from .archive import recorded_file
from .audible_dialogs import button
from .book_files import archive_receipts, inventories, preferred_playable
from .jobs import stable_id
from .library_catalog import profile_id
from .portable_archive import (
    AudioGroup, Extra, INDEX_NAME, Member, PLAYABLE, Title, check_cancel,
    contained_path, load_index, perform_copies, prepare_player, prepare_repair, save_index, verified_receipts,
)
from .state import read_json, write_json


def count_label(count, noun):
    return f"{count} {noun if count == 1 else noun + 's'}"


class ArchiveTools:
    def __init__(self, frame):
        self.frame = frame

    def idle(self):
        if not self.frame.queue.pending:
            return True
        self.frame.error(tr("Wait for the current transfers to finish before working with the archive."))
        return False

    def choose_folder(self, caption, *, parent=None):
        with wx.DirDialog(parent or self.frame, caption, style=wx.DD_DIR_MUST_EXIST) as dialog:
            return Path(dialog.GetPath()).resolve() if dialog.ShowModal() == wx.ID_OK else None

    def run(self, title, work, *, parent=None, cancellable=True):
        """Run disk I/O off the GUI thread while keeping the archive commands modal."""
        cancelled, result, error = Event(), [], []
        with wx.Dialog(parent or self.frame, title=title) as dialog:
            layout = wx.BoxSizer(wx.VERTICAL)
            message = wx.StaticText(dialog, label=tr("Working with archive files…"))
            layout.Add(message, 0, wx.ALL, dialog.FromDIP(16))
            cancel = wx.Button(dialog, wx.ID_CANCEL, label=tr("Cancel"))
            layout.Add(cancel, 0, wx.ALIGN_RIGHT | wx.ALL, dialog.FromDIP(12))

            cancel.Show(cancellable)
            def stop(event):
                if not cancellable:
                    if event.CanVeto():
                        event.Veto()
                    return
                cancelled.set()
                cancel.Disable()
                message.SetLabel(tr("Stopping after the current file…"))
                dialog.Layout()
                if event.GetEventType() == wx.EVT_CLOSE.typeId and event.CanVeto():
                    event.Veto()

            def worker():
                try:
                    result.append(work(cancelled))
                except (OSError, ValueError, RuntimeError) as failure:
                    error.append(failure)
                finally:
                    wx.CallAfter(dialog.EndModal, wx.ID_OK)

            dialog.Bind(wx.EVT_CLOSE, stop)
            cancel.Bind(wx.EVT_BUTTON, stop)
            dialog.SetSizerAndFit(layout)
            dialog.CentreOnParent()
            thread = Thread(target=worker, daemon=True, name=title)
            wx.CallAfter(thread.start)
            dialog.ShowModal()
        if error and not isinstance(error[0], InterruptedError):
            self.frame.error(str(error[0]), title)
        return result[0] if result and not cancelled.is_set() else None

    def review(self, title, summary, rows, action, *, parent=None):
        with wx.Dialog(parent or self.frame, title=title, style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER) as dialog:
            layout = wx.BoxSizer(wx.VERTICAL)
            layout.Add(wx.StaticText(dialog, label=summary), 0, wx.ALL, dialog.FromDIP(12))
            text = wx.TextCtrl(dialog, value="\n".join(rows), style=wx.TE_MULTILINE | wx.TE_READONLY,
                               name=tr("Archive operation details"))
            layout.Add(text, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, dialog.FromDIP(12))
            buttons = dialog.CreateStdDialogButtonSizer(wx.OK | wx.CANCEL)
            dialog.FindWindowById(wx.ID_OK).SetLabel(action)
            layout.Add(buttons, 0, wx.EXPAND | wx.ALL, dialog.FromDIP(12))
            dialog.SetSizer(layout)
            from .dialog_layout import place_window
            place_window(dialog, (720, 460), (350, 280))
            return dialog.ShowModal() == wx.ID_OK

    def export_index(self):
        if not self.idle():
            return
        root = self.frame.selected_archive_root()
        if not root.is_dir():
            self.frame.error(tr("Choose an existing archive folder in Files settings."))
            return
        with wx.MessageDialog(self.frame, tr("Update the index in {0} for the current account. Including checksums reads each file being added or updated.", root),
                              tr("Export Archive Index"), wx.YES_NO | wx.CANCEL | wx.ICON_INFORMATION) as dialog:
            dialog.SetYesNoCancelLabels(tr("Include Checksums"), tr("Skip Checksums"), tr("Cancel"))
            choice = dialog.ShowModal()
        if choice not in (wx.ID_YES, wx.ID_NO):
            return
        account = self.frame.library.active_account
        if not account:
            self.frame.error(tr("Select the account whose archive you want to index."))
            return
        account_id, marketplace = account["id"], account["marketplace"]
        catalog = self.frame.library.catalogue.get(account_id) or {}
        books = {book["asin"]: book for book in catalog.get("books", ())}
        books.update({book["asin"]: book for book in self.frame.library.books
                      if profile_id(book, account_id) == account_id})
        matches = {asin: self.frame.match_paths(book) for asin, book in books.items()}
        result = self.run(tr("Export Archive Index"), lambda cancel: self.export_data(
            root, account_id, marketplace, books, matches, choice == wx.ID_YES, cancel
        ))
        if result is not None:
            self.frame.set_status(tr("Indexed {0}. Saved {1} in the archive.", count_label(result, 'book'), INDEX_NAME))

    def export_data(self, root, account_id, marketplace, books, matches, hashes, cancel):
        files_by_book = defaultdict(list)
        for receipt in archive_receipts(self.frame.data_dir):
            check_cancel(cancel)
            if receipt.get("account_id") == account_id and receipt.get("root") and Path(receipt["root"]).resolve() == root:
                asin = receipt.get("asin")
                if isinstance(asin, str) and isinstance(receipt.get("groups"), dict):
                    groups = receipt["groups"]
                    if receipt.get("complete_backup") is False:
                        groups = {name: files for name, files in groups.items() if name != "conversion"}
                    files_by_book[asin].append((groups, receipt.get("sizes", {})))
        result, cache = [], {}

        def members(paths, sizes):
            result = []
            for path in paths:
                if not isinstance(path, str):
                    return []
                check_cancel(cancel)
                url = Path(path)
                if not recorded_file(url, sizes if isinstance(sizes, dict) else {}):
                    return []
                if url not in cache:
                    cache[url] = Member.capture(root, url, hashes, cancel)
                if cache[url] is None:
                    return []
                result.append(cache[url])
            return result

        for asin in sorted(set(books) | set(files_by_book)):
            groups, extras, seen = [], [], set()
            rows = files_by_book[asin] + [({"matched": [str(file) for file in matches.get(asin, ())]}, {})]
            for paths_by_group, sizes in rows:
                for name, paths in paths_by_group.items():
                    if not isinstance(paths, list) or not (files := members(paths, sizes)):
                        continue
                    identity = (name, tuple(file.path for file in files))
                    if identity in seen:
                        continue
                    seen.add(identity)
                    if name in ("audio", "conversion", "matched"):
                        groups.append(AudioGroup({"audio": "original", "conversion": "converted"}.get(name, "matched"), files))
                    elif name in ("pdf", "chapters", "annotations") or name == "cover" or name.startswith("cover-"):
                        role = "cover" if name.startswith("cover-") else name
                        extras.extend(Extra(role, name, file) for file in files)
            if groups or extras:
                book = books.get(asin, {})
                result.append(Title(asin, book.get("title") or asin, book.get("authors") or [], marketplace, groups, extras))
        check_cancel(cancel)
        save_index(root, result)
        return len(result)

    def open_archive(self):
        if not (root := self.choose_folder(tr("Open Archive"))):
            return
        books = self.run(tr("Open Archive"), lambda cancel: load_index(root))
        if books is None:
            return
        with ArchiveBrowser(self, root, books) as dialog:
            dialog.ShowModal()

    def attach(self, root, books, parent):
        if not self.idle() or not (account := self.frame.library.active_account):
            return
        selected = [book for book in books if book.marketplace == account["marketplace"]]
        if not selected:
            self.frame.error(tr("This archive has no books from the selected account’s marketplace."))
            return
        if wx.MessageBox(tr("Use this folder for downloads and link books with verified files to {0}?", account['name']),
                         tr("Use Archive With Library"), wx.YES_NO | wx.NO_DEFAULT | wx.ICON_QUESTION, parent) != wx.YES:
            return
        receipts = self.run(tr("Check Archive Files"), lambda cancel: verified_receipts(root, account["id"], selected, cancel))
        if receipts is None:
            return
        if not receipts:
            self.frame.error(tr("No complete audio copies or companion files match this archive index."))
            return
        path = self.frame.data_dir / "Receipts" / f"portable-{stable_id(str(root), account['id'])}.json"
        previous = self.frame.settings["archive_root"]
        previous_receipt = read_json(path)
        try:
            write_json(path, {"portable_receipts": receipts})
            self.frame.settings["archive_root"] = str(root)
            self.frame.save_settings()
        except (OSError, ValueError) as error:
            self.frame.settings["archive_root"] = previous
            message = str(error)
            try:
                if previous_receipt is None:
                    path.unlink(missing_ok=True)
                else:
                    write_json(path, previous_receipt)
            except OSError as rollback:
                message += tr("\nCould not restore the previous receipt. {0}", rollback)
            self.frame.error(message, tr("Could Not Open Archive"))
            return
        self.frame.recheck_saved_files()
        count = len({receipt['asin'] for receipt in receipts})
        self.frame.set_status(tr("Opened the archive and linked {0} to {1}.", count_label(count, 'book'), account['name']))
        parent.EndModal(wx.ID_OK)

    def repair_from_backup(self):
        if not self.idle() or not (backup := self.choose_folder(tr("Choose Backup Archive"))):
            return
        destination = self.frame.selected_archive_root()
        plan = self.run(tr("Check Backup Archive"), lambda cancel: prepare_repair(
            backup, destination, load_index(backup), cancel
        ))
        if plan is None:
            return
        self.confirm_copies(tr("Repair from Backup"), tr("Restore Files"), destination, plan, repair=True)

    def confirm_copies(self, title, action, destination, plan, *, repair=False, parent=None):
        copies, skipped = plan
        if not copies and not skipped:
            wx.MessageBox(tr("The destination already has these files."), title, wx.OK | wx.ICON_INFORMATION, parent or self.frame)
            return
        rows = []
        for item in copies:
            label = tr("Preserve damaged file and restore") if item.current_checksum else tr("Copy")
            rows.append(f"{label}  {item.destination.relative_to(destination)}")
        rows.extend(tr("Skipped  {0}", reason) for reason in skipped)
        if not copies:
            action = tr("Close")
        if self.review(title, tr("{0} to copy. {1} skipped.", count_label(len(copies), 'file'), len(skipped)), rows, action,
                       parent=parent) and copies:
            result = self.run(title, lambda cancel: perform_copies(copies, destination, cancel), parent=parent)
            if result is not None:
                self.frame.set_status(tr("Copied {0}.", count_label(result, 'file')))
            if repair:
                self.frame.recheck_saved_files()

    def copy_to_device(self, books, *, selected=None, parent=None):
        if not self.idle() or not (destination := self.choose_folder(tr("Choose Device, Drive or Folder"), parent=parent)):
            return
        identities = [(profile_id(book, self.frame.library.active_account_id), book["asin"]) for book in books]
        available = inventories(self.frame.data_dir, self.frame.settings, identities) if selected is None else {}
        sources = []
        for book, identity in zip(books, identities, strict=True):
            group = selected if selected is not None else preferred_playable(available[identity])
            playable = group.files if group and group.playable and group.is_available else []
            sources.append((book["asin"], book["title"], book.get("authors") or [], playable))
        self.copy_sources(destination, sources, parent=parent)

    def copy_sources(self, destination, sources, *, parent=None):
        plan = self.run(tr("Check Device or Drive"), lambda cancel: prepare_player(destination, sources, cancel), parent=parent)
        if plan is not None:
            self.confirm_copies(tr("Copy to Device or Drive"), tr("Copy Files"), destination, plan, parent=parent)


class ArchiveBrowser(wx.Dialog):
    def __init__(self, tools, root, books):
        super().__init__(tools.frame, title=tr("Open Archive"), style=wx.DEFAULT_DIALOG_STYLE | wx.RESIZE_BORDER)
        self.tools, self.root, self.books = tools, root, books
        layout = wx.BoxSizer(wx.VERTICAL)
        count = len(books)
        label = tr("1 indexed audiobook") if count == 1 else tr("{0} indexed audiobooks", count)
        layout.Add(wx.StaticText(self, label=label), 0, wx.ALL, self.FromDIP(12))
        self.titles = wx.ListBox(self, choices=[book.title for book in books], name=tr("Archived audiobooks"))
        if books:
            self.titles.SetSelection(0)
        layout.Add(self.titles, 1, wx.EXPAND | wx.LEFT | wx.RIGHT, self.FromDIP(12))
        self.files = wx.TextCtrl(self, style=wx.TE_MULTILINE | wx.TE_READONLY, name=tr("Indexed files"))
        layout.Add(self.files, 1, wx.EXPAND | wx.ALL, self.FromDIP(12))
        row = wx.WrapSizer(wx.HORIZONTAL, flags=wx.REMOVE_LEADING_SPACES)
        row.Add(button(self, tr("Open Audio"), self.play), 0, wx.RIGHT, self.FromDIP(6))
        attach = button(self, tr("Use With Library…"), lambda: tools.attach(root, books, self))
        attach.Enable(bool(tools.frame.library.active_account))
        row.Add(attach, 0, wx.RIGHT, self.FromDIP(6))
        row.Add(button(self, tr("Close"), lambda: self.EndModal(wx.ID_CANCEL)))
        layout.Add(row, 0, wx.EXPAND | wx.LEFT | wx.RIGHT | wx.BOTTOM, self.FromDIP(12))
        self.SetSizer(layout)
        from .dialog_layout import place_window
        place_window(self, (720, 530), (360, 320))
        self.titles.Bind(wx.EVT_LISTBOX, lambda event: self.show_files())
        self.titles.Bind(wx.EVT_LISTBOX_DCLICK, lambda event: self.play())
        self.show_files()

    def show_files(self):
        index = self.titles.GetSelection()
        if index != wx.NOT_FOUND:
            book = self.books[index]
            self.files.SetValue("\n".join(
                member.path + ("" if self.available(member) else tr(" (missing or changed)"))
                for member in book.members
            ))

    def available(self, member):
        try:
            path = contained_path(self.root, member.path)
            return path if recorded_file(path, {str(path): member.bytes}) else None
        except (OSError, ValueError):
            return None

    def play(self):
        index = self.titles.GetSelection()
        if index == wx.NOT_FOUND:
            return
        for group in self.books[index].audio:
            paths = [self.available(member) for member in group.files]
            if all(path and path.suffix.lower() in PLAYABLE for path in paths):
                self.tools.frame.open_file(paths[0])
                return
        self.tools.frame.error(tr("This title has no complete playable copy."))
