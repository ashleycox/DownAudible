"""Read and write DownAudible's portable archive index and copy verified files."""

from dataclasses import asdict, dataclass
from hashlib import sha256
from pathlib import Path, PurePosixPath
from tempfile import NamedTemporaryFile
from uuid import uuid4
import json
import os
import re
import unicodedata

from .localization import tr
from .state import write_json

INDEX_NAME = "DownAudible Archive.json"
LIBRARY_DIRECTORY = "DownAudible Library"
AUDIO = {".aa", ".aax", ".aaxc", ".m4a", ".m4b", ".mp3"}
PLAYABLE = {".m4a", ".m4b", ".mp3"}
EXTRAS = {"cover": {".jpg", ".jpeg", ".png", ".webp"}, "pdf": {".pdf"},
          "chapters": {".json"}, "annotations": {".json"}}
INDEX_LIMIT = 64 * 1024 * 1024
RESERVED_WINDOWS_NAMES = re.compile(r"CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³]", re.I)


def key(text):
    return unicodedata.normalize("NFC", text).casefold()


def windows_reserved(name):
    return RESERVED_WINDOWS_NAMES.fullmatch(name.partition(".")[0].strip()) is not None


def relative_path(value):
    if not isinstance(value, str) or not value or len(value.encode("utf-8", errors="replace")) > 4096:
        raise ValueError(tr("The archive index contains an invalid file path."))
    parts = value.split("/")
    if any(not part or part.endswith((".", " ")) or windows_reserved(part)
           or any(ord(character) < 32 or 0xD800 <= ord(character) <= 0xDFFF or character in '\\:<>"|?*' for character in part)
           for part in parts):
        raise ValueError(tr("The archive index contains an unsafe file path."))
    return parts


def contained_path(root, relative):
    path = root
    for part in relative_path(relative):
        path = path / part
        if path.is_symlink() or (hasattr(path, "is_junction") and path.is_junction()):
            raise ValueError(tr("The archive path uses a link: {0}", relative))
    return path


def digest(path, cancel=None):
    checksum = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            check_cancel(cancel)
            checksum.update(chunk)
    return checksum.hexdigest()


def check_cancel(cancel):
    if cancel is not None and cancel.is_set():
        raise InterruptedError(tr("The archive operation was cancelled."))


@dataclass(frozen=True)
class Member:
    path: str
    bytes: int
    sha256: str | None = None

    @classmethod
    def read(cls, value, *, root=None, unsafe=None):
        if not isinstance(value, dict):
            raise ValueError(tr("The archive index contains an invalid file entry."))
        path, size, expected = (value.get(name) for name in ("path", "bytes", "sha256"))
        try:
            if root is None:
                relative_path(path)
            else:
                contained_path(root, path)
        except ValueError:
            if unsafe is None or not isinstance(path, str):
                raise
            unsafe.add(path)
        if key(path) == key(INDEX_NAME):
            raise ValueError(tr("An archive index cannot list itself as a companion file."))
        if type(size) is not int or size <= 0 or size > (1 << 63) - 1:
            raise ValueError(tr("The archive index contains an invalid file size."))
        if expected is not None and (not isinstance(expected, str) or not re.fullmatch("[0-9a-f]{64}", expected)):
            raise ValueError(tr("The archive index contains an invalid checksum."))
        return cls(path, size, expected)

    @classmethod
    def capture(cls, root, path, hashes, cancel=None):
        check_cancel(cancel)
        try:
            relative = path.relative_to(root).as_posix()
            path = contained_path(root, relative)
            before = path.stat()
            if not path.is_file() or before.st_size <= 0:
                return None
            checksum = digest(path, cancel) if hashes else None
            after = path.stat()
            if (before.st_size, before.st_mtime_ns, before.st_ino) != (after.st_size, after.st_mtime_ns, after.st_ino):
                return None
            return cls(relative, before.st_size, checksum)
        except InterruptedError:
            raise
        except (OSError, ValueError):
            return None

    def matches(self, root, cancel=None):
        try:
            path = contained_path(root, self.path)
            return path.is_file() and path.stat().st_size == self.bytes and (
                self.sha256 is None or digest(path, cancel) == self.sha256
            )
        except InterruptedError:
            raise
        except (OSError, ValueError):
            return False


