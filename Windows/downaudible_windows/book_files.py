"""Book file inventory assembled from archive receipts and local matches."""

import os
import re
import stat
from copy import deepcopy
from dataclasses import dataclass
from functools import lru_cache
from datetime import datetime
from hashlib import sha256
from pathlib import Path

from .localization import tr
from .desktop import TRASH
from .archive import ArchiveCopy, recorded_file
from .state import read_json, write_json

AUDIO_EXTENSIONS = {".aa", ".aax", ".aaxc", ".m4a", ".m4b", ".mp3"}
PLAYABLE_EXTENSIONS = {".m4a", ".m4b", ".mp3"}
AUDIO_KINDS = {"audio", "conversion", "edited", "linked_audio", "matched"}
LABELS = {
    "audio": tr("Original audio"), "conversion": tr("Converted audio"), "edited": tr("Edited audio"),
    "linked_audio": tr("Linked audio"), "matched": tr("Matched audio"), "pdf": tr("Companion PDF"),
    "cover": tr("Cover image"), "chapters": tr("Chapter JSON"), "annotations": tr("Annotation JSON"), "json": tr("Linked JSON"),
}
INCOMPLETE_PREFIX = "incomplete_audio-"


def incomplete_kind(kind):
    return kind if kind.startswith(INCOMPLETE_PREFIX) else INCOMPLETE_PREFIX + kind


def known_kind(kind):
    return kind in LABELS or kind.startswith(("cover-", INCOMPLETE_PREFIX))


@lru_cache(maxsize=16384)
def _cached_receipt(entry, device, inode, size, modified, changed):
    return read_json(entry)


def clear_receipt_cache():
    _cached_receipt.cache_clear()


def receipt_rows(data_dir, *, folder=None):
    for entry in (folder if folder is not None else data_dir / "Receipts").glob("*.json"):
        try:
            info = entry.stat()
            value = deepcopy(_cached_receipt(entry, info.st_dev, info.st_ino, info.st_size,
                                             info.st_mtime_ns, info.st_ctime_ns))
            if not isinstance(value, dict):
                continue
            rows = value.get("portable_receipts")
            if isinstance(rows, list):
                yield from ((entry, True, row) for row in rows if isinstance(row, dict))
            else:
                yield entry, False, value
        except (OSError, ValueError, TypeError):
            continue


def archive_receipts(data_dir):
    for _entry, _portable, row in receipt_rows(data_dir):
        yield row


def path_key(path):
    return os.path.normcase(os.path.normpath(str(path)))


def ordered_paths(paths):
    def key(path):
        return [int(value) if index % 2 else value.casefold()
                for index, value in enumerate(re.split(r"([0-9]+)", path.name))]

    return tuple(sorted(dict.fromkeys(Path(path) for path in paths), key=key))


@dataclass(frozen=True)
class BookFileGroup:
    kind: str
    files: tuple[Path, ...]
    root: Path | None
    sizes: dict
    counts_as_backup: bool
    receipt: Path | None = None
    managed: bool = False
    linked: bool = False
    saved: str = ""

    @property
    def identity(self):
        return self.kind, tuple(map(path_key, self.files))

    @property
    def label(self):
        if self.is_incomplete:
            return "Incomplete Audio"
        return LABELS.get(self.kind, "Cover image")

    @property
    def is_audio(self):
        return self.kind in AUDIO_KINDS or self.is_incomplete

    @property
    def is_incomplete(self):
        return self.kind.startswith(INCOMPLETE_PREFIX)

    def available(self, path):
        return recorded_file(path, self.sizes)

    @property
    def available_files(self):
        return tuple(path for path in self.files if self.available(path))

    @property
    def is_available(self):
        return bool(self.files) and len(self.available_files) == len(self.files)

    @property
    def playable(self):
        return (self.is_audio and not self.is_incomplete
                and all(path.suffix.casefold() in PLAYABLE_EXTENSIONS for path in self.files))

    @property
    def status(self):
        if self.is_incomplete:
            return "Incomplete" if self.available_files else "Missing"
        available = self.available_files
        if len(available) == len(self.files):
            return "Available"
        if available:
            return "Incomplete"
        if any(snapshot(path) is not None for path in self.files):
            return "Changed"
        return "Missing" if self.missing_files else "Unavailable"

    @property
    def format(self):
        return ", ".join(dict.fromkeys(path.suffix.lstrip(".").upper() for path in self.files))

    @property
    def location(self):
        parents = {path.parent for path in self.files}
        return str(next(iter(parents))) if len(parents) == 1 else "Multiple folders"

    @property
    def missing_files(self):
        missing = []
        for path in self.files:
            try:
                path.lstat()
            except (FileNotFoundError, NotADirectoryError):
                missing.append(path)
            except OSError:
                continue
        return tuple(missing)


