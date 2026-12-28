"""Profile selection, background refresh and local catalogue management."""

import threading
from contextlib import nullcontext

from .localization import tr
from .audible import MARKETPLACES, AudibleError
from .audible_dialogs import run_async, show_error
from .library_catalog import HIDDEN_BOOKS, IGNORED_BOOKS, profile_id, tagged_book
from .purchase_dates import purchase_date_options
from .refusal import RetryAfter


class AccountCatalogues:
    @property
    def accounts(self):
        return self.frame.settings.get("audible_accounts", [])

    @property
    def active_account_id(self):
        return self.frame.settings.get("audible_account")

    @property
    def active_account(self):
        return next((account for account in self.accounts if account["id"] == self.active_account_id), None)

    @property
    def sign_in_marketplace(self):
        if account := self.active_account:
            return account["marketplace"]
        return self.frame.settings.get("audible_marketplace", "uk")

    @property
    def browsing(self):
        return self.signed_in or bool(self.books) or (self.all_accounts and bool(self.accounts))

    def book_account(self, book):
        owner = profile_id(book, self.active_account_id)
        return next((account for account in self.accounts if account["id"] == owner), None)

    def displayed_accounts(self):
        return self.accounts if self.all_accounts else [self.active_account] if self.active_account else []

    def show_cached_catalogue(self):
        if getattr(self.frame, "background", None):
            self.frame.background.due = 0
        tags = self.frame.settings.get("library_tags", {})
        from .maintenance import edited
        edits = self.frame.settings.get("edits", {})
        self.books = [tagged_book(edited(book, edits.get(account["id"], {}).get(book["asin"])), account, tags)
                      for account in self.displayed_accounts()
                      for book in (self.catalogue.get(account["id"]) or {}).get("books", ())]
        self.update_visibility()
        self.render()

    def configure_background_refresh(self):
        enabled = self.frame.settings.get("background_library_refresh") is True and not self.frame.demo
        if enabled and not self.catalogue_timer.IsRunning():
            self.catalogue_timer.Start(30 * 60 * 1000)
        elif not enabled:
            self.catalogue_timer.Stop()

    def is_signed_in(self, account_id):
        if not account_id:
            return False
        try:
            return self.client.has_session(account_id)
        except AudibleError:
            return False

    def account_changed(self, _event):
        index = self.account.GetSelection()
        if index == len(self.accounts) and len(self.accounts) > 1:
            self.all_accounts = True
            self._fetch_error = False
            self._fetch_message = ""
            self.restore_sort()
            self.update_accounts()
            self.show_cached_catalogue()
            if self.frame.settings.get("background_library_refresh"):
                self.refresh(all_accounts=True, background=True)
            return
        if 0 <= index < len(self.accounts):
            try:
                self.switch_account(self.accounts[index]["id"])
            except AudibleError as error:
                self.update_accounts()
                show_error(self, error)

    def save_account(self, account_id, name, marketplace, session, *, previous_registration=None):
        original = next((item for item in self.accounts if item["id"] == account_id), {})
        source_id = None
        if previous_registration is not None:
            if not self.can_remove_accounts():
                raise AudibleError("accountInUse")
            source_id, _ = previous_registration
            if not any(item["id"] == source_id and item["marketplace"] == marketplace for item in self.accounts):
                raise AudibleError("accountVerification")
        readable_name = name or MARKETPLACES.get(marketplace, marketplace)
        replacement = dict(original, id=account_id, name=readable_name, marketplace=marketplace)
        replacement.pop("widevine_enabled", None)
        accounts = [replacement if item["id"] == account_id else item for item in self.accounts]
        if replacement not in accounts:
            accounts.append(replacement)
        with self.client.session_change(account_id, session, previous_registration=previous_registration):
            change = nullcontext()
            if source_id != account_id:
                cdm = self.client.widevine_cdm(source_id) if source_id is not None else None
                change = self.client.widevine_change(account_id, cdm)
            with change:
                self._persist_accounts(accounts, account_id)
        if original and source_id != account_id:
            self.clear_catalogue(account_id)
        self._reload_account(initial_sign_in=True)

    def widevine_enabled_for(self, account_id):
        return any(account["id"] == account_id and account.get("widevine_enabled") is True
                   for account in self.accounts)

    def set_widevine(self, account_id, enabled, cdm=None):
        if not self.can_remove_accounts():
            raise AudibleError("accountInUse")
        pending = [dict(account, widevine_enabled=enabled) if account["id"] == account_id else account
                   for account in self.accounts]
        change = self.client.widevine_change(account_id, cdm) if cdm is not None else nullcontext()
        with change:
            self._persist_accounts(pending, self.active_account_id)

    def rename_account(self, account_id, name):
        pending = [dict(account, name=name) if account["id"] == account_id else account for account in self.accounts]
        self._persist_accounts(pending, self.active_account_id)
        self.update_accounts()
        self.show_cached_catalogue()
        if tools := self._windows.get("tools"):
            tools.refresh_account_name()
        if status := self._windows.get("status"):
            status.render()

    def can_remove_accounts(self):
        return not getattr(getattr(self.frame, "queue", None), "pending", False)

    def _persist_accounts(self, accounts, active_account, *, removed_account=None):
        settings = self.frame.settings
        updated = {"audible_accounts": accounts, "audible_account": active_account}
        active = next((account for account in accounts if account["id"] == active_account), None)
        if active is None:
            active = next((account for account in settings.get("audible_accounts", [])
                           if account["id"] == settings.get("audible_account")), None)
        if active and active.get("marketplace") in MARKETPLACES:
            updated["audible_marketplace"] = active["marketplace"]
        if removed_account is not None:
            for key in ("matches", "match_folders", "automatic_matches", "library_sort", "library_tags",
                        "saved_library_views", HIDDEN_BOOKS, IGNORED_BOOKS):
                if removed_account in settings.get(key, {}):
                    updated[key] = {key_id: value for key_id, value in settings[key].items() if key_id != removed_account}
        previous = {key: settings[key] for key in updated if key in settings}
        settings.update(updated)
        try:
            self.frame.save_settings()
        except OSError:
            for key in updated:
                settings.pop(key, None)
            settings.update(previous)
            raise AudibleError("fileAccess") from None

    def switch_account(self, account_id):
        if self.active_account_id == account_id and not self.all_accounts:
            return
        if self.active_account_id != account_id:
            self._persist_accounts(self.accounts, account_id)
        self.all_accounts = False
        self._reload_account()

    def _reload_account(self, *, initial_sign_in=False):
        if self._refresh_request is not None:
            self._refresh_request.set()
            self._refresh_request = None
        for key in ("tools", "status"):
            if window := self._windows.get(key):
                window.Close()
        self.filters.clear()
        self.search.ChangeValue("")
        self.signed_in = self.is_signed_in(self.active_account_id)
        self._fetch_error = False
        self._fetch_message = ""
        self.restore_sort()
        self.update_accounts()
        self.show_cached_catalogue()
        if accounts_window := self._windows.get("accounts"):
            accounts_window.refresh()
        if initial_sign_in:
            self.refresh()
        elif self.frame.settings.get("background_library_refresh"):
            self.refresh(background=True)

    def sign_out(self, account_id):
        if not self.can_remove_accounts():
            raise AudibleError("accountInUse")
        pending = [dict(account, widevine_enabled=False) if account["id"] == account_id else account
                   for account in self.accounts]
        with self.client.session_change(account_id, None), self.client.widevine_change(account_id, None):
            self._persist_accounts(pending, self.active_account_id)
        self.clear_catalogue(account_id, keep_pending=True)
        if account_id == self.active_account_id:
            self._reload_account()
        elif self.all_accounts:
            self.show_cached_catalogue()

    def remove_account(self, account_id):
        if not self.can_remove_accounts():
            raise AudibleError("accountInUse")
        active_account = self.active_account_id
        remaining = [item for item in self.accounts if item["id"] != account_id]
        removing_active = account_id == active_account
        if removing_active:
            active_account = remaining[0]["id"] if remaining else None
        with self.client.session_change(account_id, None), self.client.widevine_change(account_id, None):
            self._persist_accounts(remaining, active_account, removed_account=account_id)
        self.clear_catalogue(account_id)
        if removing_active:
            self._reload_account()
        else:
            self.update_accounts()
            self.show_cached_catalogue()

    def clear_catalogue(self, account_id, *, keep_pending=False):
        if not hasattr(self, "catalogue"):
            return
        try:
            self.catalogue.remove(account_id, keep_pending=keep_pending, persist=not self.frame.demo)
        except OSError:
            self.frame.error(tr("The saved library could not be removed from the local data folder."))

    def library_options(self, *, filter_purchases=False):
        options = dict(self.frame.settings.get("api", {}))
        if filter_purchases:
            options = purchase_date_options(options)
        else:
            options.pop("purchaseStart", None)
            options.pop("purchaseEnd", None)
        options["timeout"] = self.frame.settings.get("timeout", 45)
        return options

    def refresh(self, *, all_accounts=False, background=False):
        if getattr(self.frame, "store", None):
            try:
                self.frame.store.verify()
            except (OSError, ValueError):
                if not background:
                    self.frame.set_status(tr("Use File > Choose Library to open a writable library."))
                return
        if background and (not self.frame.settings.get("background_library_refresh") or self.frame.queue.pending):
            return
        if self._refresh_request is not None:
            if background:
                return
            self._refresh_request.set()
        self._refresh_request = None
        self.refresh_button.Enable(True)
        self.signed_in = self.is_signed_in(self.active_account_id)
        self._fetch_error = False
        all_accounts = all_accounts or self.all_accounts
        accounts = [account for account in (self.accounts if all_accounts else self.displayed_accounts())
                    if self.is_signed_in(account["id"])]
        if not accounts:
            self.show_cached_catalogue()
            return

        try:
            options = self.library_options(filter_purchases=True)
        except ValueError as error:
            self.show_fetch_error(error)
            return

        self._refresh_request = request = threading.Event()
        self.refresh_button.Enable(False)
        self._fetch_message = tr("Refreshing all Audible accounts…") if all_accounts else tr("Loading Audible library…")
        self.update_visibility()
        self.update_status()

        def work():
            loaded, failures = [], []
            cooldowns = self.frame.runner.refusals
            for account in accounts:
                identifier = account["id"]
                try:
                    cooldowns.check(identifier, lambda code: str(AudibleError(code)))
                    session = self.client.session(identifier)
                    books = self.client.run("library", session=session, options=options, cancel=request)
                    loaded.append((identifier, session, books))
                except RetryAfter as error:
                    failures.append(f"{account['name']}: {error.detail(automatic=False)}")
                except AudibleError as error:
                    if request.is_set():
                        break
                    detail = str(error)
                    try:
                        cooldowns.record(identifier, error.code, detail)
                    except RetryAfter as refusal:
                        detail = refusal.detail(automatic=False)
                    failures.append(f"{account['name']}: {detail}")
            return loaded, failures

        def complete(result):
            loaded, failures = result
            current = {item["id"]: item["name"] for item in self.accounts}
            for identifier, session, books in loaded:
                if identifier not in current:
                    continue
                try:
                    if self.client.session(identifier) == session:
                        self.catalogue.record(identifier, books, options, persist=not self.frame.demo)
                except AudibleError:
                    continue
                except OSError:
                    failures.append(tr("{0}: Could not save the offline library.", current[identifier]))
            self._fetch_message = ""
            self.show_cached_catalogue()
            if loaded and getattr(self.frame, "store", None):
                try:
                    self.frame.save_library()
                except (OSError, ValueError) as exc:
                    failures.append(str(exc))
            if failures:
                message = failures[0] if len(failures) == 1 else tr("Could not refresh {0} Audible accounts.", len(failures))
                if self.books:
                    message = tr("Showing available saved titles. {0}", message)
                self.show_fetch_error(message)
            if loaded:
                if getattr(self.frame, "background", None):
                    self.frame.background.due = 0
                self.frame.scan_archive()

        def done():
            self._refresh_request = None
            self.refresh_button.Enable(True)

        run_async(self, work, complete, failure=self.show_fetch_error, done=done, cancel=request)

    def show_fetch_error(self, error):
        self._fetch_error = True
        self._fetch_message = str(error)
        self.update_visibility()
        self.update_status()
