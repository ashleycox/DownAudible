"""Translate the portable catalogue into device-local profiles, receipts and offline snapshots."""
from collections import defaultdict
from copy import deepcopy
from hashlib import sha256
from pathlib import Path
from uuid import UUID, uuid4

from .localization import tr
from .book_files import archive_receipts, receipt_rows
from .library_catalog import Catalogue
from .portable_archive import AUDIO, EXTRAS, LIBRARY_DIRECTORY, contained_path
from .state import api_options, write_json

KINDS = {"audio": "original", "conversion": "converted", "linked_audio": "linked",
         "edited": "edited", "pdf": "pdf", "cover": "cover", "chapters": "chapters",
         "annotations": "annotations", "incomplete_audio-audio": "incomplete"}
LOCAL_KINDS = {value: key for key, value in KINDS.items()}


def identity():
    return str(uuid4()).upper()


def _strings(values):
    return isinstance(values, list) and all(isinstance(value, str) for value in values)


def _validate_profile(profile):
    for key in ("name", "marketplace"):
        if not isinstance(profile[key], str) or not profile[key].strip():
            raise ValueError(tr("Invalid library account."))
    for key in ("hidden", "ignored", "pending", "excluded"):
        if not _strings(profile[key]):
            raise ValueError(tr("Invalid {0} list.", key))
    for mapping in (profile["tags"], profile.get("collections", {})):
        if not isinstance(mapping, dict) or not all(_strings(items) for items in mapping.values()):
            raise ValueError(tr("Invalid tags or smart collections."))
    for fields in profile.get("edits", {}).values():
        if not isinstance(fields, dict) or not all(isinstance(v, str) for v in fields.values()):
            raise ValueError(tr("Invalid metadata edits."))
    for view in profile.get("views", {}).values():
        if (not isinstance(view, dict) or not isinstance(view.get("filters"), dict)
                or not all(isinstance(value, str) for value in view["filters"].values())
                or not all(isinstance(view.get(key), str) for key in ("search", "sort"))
                or not isinstance(view.get("reverse"), bool)):
            raise ValueError(tr("Invalid saved view."))
        if view.get("id") is not None:
            UUID(view["id"])
    titles = set()
    for books in (profile["books"], profile.get("retired", [])):
        if not isinstance(books, list):
            raise ValueError(tr("Invalid book list."))
        for book in books:
            asin = book["asin"]
            if (not isinstance(asin, str) or not asin or asin in titles or not isinstance(book["title"], str)
                    or not _strings(book["authors"]) or not _strings(book["narrators"])
                    or not isinstance(book["isDownloadable"], bool) or not isinstance(book["hasPDF"], bool)):
                raise ValueError(tr("Invalid or duplicate library title."))
            titles.add(asin)
    if not isinstance(profile["groups"], list):
        raise ValueError(tr("Invalid file groups."))


def _validate_paths(root, kind, paths):
    extensions = EXTRAS.get(kind, AUDIO)
    for path in paths:
        if path.partition("/")[0].casefold() == LIBRARY_DIRECTORY.casefold() or Path(path).suffix.lower() not in extensions:
            raise ValueError(tr("Invalid audiobook location."))
        contained_path(root, path)


def validate(document, root, *, recover_paths=False):
    profiles = []
    try:
        if document["version"] != 1 or not isinstance(document["profiles"], list):
            raise ValueError(tr("Unsupported DownAudible library version."))
        UUID(document["libraryID"])
        UUID(document["revision"])
        seen = set()
        for profile in document["profiles"]:
            key = UUID(profile["id"])
            _validate_profile(profile)
            if key in seen:
                raise ValueError(tr("Duplicate account or title in the library."))
            seen.add(key)
            groups = set()
            safe = []
            for group in profile["groups"]:
                if (not all(isinstance(group[k], str) and group[k] for k in ("id", "asin"))
                        or any(group.get(field) is not None and not isinstance(group[field], str)
                               for field in ("settings", "recipe", "outputID"))
                        or group["id"] in groups or not isinstance(group["sizes"], list)):
                    raise ValueError(tr("Invalid or duplicate file group."))
                groups.add(group["id"])
                paths = group["paths"]
                if (not _strings(paths) or not paths or group["kind"] not in LOCAL_KINDS or len(paths) != len(group["sizes"])
                        or any(type(n) is not int or n < 0 for n in group["sizes"])):
                    raise ValueError(tr("Invalid audiobook file group."))
                if (type(group["managed"]) is not bool or type(group["complete"]) is not bool
                        or (group["managed"] and group["kind"] == "linked")):
                    raise ValueError(tr("Invalid audiobook location."))
                try:
                    _validate_paths(root, group["kind"], paths)
                except ValueError:
                    if not recover_paths:
                        raise
                    continue
                safe.append(group)
            if recover_paths:
                profiles.append(profile if len(safe) == len(groups) else dict(profile, groups=safe))
    except (KeyError, TypeError, AttributeError) as exc:
        raise ValueError(tr("Invalid DownAudible library.")) from exc
    return dict(document, profiles=profiles) if recover_paths else document