def snapshot(path):
    try:
        entry = path.stat()
        return entry if stat.S_ISREG(entry.st_mode) else None
    except OSError:
        return None


def details(files, sizes):
    values = [(path, snapshot(path)) for path in files]
    amounts = [entry.st_size if entry else sizes.get(str(path)) for path, entry in values]
    total = sum(amounts) if all(type(size) is int for size in amounts) else None
    times = [entry.st_mtime for _, entry in values if entry]
    if times:
        try:
            date = datetime.fromtimestamp(max(times)).strftime("%x %X")
        except (ValueError, OverflowError, OSError):
            date = ""
    else:
        date = ""
    return total, date


def receipt_groups(entry, portable, row):
    groups = row.get("groups")
    if not isinstance(groups, dict):
        return
    raw_root = row.get("root")
    root = Path(raw_root) if isinstance(raw_root, str) and Path(raw_root).is_absolute() else None
    sizes = row.get("sizes", {})
    sizes = {name: size for name, size in sizes.items() if type(size) is int} if isinstance(sizes, dict) else {}
    managed_files = row.get("managed_files", ())
    managed_keys = {path_key(path) for path in managed_files if isinstance(path, str)} if isinstance(managed_files, list) else set()
    linked = row.get("origin") == "linked"
    saved = ""
    try:
        if isinstance(row.get("saved_at"), str):
            saved = datetime.fromisoformat(row["saved_at"]).astimezone().strftime("%x %X")
    except (ValueError, OverflowError, OSError):
        pass
    for kind, values in groups.items():
        if not known_kind(kind):
            continue
        if (not isinstance(values, list) or not values
                or any(not isinstance(value, str) or not Path(value).is_absolute() for value in values)):
            continue
        files = tuple(dict.fromkeys(Path(value) for value in values))
        if not linked and (root is None or any(not path.is_relative_to(root) for path in files)):
            continue
        # Downloads converted by this app have always used a distinct output path.
        recorded_conversion = kind == "conversion" and "managed_files" not in row
        managed = (not portable and not linked and root is not None and
                   (recorded_conversion or all(path_key(path) in managed_keys for path in files)))
        backup = kind in AUDIO_KINDS and kind != "edited" and row.get("complete_backup") is not False
        yield BookFileGroup(kind, files, root, sizes, backup, entry, managed, linked, saved)


def matched_groups(settings):
    manual = settings.get("matches", {})
    automatic = settings.get("automatic_matches", {})
    for owner in manual.keys() | automatic.keys():
        matches = {**automatic.get(owner, {}), **manual.get(owner, {})}
        for asin, files in matches.items():
            if (isinstance(files, list) and files
                    and all(isinstance(value, str) and Path(value).is_absolute() for value in files)):
                yield owner, asin, BookFileGroup("matched", tuple(map(Path, files)), None, {}, True, linked=True)


