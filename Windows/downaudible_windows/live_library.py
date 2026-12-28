"""A portable library revision holds public catalogue metadata and relative file records."""
from copy import deepcopy
import os
from pathlib import Path
import shutil
from uuid import UUID, uuid4
from threading import get_ident

from .localization import tr
from . import archive_transaction
from . import catalogue_database as database
from .book_files import receipt_rows
from .library_projection import (identity, preserve_receipts, rebuild_snapshots, restore, snapshot,
                                 snapshots_match, validate)
from .library_catalog import Catalogue
from .media_recycle import recycle_source
from .portable_archive import Copy, LIBRARY_DIRECTORY, contained_path, digest, perform_copies
from .state import load_settings, read_json, write_json

NAME = f"{LIBRARY_DIRECTORY}/Library.sqlite"
LEGACY = f"{LIBRARY_DIRECTORY}/Library.json"


def exists(root):
    return (root / NAME).exists() or (root / LEGACY).exists()


def empty_document():
    return {"version": 1, "libraryID": identity(), "revision": identity(), "profiles": []}


def _load(root, expected):
    path = contained_path(root, NAME)
    document = database.load(path) if path.exists() else read_json(contained_path(root, LEGACY))
    if document is None:
        raise FileNotFoundError(tr("Cannot find the library in {0}.", root))
    try:
        if expected and UUID(document["libraryID"]) != UUID(expected):
            raise ValueError(tr("There is a different library at this location."))
    except (KeyError, TypeError, AttributeError) as exc:
        raise ValueError(tr("Invalid DownAudible library.")) from exc
    return document


def read(root, expected=None):
    return validate(_load(root, expected), root)


class Lease:
    def __init__(self, root, create=False):
        path = contained_path(root, f"{LIBRARY_DIRECTORY}/Write.lock")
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


def commit(root, document, previous=None, baseline=None, *, media_root=None):
    validate(document, media_root or root)
    path = contained_path(root, NAME)
    if previous is None and exists(root):
        raise FileExistsError(tr("This folder already contains a library."))
    database.save(path, document, previous, baseline)


def migrate(root, document):
    target = contained_path(root, NAME)
    legacy = contained_path(root, LEGACY)
    if not target.exists():
        database.save(target, document)
    if legacy.exists() and database.inspect(target)["libraryID"] == document["libraryID"]:
        legacy.rename(legacy.with_name(f"Before SQLite-{identity()}.json"))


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
        raise ValueError(tr("The unfinished move belongs to another library."))
    if location["root"] == plan["source"] and location["portable"] == plan["portable"]:
        storage = Path(plan["source"]) if plan["portable"] else data
        lease = Lease(storage)
        try:
            saved = read(storage, location["id"])
            if saved["revision"] == plan["next"]:
                commit(storage, plan["document"], saved["revision"])
            elif saved["revision"] != plan["revision"]:
                raise ValueError(tr("The library changed during the move. Check the original drive."))
            for name, value in plan["records"].items():
                if name not in ("Queue.json", "Audiobookshelf Uploads.json", "Settings.json") and (
                        Path(name).parent != Path("Receipts") or Path(name).suffix != ".json"):
                    raise ValueError(tr("Invalid move recovery record."))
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
    transaction = None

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
                document = validate(_load(source, identifier), root, recover_paths=True)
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
            document = validate(_load(data, None), root, recover_paths=True) if exists(data) else empty_document()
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
                original = _load(storage, document["libraryID"])
                document = validate(original, root, recover_paths=True)
                if not read_only:
                    # Finish the journal against its original revision before committing any path repair.
                    archive_transaction.recover(data, root, document)
                    if document != original:
                        document["revision"] = identity()
                        if contained_path(storage, NAME).exists():
                            backup = contained_path(storage, f"{LIBRARY_DIRECTORY}/Before Path Recovery-{identity()}.sqlite")
                            database.save(backup, original)
                            commit(storage, document, original["revision"], original, media_root=root)
                    migrate(storage, document)
                expected = {p["id"] for p in document["profiles"]}
                actual = {settings.get("profile_ids", {}).get(a["id"]) for a in settings["audible_accounts"]}
                if (expected != actual or settings.get("library_revision") != document["revision"]
                        or Path(settings["archive_root"]).resolve() != root):
                    preserve_receipts(data, root)
                    restore(document, data, root, settings)
                elif not snapshots_match(document, data, settings):
                    rebuild_snapshots(document, data, settings)
            elif not location:
                document = snapshot(document, data, root, settings, Catalogue(data / "Library Snapshots"))
            if create:
                commit(storage, document, media_root=root)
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
        if (self.data / archive_transaction.PENDING).exists() and self.transaction is None:
            raise ValueError(tr("Reopen this library to recover archive changes."))
        if self.read_only or database.inspect(contained_path(self.storage, NAME)) != {
                key: self.document[key] for key in ("version", "libraryID", "revision")}:
            raise ValueError(tr("Open a writable copy of this library before making changes."))

    def save(self, settings, catalogue):
        if self.read_only:
            return
        if (self.data / "Library Move.json").exists():
            raise ValueError(tr("Reopen DownAudible to recover the interrupted move."))
        change = self.transaction
        if (self.data / archive_transaction.PENDING).exists() and (change is None or change.owner != get_ident()):
            raise ValueError(tr("Finish archive maintenance before saving."))
        updated = snapshot(self.document, self.data, self.root, settings, catalogue)
        if not change and updated == self.document:
            return
        updated["revision"] = change.plan["after"] if change else identity()
        commit(self.storage, updated, self.document["revision"], self.document, media_root=self.root)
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
            raise ValueError(tr("Choose destination folders that are not inside each other."))
        if changing and exists(destination):
            raise ValueError(tr("Open the library at this location using File > Choose Library."))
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
                raise ValueError(tr("The move contains conflicting names or linked files."))
            if shutil.disk_usage(destination).free < sum(owned.values()):
                raise ValueError(tr("There is not enough free space at the new destination."))
            for path, size in owned.items():
                source, output = contained_path(old, path), contained_path(destination, path)
                info = revision(source)
                if info[2] != size or output.exists():
                    raise ValueError(tr("File changed or destination already exists. Check {0}.", path))
                revisions[source] = info
                copies.append(Copy(source, output, digest(source, cancel)))
        lease = Lease(target, True) if target != storage else self.lock
        pending = self.data / "Library Move.json"
        if pending.exists():
            if lease is not self.lock:
                lease.close()
            raise ValueError(tr("Review the unfinished move before changing this location."))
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
                    raise ValueError(tr("A file changed during the move. The originals have been kept."))
                if client and item.source.suffix.lower() == ".aaxc":
                    ref = voucher_reference(item.source)
                    if client.has_session(ref):
                        client.save_session(voucher_reference(item.destination), client.session(ref))
            self.verify()
            commit(target, document, saved["revision"] if target == storage else None, media_root=destination)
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
                        raise ValueError(tr("The saved file records could not be verified. Originals have been kept."))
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
