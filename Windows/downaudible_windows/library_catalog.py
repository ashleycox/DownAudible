"""Profile-scoped catalogue snapshots and local library organisation."""

from datetime import UTC, datetime
from hashlib import sha256
from math import isfinite

from contextlib import closing
from copy import deepcopy
import json
import sqlite3

from .localization import tr
from .state import read_json

ACCESS = ("Indefinite Access", "Audible Plus", "Other Titles", "Unknown")
PROGRESS = ("Not Started", "In Progress", "Finished", "Unknown")
CATALOGUE_OPTIONS = ("podcasts", "purchaseStart", "purchaseEnd")
HIDDEN_BOOKS = "library_hidden_books"
IGNORED_BOOKS = "library_ignored_books"
SKIP_CONFIRMATIONS = "skip_library_confirmations"


def profile_id(book, fallback=None):
    return book.get("_account_id") or fallback


def book_identity(book, fallback=None):
    return profile_id(book, fallback), book["asin"]


def book_has_rule(settings, key, book, fallback=None):
    owner, asin = book_identity(book, fallback or settings.get("audible_account"))
    return asin in settings.get(key, {}).get(owner, {})


def access_label(book):
    plus = book.get("isAudiblePlus")
    indefinite = book.get("isIndefinite")
    if plus is True:
        return ACCESS[1]
    if indefinite is True:
        return ACCESS[0]
    return ACCESS[2] if plus is False and indefinite is False else ACCESS[3]


def progress_label(book):
    if book.get("isFinished") is True:
        return PROGRESS[2]
    value = book.get("percentComplete")
    if type(value) not in (int, float) or not isfinite(value) or not 0 <= value <= 100:
        return PROGRESS[3]
    return PROGRESS[2] if value == 100 else PROGRESS[1] if value > 0 else PROGRESS[0]


def parse_tags(value):
    labels = {}
    for item in value.split(","):
        label = " ".join(item.split())
        if label:
            labels.setdefault(label.casefold(), label)
    if len(labels) > 40 or any(len(label) > 60 for label in labels.values()):
        raise ValueError("Use up to 40 tags, with no more than 60 characters in each tag.")
    return list(labels.values())


def tagged_book(book, account, tags):
    return dict(book, _account_id=account["id"], accountName=account["name"], marketplace=account["marketplace"],
                tags=tags.get(account["id"], {}).get(book["asin"], []))