@dataclass(frozen=True)
class AudioGroup:
    kind: str
    files: list[Member]


@dataclass(frozen=True)
class Extra:
    role: str
    label: str
    file: Member


@dataclass(frozen=True)
class Title:
    asin: str
    title: str
    authors: list[str]
    marketplace: str
    audio: list[AudioGroup]
    extras: list[Extra]

    @property
    def members(self):
        return [file for group in self.audio for file in group.files] + [extra.file for extra in self.extras]


def parse_index(root, value, *, unsafe=None):
    if not isinstance(value, dict) or type(value.get("version")) is not int or value["version"] != 1:
        raise ValueError(tr("This archive index version is unsupported."))
    if not isinstance(value.get("books"), list):
        raise ValueError(tr("The archive index has no list of books."))
    books, identities, paths = [], set(), {}
    for item in value["books"]:
        if not isinstance(item, dict):
            raise ValueError(tr("The archive index contains an invalid book."))
        asin, title, marketplace = (item.get(name) for name in ("asin", "title", "marketplace"))
        if (not all(isinstance(text, str) and text.strip() and len(text) <= 4096
                    for text in (asin, title, marketplace)) or len(asin) > 64 or len(marketplace) > 16):
            raise ValueError(tr("The archive index contains invalid book details."))
        identity = (key(marketplace), key(asin))
        if identity in identities:
            raise ValueError(tr("The archive index repeats a book."))
        identities.add(identity)
        authors = item.get("authors")
        if not isinstance(authors, list) or any(not isinstance(author, str) or len(author) > 4096 for author in authors):
            raise ValueError(tr("The archive index contains invalid authors."))
        if not isinstance(item.get("audio"), list) or not isinstance(item.get("extras"), list):
            raise ValueError(tr("The archive index contains invalid book files."))
        audio, extras = [], []
        for group in item["audio"]:
            if (not isinstance(group, dict) or group.get("kind") not in ("original", "converted", "matched")
                    or not isinstance(group.get("files"), list) or not group["files"]):
                raise ValueError(tr("The archive index contains an invalid audio copy."))
            files = [Member.read(file, root=root, unsafe=unsafe) for file in group["files"]]
            if (len({key(file.path) for file in files}) != len(files)
                    or any(PurePosixPath(file.path).suffix.lower() not in AUDIO for file in files)):
                raise ValueError(tr("The archive index contains an invalid audio copy."))
            audio.append(AudioGroup(group["kind"], files))
        for item_extra in item["extras"]:
            if (not isinstance(item_extra, dict) or not isinstance(item_extra.get("role"), str)
                    or item_extra["role"] not in EXTRAS or not isinstance(item_extra.get("label"), str)):
                raise ValueError(tr("The archive index contains an invalid companion file."))
            file = Member.read(item_extra.get("file"), root=root, unsafe=unsafe)
            if PurePosixPath(file.path).suffix.lower() not in EXTRAS[item_extra["role"]]:
                raise ValueError(tr("The archive index contains an invalid companion file."))
            extras.append(Extra(item_extra["role"], item_extra["label"], file))
        book = Title(asin, title, authors, marketplace, audio, extras)
        for file in book.members:
            previous = paths.setdefault(key(file.path), file)
            if previous != file:
                raise ValueError(tr("The archive index has conflicting entries for one file."))
        if unsafe:
            audio[:] = [group for group in audio if all(file.path not in unsafe for file in group.files)]
            extras[:] = [extra for extra in extras if extra.file.path not in unsafe]
            if not audio and not extras:
                continue
        books.append(book)
    return books


def _load_index(root):
    index = contained_path(root, INDEX_NAME)
    if not index.is_file() or index.stat().st_size > INDEX_LIMIT:
        raise ValueError(tr("The archive index is invalid or too large."))
    data = index.read_bytes()
    unsafe = set()
    books = parse_index(root, json.loads(data), unsafe=unsafe)
    return books, data if unsafe else None


