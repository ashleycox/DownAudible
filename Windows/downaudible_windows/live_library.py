"""A portable library revision holds public catalogue metadata and relative file records."""
from collections import defaultdict
from copy import deepcopy
from hashlib import sha256
import os
from pathlib import Path
import shutil
from uuid import UUID, uuid4

from . import catalogue_database as database
from .book_files import archive_receipts, receipt_rows
from .library_catalog import Catalogue
from .media_recycle import recycle_source
from .portable_archive import AUDIO, EXTRAS, Copy, contained_path, digest, perform_copies
from .state import api_options, load_settings, read_json, write_json

NAME = "DownAudible Library/Library.sqlite"
LEGACY = "DownAudible Library/Library.json"


def exists(root):
    return (root / NAME).exists() or (root / LEGACY).exists()

KINDS = {"audio": "original", "conversion": "converted", "linked_audio": "linked",
         "edited": "edited", "pdf": "pdf", "cover": "cover", "chapters": "chapters",
         "annotations": "annotations", "incomplete_audio-audio": "incomplete"}
LOCAL_KINDS = {value: key for key, value in KINDS.items()}


def identity():
    return str(uuid4()).upper()


def empty_document():
    return {"version": 1, "libraryID": identity(), "revision": identity(), "profiles": []}


def validate(document, root):
    try:
        if document["version"] != 1 or not isinstance(document["profiles"], list):
            raise ValueError("Unsupported DownAudible library version.")
        UUID(document["libraryID"])
        UUID(document["revision"])
        seen = set()
        for profile in document["profiles"]:
            key = UUID(profile["id"])
            if key in seen or len(set(b["asin"] for b in profile["books"])) != len(profile["books"]):
                raise ValueError("Duplicate account or title in the library.")
            seen.add(key)
            for group in profile["groups"]:
                paths = group["paths"]
                if (not paths or group["kind"] not in LOCAL_KINDS or len(paths) != len(group["sizes"])
                        or any(type(n) is not int or n < 0 for n in group["sizes"])):
                    raise ValueError("Invalid audiobook file group.")
                extensions = EXTRAS.get(group["kind"], AUDIO)
                for path in paths:
                    if (path.casefold().startswith("downaudible library/") or Path(path).suffix.lower() not in extensions
                            or type(group["managed"]) is not bool or type(group["complete"]) is not bool
                            or (group["managed"] and group["kind"] == "linked")):
                        raise ValueError("Invalid audiobook location.")
                    contained_path(root, path)
    except (KeyError, TypeError, AttributeError) as exc:
        raise ValueError("Invalid DownAudible library.") from exc
    return document


def read(root, expected=None):
    path = contained_path(root, NAME)
    document = database.load(path) if path.exists() else read_json(contained_path(root, LEGACY))
    if document is None:
        raise FileNotFoundError(f"Cannot find the library in {root}.")
    validate(document, root)
    if expected and UUID(document["libraryID"]) != UUID(expected):
        raise ValueError("There is a different library at this location.")
    return document