def inventories(data_dir, settings, identities):
    inventories_by_book = {identity: {} for identity in identities}
    for entry, portable, row in receipt_rows(data_dir):
        owner, asin = row.get("account_id"), row.get("asin")
        if not isinstance(owner, str) or not isinstance(asin, str):
            continue
        found = inventories_by_book.get((owner, asin))
        if found is not None:
            for group in receipt_groups(entry, portable, row):
                if group.identity not in found or group.managed:
                    found[group.identity] = group
    for account, book, group in matched_groups(settings):
        found = inventories_by_book.get((account, book))
        if found is not None:
            found[group.identity] = group
    order = {kind: index for index, kind in enumerate(LABELS)}
    return {identity: sorted(found.values(), key=lambda group: (
        order.get(group.kind, order["cover"]), group.format, path_key(group.files[0]),
    )) for identity, found in inventories_by_book.items()}


def inventory(data_dir, settings, owner, asin):
    identity = owner, asin
    return inventories(data_dir, settings, (identity,))[identity]


def preferred_playable(groups):
    candidates = [group for group in groups if group.counts_as_backup and group.playable and group.is_available]
    return min(candidates, key=lambda group: (len(group.files) != 1, group.format != "M4B", group.kind != "conversion"), default=None)


def source_associations(data_dir, settings, sources):
    """Recognize individually converted inputs by a single known book identity."""
    found = {path_key(source): {} for source in sources}
    accounts = {account.get("id") for account in settings.get("audible_accounts", ()) if isinstance(account, dict)}

    def register(owner, asin, group):
        if not isinstance(owner, str) or not isinstance(asin, str) or not group.is_audio:
            return
        if "audible_accounts" in settings and owner not in accounts:
            return
        for file in group.files:
            if path_key(file) in found and group.available(file):
                matches = found[path_key(file)]
                identity = owner, asin
                matches[identity] = matches.get(identity, False) or (len(group.files) == 1 and group.counts_as_backup)

    for entry, portable, row in receipt_rows(data_dir):
        for group in receipt_groups(entry, portable, row):
            register(row.get("account_id"), row.get("asin"), group)
    for owner, asin, group in matched_groups(settings):
        register(owner, asin, group)
    result = {}
    for name, matches in found.items():
        if len(matches) == 1:
            (owner, asin), complete = next(iter(matches.items()))
            result[name] = {"account_id": owner, "asin": asin, "complete": complete}
    return result


def output_receipt_path(data_dir, job_id):
    identity = sha256(job_id.encode("utf-8")).hexdigest()
    return data_dir / "Receipts" / f"book-output-{identity}.json"


def saved_output_group(data_dir, job_id, association, *, edited=False):
    entry = output_receipt_path(data_dir, job_id)
    try:
        row = read_json(entry)
    except (OSError, ValueError):
        return ()
    if not isinstance(row, dict) or any(row.get(key) != association[key] for key in ("account_id", "asin")):
        return ()
    kind = "edited" if edited else "conversion"
    return next((group.files for group in receipt_groups(entry, False, row)
                 if group.kind == kind and group.is_available), ())


def save_output_group(data_dir, job_id, association, root, paths, *, edited=False, external=False):
    owner, asin = association.get("account_id"), association.get("asin")
    if not isinstance(owner, str) or not owner or not isinstance(asin, str) or not asin:
        raise ValueError(tr("Choose an existing library book for this output."))
    root = Path(root).resolve(strict=True)
    paths = tuple(Path(path) for path in paths)
    if not paths or any(not path.is_relative_to(root) or path.resolve(strict=True) != path for path in paths):
        raise ValueError(tr("The saved output no longer matches the destination."))
    names = [str(path) for path in paths]
    path = output_receipt_path(data_dir, job_id)
    write_json(path, {
        "account_id": owner, "asin": asin, "root": str(root), "origin": "linked" if external else "book-output",
        "groups": {"edited" if edited else "conversion": names},
        "complete_backup": bool(association.get("complete")) and not edited,
        "saved_at": datetime.now().astimezone().isoformat(),
        "sizes": {name: item.stat().st_size for name, item in zip(names, paths, strict=True)},
        "managed_files": [] if external else names,
    })