def load_index(root):
    books, _ = _load_index(root)
    if not books:
        raise ValueError(tr("No complete saved audio or companion files were found in this archive folder."))
    return books


def save_index(root, books):
    if not books:
        raise ValueError(tr("No complete saved audio or companion files were found in this archive folder."))
    index = contained_path(root, INDEX_NAME)
    parse_index(root, {"version": 1, "books": [asdict(book) for book in books]})
    fresh_files = {file.path: file for book in books for file in book.members}
    combined = {(key(book.marketplace), key(book.asin)): book for book in books}
    existing, original = _load_index(root) if index.exists() else ([], None)
    for old in existing:
        identity = (key(old.marketplace), key(old.asin))
        current = combined.get(identity)
        groups = current.audio.copy() if current else []
        extras = current.extras.copy() if current else []
        for group in old.audio:
            updated = AudioGroup(group.kind, [fresh_files.get(file.path, file) for file in group.files])
            if updated not in groups:
                groups.append(updated)
        for extra in old.extras:
            updated = Extra(extra.role, extra.label, fresh_files.get(extra.file.path, extra.file))
            if updated not in extras:
                extras.append(updated)
        metadata = current or old
        combined[identity] = Title(metadata.asin, metadata.title, metadata.authors, metadata.marketplace, groups, extras)
    document = {"version": 1, "books": [asdict(book) for book in combined.values()]}
    parse_index(root, document)
    if original is not None:
        with (root / f"DownAudible Archive Before Path Recovery-{uuid4()}.json").open("xb") as backup:
            backup.write(original)
            backup.flush()
            os.fsync(backup.fileno())
    write_json(index, document, max_bytes=INDEX_LIMIT)


def verified_receipts(root, account, books, cancel=None):
    """Build local receipts only for complete copies and available companion files."""
    receipts, verified = [], {}

    def available(file):
        if file not in verified:
            verified[file] = contained_path(root, file.path) if file.matches(root, cancel) else None
        return verified[file]

    def append(book, group, files):
        check_cancel(cancel)
        locations = [available(file) for file in files]
        if None not in locations:
            paths = list(map(str, locations))
            receipts.append({"root": str(root), "account_id": account, "asin": book.asin,
                             "groups": {group: paths}, "sizes": dict(zip(paths, (file.bytes for file in files), strict=True))})

    for book in books:
        for group in book.audio:
            append(book, {"original": "audio", "converted": "conversion", "matched": "matched"}[group.kind], group.files)
        for extra in book.extras:
            label = extra.role
            if label == "cover":
                size = extra.label.removeprefix("cover-")
                if size.isdecimal():
                    label = f"cover-{size}"
            append(book, label, [extra.file])
    return receipts


@dataclass(frozen=True)
class Copy:
    source: Path
    destination: Path
    checksum: str
    current_checksum: str | None = None


def prepare_repair(source, destination, books, cancel=None, *, paths=None):
    if source == destination or source.is_relative_to(destination) or destination.is_relative_to(source):
        raise ValueError(tr("Choose separate archive and backup folders."))
    copies, skipped, seen = [], [], set()
    for book in books:
        for member in book.members:
            check_cancel(cancel)
            if paths is not None and member.path.casefold() not in paths:
                continue
            if member.path in seen:
                continue
            seen.add(member.path)
            original = contained_path(source, member.path)
            target = contained_path(destination, member.path)
            if not member.matches(source, cancel):
                skipped.append(tr("{0} needs a valid backup copy", member.path))
                continue
            expected = member.sha256 or digest(original, cancel)
            if target.exists() and not target.is_file():
                skipped.append(tr("{0} is blocked by an existing folder", member.path))
                continue
            current = digest(target, cancel) if target.is_file() else None
            if current != expected:
                copies.append(Copy(original, target, expected, current))
    return copies, skipped


def safe_component(name):
    text = re.sub(r'[<>:"/\\|?*\x00-\x1f]', "_", unicodedata.normalize("NFC", name)).strip(". ")
    text = text.encode("utf-8")[:80].decode("utf-8", errors="ignore").strip(". ")
    if windows_reserved(text):
        text = "_" + text
    return text or "Audiobook"


