"""File inventory, change notifications and folder matching for the main window."""

from pathlib import Path
from threading import Thread

import wx

from .localization import tr
from .archive import match_books, recorded_file
from .audio_import_views import review
from .library_catalog import profile_id


class ArchiveFiles:
    def receipt_audio_paths(self, book):
        return [file for copy in self.archived_audio_copies(book) if copy.is_complete() for file in copy.files]

    def selected_archive_root(self):
        configured = self.settings["archive_root"]
        cached = getattr(self, "_selected_archive_root", None)
        if cached is None or cached[0] != configured:
            cached = self._selected_archive_root = configured, Path(configured).resolve()
        return cached[1]

    def archived_audio_copies(self, book, *, root=None):
        if root is None:
            root = self.selected_archive_root()
        account = profile_id(book, self.settings.get("audible_account"))
        return self._receipts.get((root, account, book["asin"]), ())

    def archive_verification_matches(self, books, *, root=None):
        if root is None:
            root = self.selected_archive_root()
        groups = {}
        sizes = {}
        for book in books:
            matched = self.match_paths(book) or self.linked_audio_paths(book)
            copies = self.archived_audio_copies(book, root=root)
            groups[book["asin"]] = [*([matched] if matched else []), *(list(copy.files) for copy in copies)]
            for copy in copies:
                sizes.update(copy.sizes)
        return groups, sizes

    def files_for_book(self, book):
        return list(dict.fromkeys(self.matched_files(book) + self.receipt_audio_paths(book)))

    def matched_files(self, book):
        files = self.match_paths(book)
        return files if files and all(recorded_file(path, {}) for path in files) else self.linked_audio_paths(book)

    def linked_audio_paths(self, book):
        owner = profile_id(book, self.settings.get("audible_account"))
        copies = getattr(self, "_linked_book_files", {}).get((owner, book["asin"]), ())
        return next((list(copy.files) for copy in copies if copy.is_complete()), [])

    def missing_output_files(self, book):
        archived = {path for copy in self.archived_audio_copies(book) for path in copy.missing_files()}
        matched = {path for path in self.match_paths(book) if not recorded_file(path, {})}
        return sorted(archived | matched, key=lambda path: str(path).casefold())

    def match_paths(self, book):
        account = profile_id(book, self.settings.get("audible_account"))
        explicit = self.settings["matches"].get(account, {})
        automatic = self.settings.get("automatic_matches", {}).get(account, {})
        return [Path(value) for value in explicit.get(book["asin"], automatic.get(book["asin"], []))]

    def archive_matches(self, books=None):
        books = self.library.books if books is None else books
        return {book["asin"]: list(dict.fromkeys(self.matched_files(book) + self.receipt_audio_paths(book)))
                for book in books}

    def status_for(self, book):
        copies = self.archived_audio_copies(book)
        if any(copy.is_complete() for copy in copies):
            return "Downloaded"
        if self.matched_files(book):
            return "Matched"
        if self.has_incomplete_download(book):
            return "Incomplete"
        if copies or self.match_paths(book):
            return "Files missing"
        if self.demo:
            demo_status = {"DEMO000001": "Downloaded", "DEMO000003": "Matched", "DEMO000004": "Files missing"}.get(book["asin"])
            if demo_status:
                return demo_status
        return "Not downloaded" if book.get("isDownloadable", True) else "Unavailable"

    def has_incomplete_download(self, book):
        runner = getattr(self, "runner", None)
        if runner is None:
            return False
        return runner.has_partial({"kind": "Download", "book": book,
                                   "account_id": profile_id(book, self.settings.get("audible_account"))}, self.settings)

    def library_transfers(self):
        queue = getattr(self, "queue", None)
        current = queue.snapshot()["current"] if queue and queue.pending else None
        if not current:
            return {}
        statuses = {"Running": "In progress", "Waiting": "Queued"}
        return {(job.get("account_id"), job["book"]["asin"]): statuses[job["status"]] for job in current["jobs"]
                if job["kind"] == "Download" and job["status"] in statuses and job.get("options", {}).get("downloadAudio")}

    def _load_receipts(self):
        from .book_files import receipt_index
        self._receipts, self._pdf_receipts, self._linked_book_files = receipt_index(self.data_dir)

    def activation_changed(self, event):
        event.Skip()
        if event.GetActive() and self._review_due and not self._closed:
            self._review_due = False
            wx.CallAfter(review, self, automatic=True)

    def monitor_files(self, event=None):
        if self._moving or self._closed or self._maintenance or (self.store and self.store.read_only):
            return
        if self.store and not self.demo:
            self.background.tick()
        roots = tuple(filter(None, (self.settings["archive_root"], self.matched_folder())))
        if not self.background.monitor.changed(roots):
            return
        if self.store:
            try:
                self.store.verify()
                self._load_receipts()
                self.library.render()
            except (OSError, ValueError):
                self.set_status(tr("Library unavailable. Reconnect the drive or use File > Choose Library."))
                return
        self.scan_archive()
        if wx.GetActiveWindow() == self:
            review(self, automatic=True)
        else:
            self._review_due = True

    def import_folder(self):
        folder = self.archive_tools.choose_folder(tr("Import Audiobooks from Folder"))
        if folder:
            review(self, folder=folder)

    def matched_folder(self):
        if self.library.all_accounts:
            return None
        path = self.settings["match_folders"].get(self.library.active_account_id)
        return Path(path) if path else None

    def scan_archive(self, *, deliberate=False, on_complete=None):
        if self._closed:
            return
        if on_complete is not None:
            self._index_callbacks.append(on_complete)
        if self._index_pending:
            return
        directory = self.matched_folder()
        if not self.library.books or directory is None:
            self._complete_match_scan()
            return
        self._index_pending = True
        self._index_generation += 1
        generation = self._index_generation
        account = self.library.active_account_id
        books = self.library.books.copy()
        if deliberate:
            self.set_status(tr("Matching audio files…"))

        def index_files():
            try:
                matching = match_books(books, self.tools.scan(directory)) if directory.is_dir() else None
            except (OSError, ValueError):
                matching = None
            wx.CallAfter(self._receive_folder_matches, account, directory, generation, matching, deliberate)

        Thread(target=index_files, daemon=True, name=tr("Archive index")).start()

    def match_files(self, books):
        account = self.library.active_account_id
        if not account:
            return
        if self.library.all_accounts or any(profile_id(book, account) != account for book in books):
            self.set_status(tr("Choose the book’s account in Library before matching audio."))
            return
        if len(books) != 1:
            return
        with wx.FileDialog(self, tr("Match to Audio Files"), wildcard=tr("Audiobooks") + " (*.m4b;*.m4a;*.mp3;*.aax;*.aaxc;*.aa)|*.m4b;*.m4a;*.mp3;*.aax;*.aaxc;*.aa",
                           style=wx.FD_OPEN | wx.FD_FILE_MUST_EXIST | wx.FD_MULTIPLE) as dialog:
            if dialog.ShowModal() != wx.ID_OK:
                return
            paths = sorted(dialog.GetPaths(), key=lambda value: Path(value).name.casefold())
            self.settings["matches"].setdefault(account, {})[books[0]["asin"]] = paths
            self.save_settings()
            self.library.render()
            self.set_status(tr("Matched one audiobook."))
            return

    def _invalidate_match_scan(self):
        self._index_generation += 1
        self._index_pending = False

    def _receive_folder_matches(self, account, directory, generation, matching, deliberate):
        if self._closed or generation != self._index_generation:
            return
        self._index_pending = False
        if self.library.active_account_id != account or self.matched_folder() != directory:
            self.scan_archive()
            return
        if matching is None:
            if deliberate:
                self.set_status(tr("Could not scan the matched folder. Check that it is available."))
            self._complete_match_scan()
            return
        automatic = self.settings.setdefault("automatic_matches", {})
        normalized = {asin: [str(path) for path in files] for asin, files in matching.items()}
        if automatic.get(account) != normalized:
            previous = automatic.get(account)
            automatic[account] = normalized
            try:
                self.save_settings()
            except OSError as error:
                if previous is None:
                    automatic.pop(account, None)
                else:
                    automatic[account] = previous
                self.error(str(error), tr("Could Not Save File Matches"))
                self._complete_match_scan()
                return
        self.library.render()
        if deliberate:
            self.set_status(tr("Found audio for {0} audiobook(s).", len(normalized)))
        self._complete_match_scan()

    def _complete_match_scan(self):
        callbacks, self._index_callbacks = self._index_callbacks, []
        for callback in callbacks:
            callback()

    def stop_matching_folder(self):
        account = self.library.active_account_id
        if self.matched_folder() is None:
            return
        self._invalidate_match_scan()
        self.settings["match_folders"].pop(account, None)
        self.settings.get("automatic_matches", {}).pop(account, None)
        self.save_settings()
        self.library.render()
        self.set_status(tr("The matched folder has been disconnected."))
        self._complete_match_scan()

    def recheck_saved_files(self, *, on_complete=None):
        self._load_receipts()
        self.library.render()
        self.scan_archive(deliberate=True, on_complete=on_complete)

    def remove_matches(self, books=None):
        account = self.library.active_account_id
        if not account:
            return
        books = self.library.selected_books() if books is None else books
        if any(profile_id(book, account) != account for book in books):
            self.set_status(tr("Choose the book’s account in Library before removing its file match."))
            return
        target = self.settings["matches"].setdefault(account, {})
        for book in books:
            target[book["asin"]] = []
        self.save_settings()
        self.library.render()