def link_group(data_dir, owner, asin, files, kind, *, complete=True):
    paths = tuple(dict.fromkeys(Path(path).resolve(strict=True) for path in files))
    if not paths or not all(path.is_file() for path in paths) or not known_kind(kind):
        raise ValueError(tr("Choose existing files to link."))
    names = [str(path) for path in paths]
    identity = sha256("\0".join((owner, asin, kind, *map(path_key, paths))).encode("utf-8")).hexdigest()
    entry = data_dir / "Receipts" / f"book-link-{identity}.json"
    write_json(entry, {"account_id": owner, "asin": asin, "origin": "linked", "groups": {kind: names},
                       "complete_backup": complete,
                       "sizes": {str(path): path.stat().st_size for path in paths}})
    return entry


def replace_group_references(data_dir, owner, asin, group, paths, *, kind=None):
    """Reconcile matching receipt groups while keeping other books and files intact."""
    old_names = list(map(str, group.files))
    new_names = list(map(str, paths))

    def matches(row):
        return (isinstance(row, dict) and (row.get("account_id"), row.get("asin")) == (owner, asin)
                and isinstance(row.get("groups"), dict) and row["groups"].get(group.kind) == old_names)

    entries = dict.fromkeys(entry for entry, _portable, row in receipt_rows(data_dir) if matches(row))
    if not entries:
        raise ValueError(tr("The saved file record changed. Refresh the list and try again."))
    changed = False
    for entry in entries:
        document = read_json(entry)
        if not isinstance(document, dict):
            continue
        portable = isinstance(document.get("portable_receipts"), list)
        rows = document["portable_receipts"] if portable else [document]
        edited = False
        for row in rows:
            if not matches(row):
                continue
            groups = row["groups"]
            managed = row.get("managed_files", groups.get("conversion", ()))
            groups.pop(group.kind)
            if new_names:
                replacement = kind or group.kind
                groups[replacement] = list(dict.fromkeys([*groups.get(replacement, []), *new_names]))
            used = {name for names in groups.values() if isinstance(names, list)
                    for name in names if isinstance(name, str)}
            if isinstance(row.get("files"), list):
                row["files"] = list(dict.fromkeys([*(name for name in row["files"] if name in used), *new_names]))
            sizes = row.get("sizes", {})
            sizes = {name: size for name, size in sizes.items() if name in used} if isinstance(sizes, dict) else {}
            for file in paths:
                if (name := str(file)) not in sizes and (metadata := snapshot(file)) is not None:
                    sizes[name] = metadata.st_size
            row["sizes"] = sizes
            if not portable and isinstance(managed, (tuple, list)):
                row["managed_files"] = [name for name in managed if name in used]
            if isinstance(row.get("completed"), list):
                steps = {group.kind}
                player = {"audio": "open-original", "conversion": "open-converted"}
                if group.kind in player:
                    steps.add(player[group.kind])
                row["completed"] = [step for step in row["completed"] if step not in steps]
                if new_names and (kind is None or kind == group.kind):
                    row["completed"].append(group.kind)
            edited = True
        if edited:
            if portable:
                document["portable_receipts"] = [row for row in rows
                                                 if not isinstance(row, dict) or row.get("groups")]
            write_json(entry, document)
            changed = True
    if not changed:
        raise ValueError(tr("The saved file record changed. Refresh the list and try again."))


def remove_missing_references(data_dir, owner, asin, group):
    missing = set(group.missing_files)
    if not missing:
        return False
    surviving = tuple(path for path in group.files if path not in missing)
    replace_group_references(data_dir, owner, asin, group, surviving,
                             kind=incomplete_kind(group.kind) if group.is_audio else group.kind)
    return True


