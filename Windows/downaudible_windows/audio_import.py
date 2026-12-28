"""Local discovery and reviewed imports. Only explicitly approved moves retire source files."""
from collections import defaultdict
from dataclasses import dataclass, replace
from hashlib import sha256
from pathlib import Path
import re
from time import sleep
from uuid import uuid4

from .localization import tr
from .archive import match_books
from .book_files import archive_receipts, link_group, matched_groups, ordered_paths
from .media_recycle import recycle_source
from .portable_archive import Copy, digest, perform_copies
from .state import read_json, write_json


def revision(path):
    info = path.lstat()
    if path.is_symlink() or path.resolve() != path or not info.st_size:
        raise ValueError(tr("Review {0} again after it finishes copying.", path.name))
    return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns]


@dataclass
class Choice:
    files: list
    revisions: list
    asin: str | None
    reason: str
    selected: bool
    incomplete: bool

    def destinations(self, layout, book):
        paths = []
        for number, file in enumerate(self.files, 1):
            multi = len(self.files) > 1
            chapter = multi and file.format in ("mp3", "m4a", "m4b")
            target = layout.destination(book, file.format, number if chapter else None,
                                        file.title if chapter else None, number if multi and not chapter else None,
                                        file.path.name, occupied=paths)
            paths.append(file.path if target.parent == file.path.parent else target)
        return paths


def proposals(audio, books, existing, cancel=None):
    groups = defaultdict(dict)
    by_id = {book["asin"].upper(): book for book in books}
    for item in audio:
        stem = item.path.stem
        part = re.fullmatch(r"(.+?)[ _.-]+(?:part|chapter|track)[ _.-]*(\d{1,5})(?:[ _.-]+of[ _.-]+(\d{1,5}))?", stem, re.I)
        if part:
            item = replace(item, collection=item.collection or part[1], track_number=int(part[2]),
                           track_total=int(part[3]) if part[3] else item.track_total, is_segment=True)
        elif item.track_number is None:
            prefix = re.match(r"^(?:part|chapter|track)?[ _.-]*(\d{1,3})(?:[ _.-]|$)", stem, re.I)
            if prefix:
                item = replace(item, track_number=int(prefix[1]))
        numbered = item.track_number is not None or item.is_segment
        key = (item.path.parent, item.asin, item.collection, item.format) if numbered and not item.edited else item.path
        groups[key][item.path] = item
    results = []
    for group in groups.values():
        files = sorted((group[p] for p in ordered_paths(group)), key=lambda item: item.track_number or 0)
        first = files[0]
        numbers = [item.track_number for item in files if item.track_number is not None]
        incomplete = (any(item.edited or (item.track_total and item.track_total != len(files)) for item in files)
                      or bool(len(files) > 1 and numbers and numbers != list(range(1, len(files) + 1)))
                      or (len(files) == 1 and first.is_segment))
        durations = [item.duration_seconds for item in files]
        candidate = replace(first, title=first.collection or first.title, collection=first.title, is_segment=False,
                            duration_seconds=sum(durations) if all(durations) else None)
        identified = by_id.get(first.asin.upper()) if first.asin else None
        candidates = [identified] if identified else books
        asin = None if incomplete else next(iter(match_books(candidates, [candidate], cancel=cancel)), None)
        reason = ("Edited or incomplete set" if incomplete else "Choose a book or skip" if not asin else
                  "Another copy is saved" if asin in existing else
                  "Audible identifier" if first.asin else "Title and book details")
        results.append(Choice(files, [revision(item.path) for item in files], asin, reason,
                              bool(asin and asin not in existing), incomplete))
        if asin:
            existing.add(asin)
    return results