def prepare_player(destination, books, cancel=None):
    copies, skipped, destinations = [], [], set()
    for asin, title, authors, sources in books:
        check_cancel(cancel)
        if not sources or any(file.suffix.lower() not in PLAYABLE or not file.is_file() for file in sources):
            skipped.append(tr("{0} has no complete playable copy", title))
            continue
        parent = f"{safe_component(authors[0] if authors else 'Unknown Author')}/{safe_component(title)} ({safe_component(asin)})"
        planned = []
        group_destinations = set()
        identical = 0
        for number, source in enumerate(sources, 1):
            stem = safe_component(source.stem)
            if len(sources) > 1:
                stem = f"{number:03d} - {stem}"
            target = contained_path(destination, f"{parent}/{stem}{source.suffix.lower()}")
            variant = key(str(target))
            if variant in destinations or variant in group_destinations or source.resolve() == target.resolve():
                planned = None
                break
            group_destinations.add(variant)
            expected = digest(source, cancel)
            if target.exists():
                if not target.is_file() or digest(target, cancel) != expected:
                    planned = None
                    break
                identical += 1
            else:
                planned.append(Copy(source, target, expected))
        if planned is None:
            skipped.append(tr("{0} conflicts with files at the destination", title))
        else:
            copies.extend(planned)
            destinations.update(group_destinations)
            if identical:
                skipped.append(tr("{0} already has 1 matching file at the destination", title) if identical == 1 else
                               tr("{0} already has {1} matching files at the destination", title, identical))
    return copies, skipped


def move_new(source, target):
    if os.name == "nt":
        source.rename(target)
    else:
        os.link(source, target)
        source.unlink()


def perform_copies(copies, destination, cancel=None):
    """Commit one verified file at a time and preserve any damaged destination."""
    copied = 0
    for item in copies:
        check_cancel(cancel)
        if not item.source.is_file():
            raise ValueError(tr("{0} moved after the preview.", item.source.name))
        target = contained_path(destination, item.destination.relative_to(destination).as_posix())
        target.parent.mkdir(parents=True, exist_ok=True)
        contained_path(destination, item.destination.relative_to(destination).as_posix())
        if item.current_checksum is None:
            if target.exists():
                raise FileExistsError(tr("A file appeared at {0}. Review the copy again.", target.name))
        elif not target.is_file() or digest(target, cancel) != item.current_checksum:
            raise ValueError(tr("{0} changed after the preview. Review the repair again.", target.name))
        damaged = None
        temporary = None
        try:
            checksum = sha256()
            with NamedTemporaryFile(dir=target.parent, prefix=".downaudible-copy-", delete=False) as output:
                temporary = Path(output.name)
                with item.source.open("rb") as source:
                    for chunk in iter(lambda: source.read(1024 * 1024), b""):
                        check_cancel(cancel)
                        checksum.update(chunk)
                        output.write(chunk)
                output.flush()
                os.fsync(output.fileno())
            if checksum.hexdigest() != item.checksum:
                raise ValueError(tr("{0} changed while being copied.", item.source.name))
            contained_path(destination, item.destination.relative_to(destination).as_posix())
            if item.current_checksum is not None:
                if not target.is_file() or digest(target, cancel) != item.current_checksum:
                    raise ValueError(tr("{0} changed while being copied. Review the repair again.", target.name))
                for suffix in range(1, 1001):
                    name = target.with_name(f"{target.name}.damaged-{suffix}")
                    try:
                        move_new(target, name)
                        damaged = name
                        break
                    except FileExistsError:
                        continue
                if damaged is None:
                    raise FileExistsError(tr("No safe location was available to preserve {0}.", target.name))
            try:
                move_new(temporary, target)
            except OSError:
                if damaged is not None and not target.exists():
                    move_new(damaged, target)
                raise
            copied += 1
        finally:
            if temporary is not None:
                temporary.unlink(missing_ok=True)
    return copied