def can_recycle(group, data_dir, settings):
    if not group.managed or group.receipt is None or group.root is None or not group.is_available:
        return False
    paths = {path_key(path) for path in group.files}
    try:
        for path in group.files:
            entry = path.lstat()
            if (path.resolve(strict=True) != path or not path.is_relative_to(group.root)
                    or not stat.S_ISREG(entry.st_mode)
                    or getattr(entry, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
                return False
        for entry, portable, row in receipt_rows(data_dir):
            for other in receipt_groups(entry, portable, row):
                if (entry != group.receipt or other.identity != group.identity) and paths.intersection(map(path_key, other.files)):
                    return False
        return not any(paths.intersection(map(path_key, matched.files)) for _, _, matched in matched_groups(settings))
    except (OSError, ValueError, RuntimeError):
        return False


def last_backup(group, copies):
    if not group.counts_as_backup or not group.is_audio or not group.is_available:
        return False
    files = {path_key(path) for path in group.files}
    return not any(other.counts_as_backup and other.is_audio and other.is_available and
                   files.isdisjoint(map(path_key, other.files)) for other in copies)


def recycle_group(group, data_dir, settings, recycle):
    if not can_recycle(group, data_dir, settings):
        raise ValueError(tr("This copy is no longer available to move to the {0}.", tr(TRASH)))
    value = read_json(group.receipt)
    if not isinstance(value, dict) or value.get("groups", {}).get(group.kind) != list(map(str, group.files)):
        raise ValueError(tr("The saved file record changed. Refresh the list and review the copy again."))
    revisions = [(path, path.lstat()) for path in group.files]
    if not all(recycle(path, revision) for path, revision in revisions):
        raise ValueError(tr("DownAudible could not move every file to the {0}. Refresh the list to check which files remain.", tr(TRASH)))
    names = {str(path) for path in group.files}
    del value["groups"][group.kind]
    if not value["groups"]:
        group.receipt.unlink(missing_ok=True)
        return
    for field in ("files", "managed_files"):
        if isinstance(value.get(field), list):
            value[field] = [path for path in value[field] if path not in names]
    if isinstance(value.get("sizes"), dict):
        value["sizes"] = {name: size for name, size in value["sizes"].items() if name not in names}
    if isinstance(value.get("completed"), list):
        value["completed"] = [step for step in value["completed"] if step != group.kind]
    write_json(group.receipt, value)


def receipt_index(data_dir):
    receipts = {}
    saved_pdfs = {}
    linked_audio = {}
    for value in archive_receipts(data_dir):
        try:
            root, account, asin = (value.get(key) for key in ("root", "account_id", "asin"))
            if value.get("origin") == "linked" and account and asin and value.get("complete_backup") is not False:
                sizes = value.get("sizes", {})
                for kind in ("linked_audio", "audio", "conversion", "matched"):
                    paths = tuple(Path(path) for path in value.get("groups", {}).get(kind, []))
                    if paths and all(path.is_absolute() for path in paths) and isinstance(sizes, dict):
                        linked_audio.setdefault((account, asin), []).append(ArchiveCopy(paths, sizes, original=False))
            if not root or not account or not asin:
                continue
            root = Path(root).resolve()
            groups, sizes = value.get("groups", {}), value.get("sizes", {})
            if not isinstance(sizes, dict):
                sizes = {}
            for filename in groups.get("pdf", ()):
                path = Path(filename)
                if path.is_relative_to(root) and path.suffix.casefold() == ".pdf":
                    saved_pdfs.setdefault((root, account, asin), []).append((path, sizes))
            for name in ("audio", "conversion", "matched"):
                if value.get("complete_backup") is False:
                    continue
                files = tuple(Path(file) for file in groups.get(name, ()))
                if not files or not all(path.is_relative_to(root) for path in files):
                    continue
                group_sizes = {str(path): sizes[str(path)] for path in files if str(path) in sizes}
                copy = ArchiveCopy(files, group_sizes, original=name == "audio")
                receipts.setdefault((root, account, asin), []).append(copy)
        except (ValueError, OSError, AttributeError, TypeError, RuntimeError):
            continue
    return receipts, saved_pdfs, linked_audio
