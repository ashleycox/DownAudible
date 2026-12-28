"""Recover file changes against the revision committed by the library lease holder."""
from contextlib import contextmanager
from copy import deepcopy
from threading import get_ident
from uuid import UUID, uuid4

try:
    import archive_service as service
except ImportError:
    from Scripts.Audible import archive_service as service

from .localization import tr
from .media_recycle import recycle_source
from .state import read_json, write_json

PENDING = "Archive Transaction.json"
LOCAL = ("Queue.json", "Audiobookshelf Uploads.json", "Reorganisation.json")


def recover(data, root, document, recycle=recycle_source):
    pending = data / PENDING
    plan = read_json(pending)
    if not plan:
        return
    if (plan["library"] != document["libraryID"] or plan["root"] != str(root)
            or document["revision"] not in (plan["before"], plan["after"])):
        raise ValueError(tr("The library changed during maintenance. Check the original drive."))
    committed = plan["after"] == document["revision"]
    journal = data / ("Media-" + str(UUID(plan["after"])).upper() + ".jsonl")
    if not committed:
        for name, value in plan["files"].items():
            file = service.checked(data, name)
            if name not in LOCAL and (file.parent != data / "Receipts" or file.suffix != ".json"):
                raise ValueError(tr("Unexpected file in archive recovery."))
            if value is None:
                file.unlink(missing_ok=True)
            else:
                write_json(file, value)
    report = service.recover_media(dict(root=str(root), journal=str(journal), committed=committed))
    remaining = []
    for item in report["items"]:
        file = service.checked(root, item["path"])
        before = file.lstat()
        target = service.checked(root, item.get("destination") or item["keep"])
        if (service.stamp(file) != item["stamp"] or service.stamp(target) != item["targetStamp"]
                or not recycle(file, before)):
            remaining.append(file)
    if report.get("conflicts"):
        pending.replace(data / f"Archive conflict-{plan['after']}.json")
        raise ValueError(tr("Files preserved for review. {0}", report['conflicts'][0]))
    pending.unlink()
    journal.unlink(missing_ok=True)
    if remaining:
        raise ValueError(tr("Catalogue saved. Could not recycle {0}. The file was kept.", remaining[0]))


class ArchiveTransaction:
    def __init__(self, store):
        self.store = store
        self.pending = store.data / PENDING
        revision = str(uuid4()).upper()
        self.journal = str(store.data / ("Media-" + revision + ".jsonl"))
        self.plan = dict(before=store.document["revision"], after=revision, root=str(store.root),
                         library=store.document["libraryID"], files={})
        self.owner = get_ident()

    def protect(self, files):
        for file in files:
            name = file.relative_to(self.store.data).as_posix()
            if name not in self.plan["files"]:
                self.plan["files"][name] = read_json(file)
        write_json(self.pending, self.plan)


@contextmanager
def transaction(frame, recycle, *, queues=False):
    store = frame.store
    store.verify()
    change = ArchiveTransaction(store)
    if change.pending.exists():
        raise ValueError(tr("Reopen this library to finish the interrupted operation."))
    if queues:
        queue = deepcopy(frame.queue.state)
        uploads = deepcopy(frame.audiobookshelf.entries)
    edits = deepcopy(frame.settings.get("edits", {}))
    change.protect([store.data / name for name in LOCAL] if queues else [])
    store.transaction = change
    try:
        yield change
        if store.document["revision"] != change.plan["after"]:
            raise ValueError(tr("The catalogue could not be saved."))
    finally:
        store.transaction = None
        if store.document["revision"] == change.plan["before"]:
            frame.settings["edits"] = edits
            if queues:
                frame.queue.state = queue
                frame.audiobookshelf.entries = uploads
        recover(store.data, store.root, store.document, recycle)