class Catalogue:
    def __init__(self, folder):
        self.folder = folder
        self.entries = {}
        self._persisted = {}
        self._revision = None

    def _refresh_baseline(self, *, committed=False):
        try:
            stat = (self.folder / "Snapshots.sqlite").stat()
            revision = stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns
        except OSError:
            revision = None
        if not revision or (not committed and revision != self._revision):
            self._persisted.clear()
        self._revision = revision

    def path(self, account_id):
        name = sha256(account_id.encode("utf-8")).hexdigest()
        return self.folder / f"{name}.json"

    def persist(self, account_id, value):
        self.folder.mkdir(parents=True, exist_ok=True)
        self._refresh_baseline()
        previous = self._persisted.get(account_id, ())
        try:
            with closing(sqlite3.connect(self.folder / "Snapshots.sqlite")) as db, db:
                db.execute("CREATE TABLE IF NOT EXISTS snapshots(account TEXT PRIMARY KEY, payload TEXT NOT NULL)")
                db.execute("CREATE TABLE IF NOT EXISTS snapshot_books(account TEXT,position INTEGER,payload TEXT NOT NULL,"
                           "PRIMARY KEY(account,position)) WITHOUT ROWID")
                if value is None:
                    db.execute("DELETE FROM snapshot_books WHERE account=?", (account_id,))
                    db.execute("DELETE FROM snapshots WHERE account=?", (account_id,))
                else:
                    db.execute("INSERT OR REPLACE INTO snapshots VALUES(?, ?)",
                               (account_id, json.dumps(dict(value, books=[]))))
                    db.executemany("INSERT INTO snapshot_books VALUES(?,?,?) ON CONFLICT DO UPDATE SET "
                                   "payload=excluded.payload WHERE payload<>excluded.payload",
                                   ((account_id, i, json.dumps(book, sort_keys=True)) for i, book in enumerate(value["books"])
                                    if i >= len(previous) or previous[i] != book))
                    db.execute("DELETE FROM snapshot_books WHERE account=? AND position>=?", (account_id, len(value["books"])))
        except sqlite3.Error as exc:
            raise OSError("Could not save the offline catalogue.") from exc
        self._refresh_baseline(committed=True)
        if value is None:
            self._persisted.pop(account_id, None)
        else:
            self._persisted[account_id] = deepcopy(value["books"])
        legacy = self.path(account_id)
        if legacy.exists():
            legacy.replace(legacy.with_suffix(".previous.json"))

    def _load(self, account_id):
        file = self.folder / "Snapshots.sqlite"
        self._refresh_baseline()
        if file.is_file():
            with closing(sqlite3.connect(file)) as db:
                row = db.execute("SELECT payload FROM snapshots WHERE account=?", (account_id,)).fetchone()
                if row:
                    entry = json.loads(row[0])
                    if db.execute("SELECT name FROM sqlite_master WHERE name='snapshot_books'").fetchone():
                        normalized = not entry["books"]
                        entry["books"].extend(json.loads(row[0]) for row in db.execute(
                            "SELECT payload FROM snapshot_books WHERE account=? ORDER BY position", (account_id,)))
                        if normalized:
                            self._persisted[account_id] = deepcopy(entry["books"])
                    return entry
        return read_json(self.path(account_id))

    def get(self, account_id):
        if not account_id:
            return None
        if account_id not in self.entries:
            try:
                value = self._load(account_id)
                if (not isinstance(value, dict) or value.get("version") != 1 or not isinstance(value.get("books"), list)
                        or not isinstance(value.get("options"), dict) or not isinstance(value.get("date"), str)
                        or not isinstance(value.get("changes"), list)
                        or any(not isinstance(book, dict) or not isinstance(book.get("asin"), str) for book in value["books"])
                        or any(not isinstance(change, dict) or not isinstance(change.get("title"), str)
                               or not isinstance(change.get("change"), str) for change in value["changes"])):
                    value = None
                elif not isinstance(pending := value.get("pending"), dict) or any(
                    not isinstance(asin, str) or not isinstance(title, str) for asin, title in pending.items()
                ):
                    value["pending"] = {}
                if value and self.path(account_id).is_file():
                    self.persist(account_id, value)
            except (OSError, ValueError, TypeError, KeyError, AttributeError, RecursionError, sqlite3.Error):
                value = None
            self.entries[account_id] = value
        return self.entries[account_id]

    def record(self, account_id, books, options, *, persist=True, now=None):
        old = self.get(account_id) if persist else self.entries.get(account_id)
        scope = {key: options.get(key) for key in CATALOGUE_OPTIONS}
        books = list({book["asin"]: dict(book) for book in books}.values())
        changes = []
        pending = dict(old.get("pending", {})) if old else {}
        retired = {book["asin"]: book for book in old.get("retired", [])} if old else {}
        if old and old["options"] == scope:
            previous = {book["asin"]: book for book in old["books"]}
            current = {book["asin"]: book for book in books}
            for asin in previous.keys() - current.keys():
                retired[asin] = dict(previous[asin], removedOn=(now or datetime.now(UTC)).isoformat())
            for items, other, label in ((current, previous, "Added"), (previous, current, "No longer listed")):
                changes.extend({"title": book.get("title") or asin, "asin": asin, "change": label}
                               for asin, book in items.items() if asin not in other)
            pending.update({asin: book.get("title") or asin for asin, book in current.items()
                            if asin in pending or asin not in previous})
        entry = {"version": 1, "date": (now or datetime.now(UTC)).isoformat(), "options": scope,
                 "books": books, "changes": changes, "pending": pending}
        for book in books:
            retired.pop(book["asin"], None)
        entry["retired"] = list(retired.values())
        # Keep a usable in-memory snapshot if the local data folder cannot be written.
        self.entries[account_id] = entry
        if persist:
            self.persist(account_id, entry)
        return entry

    def clear_pending(self, account_id, asins, *, persist=True):
        old = self.get(account_id)
        if old is None:
            return
        pending = {asin: title for asin, title in old.get("pending", {}).items() if asin not in asins}
        if pending == old.get("pending", {}):
            return
        updated = dict(old, pending=pending)
        if persist:
            self.persist(account_id, updated)
        self.entries[account_id] = updated

    def remove(self, account_id, *, keep_pending=False, persist=True):
        old = self.get(account_id) if keep_pending else None
        if old and old.get("pending"):
            entry = {"version": 1, "date": "", "options": {}, "books": [], "changes": [], "pending": old["pending"]}
            if persist:
                self.persist(account_id, entry)
            self.entries[account_id] = entry
            return
        if persist:
            self.persist(account_id, None)
        self.entries[account_id] = None


def refresh_label(snapshot, prefix=tr("Last refreshed ")):
    try:
        instant = datetime.fromisoformat(snapshot["date"]).astimezone()
        return prefix + tr("{0} at {1}", instant.strftime("%x"), instant.strftime("%H:%M"))
    except (KeyError, TypeError, ValueError, OverflowError):
        return tr("Never refreshed")