def grouped_files(data, root):
    result = defaultdict(dict)
    for row in archive_receipts(data):
        account = row.get("account_id")
        asin = row.get("asin")
        if not account or not asin or (row.get("root") and Path(row["root"]) != root):
            continue
        for kind, names in row.get("groups", {}).items():
            if not names or not _strings(names):
                continue
            category = ("cover" if kind.startswith("cover-") else "incomplete" if kind.startswith("incomplete_audio-")
                        else "linked" if kind == "matched" else KINDS.get(kind))
            if not category:
                continue
            files = [Path(p) for p in names]
            try:
                paths = [file.relative_to(root).as_posix() for file in files]
                _validate_paths(root, category, paths)
            except ValueError:
                # Keep the whole copy in its local receipt if any part cannot travel with the library.
                continue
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
        saved = catalogue.get(owner)
        if saved is None:
            # A cache miss is never an instruction to empty an existing profile.
            previous = next((p for p in document["profiles"] if p["id"] == identifier), {})
            saved = previous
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
    validate(document, root)
    settings.setdefault("profile_ids", {})
    known = {identity: owner for owner, identity in settings.get("profile_ids", {}).items()}
    profiles = []
    rows = []
    for profile in document["profiles"]:
        owner = known.get(profile["id"], uuid4().hex)
        settings.setdefault("profile_ids", {})[owner] = profile["id"]
        profiles.append(dict(id=owner, name=profile["name"], marketplace=profile["marketplace"]))
        books = profile["books"]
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
    rebuild_snapshots(document, data, settings)
    write_json(data / "Receipts/Library.json", {"portable_receipts": rows})


def preserve_receipts(data, root):
    """Keep previous job records outside the restored library's active receipt index."""
    retired = data / "Superseded Receipts" / identity()
    for entry, portable, row in list(receipt_rows(data)):
        if entry.name == "Library.json" or portable:
            continue
        paths = [Path(p) for files in row.get("groups", {}).values() for p in files]
        inside = paths and all(path.is_relative_to(root) for path in paths)
        if inside or (row.get("root") and Path(row["root"]) == root and row.get("origin") != "linked"):
            retired.mkdir(parents=True, exist_ok=True)
            entry.rename(retired / entry.name)


def snapshots_match(document, data, settings):
    owners = {pid: owner for owner, pid in settings.get("profile_ids", {}).items()}
    catalogue = Catalogue(data / "Library Snapshots")
    for profile in document["profiles"]:
        saved = catalogue.get(owners.get(profile["id"]))
        if (not saved or [portable_book(b) for b in saved["books"]] != profile["books"]
                or saved.get("retired", []) != profile.get("retired", [])
                or set(saved["pending"]) != set(profile["pending"])):
            return False
    return True


def rebuild_snapshots(document, data, settings):
    # A damaged database must never be opened for updates. Publish a complete replacement.
    from tempfile import TemporaryDirectory
    owners = {pid: owner for owner, pid in settings["profile_ids"].items()}
    folder = data / "Library Snapshots"
    folder.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=folder) as temp:
        catalogue = Catalogue(Path(temp))
        for profile in document["profiles"]:
            owner = owners[profile["id"]]
            books = profile["books"]
            entry = catalogue.record(owner, books, api_options(settings), persist=False)
            pending = set(profile["pending"])
            entry["pending"] = {b["asin"]: b["title"] for b in books if b["asin"] in pending}
            entry["retired"] = profile.get("retired", [])
            catalogue.persist(owner, entry)
        path = folder / "Snapshots.sqlite"
        if document["profiles"]:
            (Path(temp) / path.name).replace(path)
        else:
            path.unlink(missing_ok=True)