class Lease:
    def __init__(self, root, create=False):
        path = contained_path(root, "DownAudible Library/Write.lock")
        if create:
            path.parent.mkdir(parents=True, exist_ok=True)
        self.file = path.open("a+b")
        try:
            if os.name == "nt":
                import msvcrt
                msvcrt.locking(self.file.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl
                fcntl.flock(self.file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            self.close()
            raise

    def close(self):
        self.file.close()


def commit(root, document, previous=None, baseline=None):
    validate(document, root)
    path = contained_path(root, NAME)
    if previous is None and exists(root):
        raise FileExistsError("This folder already contains a library.")
    database.save(path, document, previous, baseline)


def migrate(root, document):
    target = contained_path(root, NAME)
    legacy = contained_path(root, LEGACY)
    if not target.exists():
        database.save(target, document)
    if legacy.exists() and database.inspect(target)["libraryID"] == document["libraryID"]:
        legacy.rename(legacy.with_name(f"Before SQLite-{identity()}.json"))


def grouped_files(data, root):
    result = defaultdict(dict)
    for row in archive_receipts(data):
        account = row.get("account_id")
        asin = row.get("asin")
        if not account or not asin or (row.get("root") and Path(row["root"]) != root):
            continue
        for kind, names in row.get("groups", {}).items():
            if not names or not all(Path(p).is_relative_to(root) for p in names):
                continue
            category = ("cover" if kind.startswith("cover-") else "incomplete" if kind.startswith("incomplete_audio-")
                        else "linked" if kind == "matched" else KINDS.get(kind))
            if not category:
                continue
            files = [Path(p) for p in names]
            paths = [file.relative_to(root).as_posix() for file in files]
            key = sha256("\0".join([asin, category, *paths]).encode()).hexdigest()
            sizes = [row.get("sizes", {}).get(str(p)) or (p.stat().st_size if p.is_file() else 0) for p in files]
            owned = row.get("origin") != "linked" and category != "linked" and (
                all(p in row.get("managed_files", ()) for p in names)
                or (kind == "conversion" and "managed_files" not in row))
            result[account][key] = dict(id=key, asin=asin, paths=paths, sizes=sizes, kind=category, managed=owned,
                                        complete=category not in ("incomplete", "edited") and row.get("complete_backup", True),
                                        recipe=row.get("recipe"), outputID=row.get("output_id"), settings=row.get("settings"))
    return result


def portable_book(item):
    book = dict(asin=item["asin"], title=item["asin"], authors=[], narrators=[], hasPDF=False, isDownloadable=True)
    book.update({k: v for k, v in item.items() if not k.startswith("_") and v is not None})
    return book


def snapshot(document, data, root, settings, catalogue):
    groups = grouped_files(data, root)
    profiles = []
    for account in settings["audible_accounts"]:
        owner = account["id"]
        identifier = settings.setdefault("profile_ids", {}).setdefault(owner, identity())
        saved = catalogue.get(owner) or {}
        books = [portable_book(item) for item in saved.get("books", [])]
        profiles.append(dict(id=identifier, name=account["name"], marketplace=account["marketplace"], books=books,
                             retired=[portable_book(item) for item in saved.get("retired", [])],
                             edits=deepcopy(settings.get("edits", {}).get(owner, {})),
                             collections=deepcopy(settings.get("collections", {}).get(owner, {})),
                             groups=sorted(groups[owner].values(), key=lambda group: group["id"]),
                             tags=deepcopy(settings["library_tags"].get(owner, {})),
                             hidden=sorted(settings["library_hidden_books"].get(owner, {})),
                             ignored=sorted(settings["library_ignored_books"].get(owner, {})),
                             pending=sorted(saved.get("pending", {})),
                             excluded=sorted(key for key, value in settings["matches"].get(owner, {}).items() if not value),
                             views=deepcopy(settings["saved_library_views"].get(owner) or {})))
    return dict(document, profiles=profiles)


def restore(document, data, root, settings):
    catalogue = Catalogue(data / "Library Snapshots")
    known = {identity: owner for owner, identity in settings.get("profile_ids", {}).items()}
    profiles = []
    rows = []
    for profile in document["profiles"]:
        owner = known.get(profile["id"], uuid4().hex)
        settings.setdefault("profile_ids", {})[owner] = profile["id"]
        profiles.append(dict(id=owner, name=profile["name"], marketplace=profile["marketplace"]))
        books = profile["books"]
        entry = catalogue.record(owner, books, api_options(settings), persist=False)
        entry["pending"] = {book["asin"]: book["title"] for book in books if book["asin"] in profile["pending"]}
        entry["retired"] = profile.get("retired", [])
        catalogue.persist(owner, entry)
        for key in ("edits", "collections"):
            settings.setdefault(key, {})[owner] = deepcopy(profile.get(key, {}))
        settings["library_tags"][owner] = deepcopy(profile["tags"])
        for kind in ("hidden", "ignored"):
            settings[f"library_{kind}_books"][owner] = {book["asin"]: book["title"] for book in books
                                                       if book["asin"] in profile[kind]}
        matches = settings["matches"].setdefault(owner, {})
        settings["matches"][owner] = {k: v for k, v in matches.items() if v} | {k: [] for k in profile["excluded"]}
        settings["saved_library_views"][owner] = deepcopy(profile.get("views") or {})
        for group in profile["groups"]:
            names = [str(contained_path(root, p)) for p in group["paths"]]
            kind = LOCAL_KINDS[group["kind"]]
            rows.append(dict(account_id=owner, asin=group["asin"], root=str(root), files=names,
                             groups={kind: names}, sizes=dict(zip(names, group["sizes"])),
                             completed=[kind], managed_files=names if group["managed"] else [],
                             origin="linked" if kind == "linked_audio" else "library",
                             complete_backup=group["complete"], recipe=group.get("recipe"), settings=group.get("settings"),
                             output_id=group.get("outputID") or "primary"))
    settings["audible_accounts"] = profiles
    if not any(p["id"] == settings["audible_account"] for p in profiles):
        settings["audible_account"] = profiles[0]["id"] if profiles else None
    write_json(data / "Receipts/Library.json", {"portable_receipts": rows})


def recover_location(home, location):
    """Restore local records from before a move when its new location wasn't committed."""
    if not location:
        return False
    data = Path(location["data"])
    path = data / "Library Move.json"
    plan = read_json(path)
    if not plan:
        return False
    if plan["libraryID"] != location["id"]:
        raise ValueError("The unfinished move belongs to another library.")
    if location["root"] == plan["source"] and location["portable"] == plan["portable"]:
        storage = Path(plan["source"]) if plan["portable"] else data
        lease = Lease(storage)
        try:
            saved = read(storage, location["id"])
            if saved["revision"] == plan["next"]:
                commit(storage, plan["document"], saved["revision"])
            elif saved["revision"] != plan["revision"]:
                raise ValueError("The library changed during the move. Check the original drive.")
            for name, value in plan["records"].items():
                if name not in ("Queue.json", "Audiobookshelf Uploads.json", "Settings.json") and (
                        Path(name).parent != Path("Receipts") or Path(name).suffix != ".json"):
                    raise ValueError("Invalid move recovery record.")
                write_json(contained_path(data, name), value)
            for old, new in plan.get("partial", []):
                original = contained_path(data / "Partial Downloads", old)
                moved = contained_path(data / "Partial Downloads", new)
                if moved.exists() and not original.exists():
                    moved.rename(original)
            secondary = Path(plan["destination"]) if plan["newPortable"] else data
            if secondary != storage and (secondary / NAME).is_file():
                with_other = Lease(secondary)
                try:
                    if read(secondary, location["id"])["revision"] == plan["next"]:
                        manifest = secondary / NAME
                        manifest.rename(manifest.with_name(f"Interrupted-{UUID(plan['next'])}.sqlite"))
                finally:
                    with_other.close()
        finally:
            lease.close()
    path.unlink()
    return True


class LibraryStore:
    def __init__(self, home, data, root, portable, document, lock, read_only=False):
        self.home, self.data, self.root = home, data, root
        self.portable, self.document, self.lock = portable, document, lock
        self.read_only = read_only

    @property
    def storage(self):
        return self.root if self.portable else self.data

    @classmethod
    def open(cls, home, location=None, *, create=False, read_only=False):
        if location:
            root = Path(location["root"]).resolve()
            portable = location["portable"]
            identifier = location.get("id")
            if not create:
                source = root if portable else Path(location["data"])
                document = read(source, identifier)
                identifier = document["libraryID"]
            else:
                document = empty_document()
                identifier = document["libraryID"]
            registry = read_json(home / "LibraryFolders.json") or {}
            data = home if registry.get(identifier) == "." else home / "Libraries" / UUID(identifier).hex
        else:
            data = home
            root = Path(load_settings(data / "Settings.json")["archive_root"]).resolve()
            portable = False
            document = read(data) if exists(data) else empty_document()
            create = not exists(data)
        if read_only:
            data = home / "Read Only" / uuid4().hex
        settings = load_settings(data / "Settings.json")
        storage = root if portable else data
        if read_only and not portable:
            storage = Path(location["data"]) if location else home
        lock = None if read_only else Lease(storage, create)
        try:
            if not create:
                document = read(storage, document["libraryID"])
                validate(document, root)
                if not read_only:
                    migrate(storage, document)
                if (settings.get("library_revision") != document["revision"]
                        or Path(settings["archive_root"]).resolve() != root):
                    restore(document, data, root, settings)
            elif not location:
                document = snapshot(document, data, root, settings, Catalogue(data / "Library Snapshots"))
            if create:
                commit(storage, document)
            store = cls(home, data, root, portable, document, lock, read_only)
            if location and (portable or "library_revision" not in settings):
                settings["setup_complete"] = True
            store.remember(settings)
            return store
        except Exception:
            if lock:
                lock.close()
            raise

    def remember(self, settings):
        settings.update(archive_root=str(self.root), keep_library_together=self.portable,
                        library_revision=self.document["revision"])
        write_json(self.data / "Settings.json", settings)
        if self.read_only:
            return
        identifier = self.document["libraryID"]
        location = dict(id=identifier, root=str(self.root), portable=self.portable, data=str(self.data))
        registry = read_json(self.home / "LibraryFolders.json") or {}
        registry[identifier] = str(self.data.relative_to(self.home))
        write_json(self.home / "LibraryFolders.json", registry)
        write_json(self.home / "CurrentLibrary.json", location)
        if not self.portable:
            write_json(self.home / "LocalLibrary.json", location)

    def verify(self):
        if self.read_only or database.inspect(contained_path(self.storage, NAME)) != {
                key: self.document[key] for key in ("version", "libraryID", "revision")}:
            raise ValueError("Open a writable copy of this library before making changes.")

    def save(self, settings, catalogue):
        if self.read_only:
            return
        if (self.data / "Library Move.json").exists():
            raise ValueError("Reopen DownAudible to recover the interrupted move.")
        updated = snapshot(self.document, self.data, self.root, settings, catalogue)
        if updated == self.document:
            return
        updated["revision"] = identity()
        commit(self.storage, updated, self.document["revision"], self.document)
        self.document = updated
        self.remember(settings)

    def close(self):
        if self.lock:
            self.lock.close()

    def relocate(self, settings, destination, portable, move, *, client=None, cancel=None, queues=None):
        from .jobs import voucher_reference
        from .audio_import import revision

        self.verify()
        old, storage = self.root, self.storage
        target = destination if portable else self.data
        changing = destination != old
        if changing and (old.is_relative_to(destination) or destination.is_relative_to(old)):
            raise ValueError("Choose destination folders that are not inside each other.")
        if changing and exists(destination):
            raise ValueError("Open the library at this location using File > Choose Library.")
        document = deepcopy(self.document)
        document["revision"] = identity()
        owned, protected = {}, set()
        for profile in document["profiles"]:
            for group in profile["groups"]:
                if group["managed"]:
                    owned.update(zip(group["paths"], group["sizes"]))
                else:
                    protected.update(group["paths"])
            if changing:
                profile["groups"] = [group for group in profile["groups"] if move and group["managed"]]
        copies, revisions = [], {}
        if changing and move:
            if len({p.casefold() for p in owned}) != len(owned) or protected.intersection(owned):
                raise ValueError("The move contains conflicting names or linked files.")
            if shutil.disk_usage(destination).free < sum(owned.values()):
                raise ValueError("There is not enough free space at the new destination.")
            for path, size in owned.items():
                source, output = contained_path(old, path), contained_path(destination, path)
                info = revision(source)
                if info[2] != size or output.exists():
                    raise ValueError(f"File changed or destination already exists. Check {path}.")
                revisions[source] = info
                copies.append(Copy(source, output, digest(source, cancel)))
        lease = Lease(target, True) if target != storage else self.lock
        pending = self.data / "Library Move.json"
        if pending.exists():
            if lease is not self.lock:
                lease.close()
            raise ValueError("Review the unfinished move before changing this location.")
        saved = self.document
        staged = []
        try:
            receipts = {entry for entry, _, _ in receipt_rows(self.data)}
            files = receipts | {self.data / name for name in ("Settings.json", "Audiobookshelf Uploads.json", "Queue.json")}
            plan = dict(libraryID=saved["libraryID"], source=str(old), destination=str(destination),
                        portable=self.portable, newPortable=portable, revision=saved["revision"],
                        next=document["revision"], document=saved,
                        records={p.relative_to(self.data).as_posix(): read_json(p) for p in files if p.is_file()},
                        copies=[dict(source=str(c.source), target=str(c.destination), digest=c.checksum) for c in copies])
            write_json(pending, plan)
            for item in copies:
                perform_copies([item], destination, cancel)
                staged.append(item)
            for item in copies:
                if (revision(item.source) != revisions[item.source]
                        or digest(item.destination, cancel) != item.checksum):
                    raise ValueError("A file changed during the move. The originals have been kept.")
                if client and item.source.suffix.lower() == ".aaxc":
                    ref = voucher_reference(item.source)
                    if client.has_session(ref):
                        client.save_session(voucher_reference(item.destination), client.session(ref))
            self.verify()
            commit(target, document, saved["revision"] if target == storage else None)
        except Exception:
            if lease is not self.lock:
                lease.close()
            for item in staged:
                if (item.destination.is_file() and revision(item.source) == revisions[item.source]
                        and digest(item.destination) == item.checksum and digest(item.source) == item.checksum):
                    item.destination.unlink()
            pending.unlink(missing_ok=True)
            raise
        try:
            if changing:
                remap = {str(c.source): str(c.destination) for c in copies}
                def update(row):
                    if row.get("origin") == "linked" or not row.get("root") or Path(row["root"]) != old:
                        return
                    paths = [name for group in row.get("groups", {}).values() for name in group]
                    if not paths:
                        return
                    if not move or not any(p in remap for p in paths):
                        row["origin"] = "linked"
                        return
                    row["root"] = str(destination)
                    for field in ("files", "managed_files"):
                        row[field] = [remap.get(p, p) for p in row.get(field, [])]
                    row["groups"] = {kind: [remap.get(p, p) for p in group] for kind, group in row["groups"].items()}
                    row["sizes"] = {remap.get(p, p): n for p, n in row.get("sizes", {}).items()}
                    row["cleanup"] = []
                for entry in {entry for entry, _, _ in receipt_rows(self.data)}:
                    data = read_json(entry)
                    for row in data.get("portable_receipts", [data]):
                        update(row)
                    write_json(entry, data)
                    if read_json(entry) != data:
                        raise ValueError("The saved file records could not be verified. Originals have been kept.")
                if move and queues:
                    transfers, uploads, runner = queues
                    def record_partial(folders):
                        plan["partial"] = [[src.name, dst.name] for src, dst in folders.items()]
                        write_json(pending, plan)
                    transfers.relocate(old, destination, remap, runner, record_partial)
                    uploads.relocate(remap)
        except Exception:
            if lease is not self.lock:
                lease.close()
            raise
        previous_lock = self.lock
        self.root, self.portable, self.lock, self.document = destination, portable, lease, document
        self.remember(settings)
        if storage != target:
            if storage == self.data:
                (self.home / "LocalLibrary.json").unlink(missing_ok=True)
            if read(storage, saved["libraryID"])["revision"] == saved["revision"]:
                path = storage / NAME
                path.rename(path.with_name(f"Retired-{UUID(saved['revision'])}.sqlite"))
            previous_lock.close()
        self.verify()
        pending.unlink()
        left = []
        for item in copies:
            before = item.source.lstat()
            if (revision(item.source) != revisions[item.source] or digest(item.source) != item.checksum
                    or digest(item.destination) != item.checksum or not recycle_source(item.source, before)):
                left.append(str(item.source))
        return left