def discover(tools, folder, data_dir, settings, owner, books, automatic=False, cancel=None):
    existing = set(settings["matches"].get(owner, {}))
    known = set()
    copies = []
    for row in archive_receipts(data_dir):
        for paths in row.get("groups", {}).values():
            known.update(map(Path, paths))
        if row.get("account_id") == owner:
            existing.add(row.get("asin"))
            if row.get("complete_backup", True):
                copies.extend((row.get("asin"), list(map(Path, paths))) for kind, paths in row.get("groups", {}).items()
                              if paths and kind in ("audio", "conversion", "linked_audio"))
    for account, asin, group in matched_groups(settings):
        known.update(group.files)
        if account == owner:
            existing.add(asin)
            copies.append((asin, list(group.files)))
    missing = missing_copies(data_dir, owner, copies, {book["asin"] for book in books})
    dismissed = settings.get("reviewed_files", {}).get(owner, {}) if automatic else {}
    paths = [path for path in tools.audio_paths(folder, cancel=cancel) if path not in known and path.stat().st_size]
    before = {path: revision(path) for path in paths}
    parents = {path.parent for path in paths if dismissed.get(str(path)) != before[path]}
    candidates = [path for path in paths if path.parent in parents]
    if not candidates:
        return []
    if automatic:
        sleep(2)
    audio = tools.scan_files(candidates, cancel)
    result = proposals(audio, books, existing, cancel)
    for choice in result:
        ids = missing.get(tuple(map(tuple, choice.revisions)), set())
        if choice.incomplete or len(ids) != 1:
            continue
        asin, = ids
        if all(not file.asin or file.asin.upper() == asin.upper() for file in choice.files):
            choice.asin, choice.selected = asin, False
            choice.reason = "Previously saved at another location"
    return result if all(before[path] == revision(path) for path in candidates) else []


def missing_copies(data_dir, owner, copies, books):
    """Keep file identities local. Match only fully missing sets in their original order."""
    key = sha256(owner.encode()).hexdigest()
    cache = data_dir / "File Identities" / f"{key}.json"
    previous = read_json(cache) or {}
    current = {}
    missing = defaultdict(set)
    for asin, paths in copies:
        if not paths or asin not in books:
            continue
        absent = True
        for path in paths:
            name = str(path)
            try:
                current[name] = revision(path)
                absent = False
            except (OSError, ValueError):
                if name in previous:
                    current[name] = previous[name]
        if absent and all(str(path) in previous for path in paths):
            missing[tuple(tuple(previous[str(path)]) for path in paths)].add(asin)
    if current != previous:
        write_json(cache, current)
    return missing


def apply(data_dir, owner, layout, choice, book, action, cancel=None, checkpoint=None, client=None):
    paths = [file.path for file in choice.files]
    if choice.incomplete or not choice.asin or choice.asin != book["asin"] or choice.revisions != list(map(revision, paths)):
        raise ValueError(tr("The selected files changed. Review them again."))
    if action == "Link in Place":
        link_group(data_dir, owner, choice.asin, paths, "linked_audio")
        return
    targets = choice.destinations(layout, book)
    copies = [Copy(p, t, digest(p, cancel)) for p, t in zip(paths, targets) if p != t]
    perform_copies(copies, layout.root, cancel)
    if choice.revisions != list(map(revision, paths)) or any(digest(c.destination, cancel) != c.checksum for c in copies):
        raise ValueError(tr("An imported file changed. The original files have been kept."))
    if client:
        from .jobs import voucher_reference
        for copy in copies:
            if copy.source.suffix.lower() == ".aaxc":
                ref = voucher_reference(copy.source)
                if client.has_session(ref):
                    client.save_session(voucher_reference(copy.destination), client.session(ref))
    names = list(map(str, targets))
    kind = "audio" if choice.files[0].format in ("aa", "aax", "aaxc") else "conversion"
    row = {"asin": choice.asin, "account_id": owner, "root": str(layout.root), "files": names,
           "groups": {kind: names}, "sizes": {str(p): p.stat().st_size for p in targets},
           "managed_files": [str(c.destination) for c in copies], "completed": [kind]}
    entry = data_dir / "Receipts" / f"import-{uuid4().hex}.json"
    write_json(entry, row)
    if read_json(entry) != row:
        raise ValueError(tr("Could not verify the new file record."))
    if checkpoint:
        checkpoint()
    if action == "Move":
        for copy in copies:
            info = copy.source.lstat()
            if (revision(copy.source) != choice.revisions[paths.index(copy.source)]
                    or digest(copy.source, cancel) != copy.checksum or digest(copy.destination, cancel) != copy.checksum
                    or not recycle_source(copy.source, info)):
                raise ValueError(tr("Imported the files but left {0} in place. Check the original folder.", copy.source))
