"""Archive planning and file changes. The UI owns the library lease."""
from collections import Counter
from pathlib import Path

try:
    import archive_service as service
except ImportError:
    from Scripts.Audible import archive_service as service

from .localization import tr
from .archive import ArchiveLayout
from .archive_transaction import transaction
from .book_files import receipt_rows, matched_groups
from .jobs import voucher_reference
from .media import ConversionOptions
from .media_recycle import recycle_source
from .state import conversion_outputs, output_id, output_labels, write_json


def edited(book, fields):
    if not fields:
        return book
    result = dict(book)
    if fields.get("artwork"):
        result["_artwork"] = fields["artwork"]
    for key in ("title", "authors", "narrators", "series", "seriesSequence"):
        if key in fields:
            text = fields[key].strip()
            result[key] = [v.strip() for v in text.split(";") if v.strip()] if key in ("authors", "narrators") else text
    return result


def audit_request(frame):
    account = frame.library.active_account_id
    if not account or frame.library.all_accounts:
        raise ValueError(tr("Select one account in the library first."))
    settings = frame.settings
    profile = settings["conversion"]
    outputs = [dict(id=output_id(item), label=label, recipe=ConversionOptions.read(item).output_recipe())
               for item, label in zip(conversion_outputs(profile), output_labels(profile), strict=True)]
    if frame.store:
        profile_id = settings.get("profile_ids", {}).get(account, account)
        saved = next((p for p in frame.store.document["profiles"] if p["id"] == profile_id), None)
        if saved is None:
            raise ValueError(tr("Reopen this library and select the account again."))
    else:
        saved = dict(books=frame.library.books, groups=[])
    return dict(action="audit", root=settings["archive_root"], profile=dict(saved, books=list(frame.library.books)),
                outputs=outputs, keepOriginal=settings["download"]["keepOriginal"] or not settings["download"]["convert"],
                includePDF=settings["download"]["downloadPDF"])


def matches_collection(row, rules):
    flags = {"Purchased": not row["plus"], "Audible Plus": row["plus"], "No Longer Listed": row["retired"],
             "Missing original": not row["original"], "Missing PDF": row["hasPDF"] and not row["pdf"],
             "Missing conversions": bool(row["missing"]), "Saved locally": bool(row["audio"])}
    return all(flags.get(rule, rule in row["missing"]) for rule in rules)


def complete(frame, rows, *, automatic=False):
    settings = frame.settings
    account = frame.library.active_account_id
    if not account or frame.library.all_accounts or frame.library._refresh_request:
        return 0
    config = settings["background"]
    pending = (frame.library.catalogue.get(account) or {}).get("pending", {})
    books = {b["asin"]: b for b in frame.library.books}
    jobs = []
    for row in rows:
        asin = row["asin"]
        book = books.get(asin)
        if not book or row["ignored"] or row["retired"]:
            continue
        new = bool(config["purchases"] and asin in pending and (not row["plus"] or config["plus"]))
        local = [str(Path(settings["archive_root"]) / name) for name in row["audio"]]
        local = local or list(map(str, frame.match_paths(book)))
        if local and not all(Path(path).is_file() for path in local):
            local = []
        if automatic and not new and (not config["convert"] or not local):
            continue
        missing = row["missing"] if not automatic or config["convert"] or (new and settings["download"]["convert"]) else []
        original = row["needOriginal"] and (not automatic or new)
        pdf = row["needPDF"] and (not automatic or new)
        if not (missing or original or pdf):
            continue
        if not book.get("isDownloadable") and not local:
            continue
        if original and not book.get("isDownloadable"):
            original = False
            if not missing and not pdf:
                continue
        options = dict(settings["download"], downloadAudio=bool(missing or original), convert=bool(missing),
                       keepOriginal=original, downloadPDF=pdf, open_after_saving="off")
        if not new:
            options.update(downloadAnnotations=False, downloadChapters=False, downloadCover=False)
        jobs.append(dict(kind="Download", title=book["title"], book=book, options=options, account_id=account,
                         matched_sources=[] if original else local, required_outputs=missing,
                         automatic_source="purchase" if new else "conversion",
                         pdf_backfill=not options["downloadAudio"]))
    if jobs:
        batch = dict(frame.queue_settings(), existing_files="reuse", automated=automatic, completing=True)
        if not frame.writable_library() or frame.queue.pending:
            return 0
        count = frame.queue.submit(jobs, batch)
        if not automatic:
            frame.show_transfers()
        return count
    return 0


def maintenance_ready(frame):
    if (not frame.store or frame.store.read_only or frame.queue.pending or frame._moving or frame.library._refresh_request
            or any(entry["status"] in {"Waiting", "Uploading"} for entry in frame.audiobookshelf.snapshot())):
        raise ValueError(tr("Open a writable library and finish active jobs and uploads first."))
    frame.store.verify()
    frame.save_library()


def protected(frame):
    root = frame.store.root
    return [p.relative_to(root).as_posix() for _, _, group in matched_groups(frame.settings)
            for p in group.files if p.is_relative_to(root)]


def storage_request(frame):
    config = frame.settings["background"]
    return dict(action="storage", profiles=frame.store.document["profiles"], root=str(frame.store.root),
                protected=protected(frame), cache=str(frame.data_dir / "Cache"),
                partial=str(frame.data_dir / "Partial Downloads"), age=config["age"], duplicates=config["duplicates"],
                staged=config["staged"], originalTags=config["original_tags"])


def remap_receipts(frame, moved, sizes, removed):
    root = frame.store.root
    absolute = lambda name: str(root / name)
    rename = {absolute(k): absolute(v) for k, v in moved.items()}
    deleted = {absolute(k) for k in removed}
    sizes = {absolute(k): n for k, n in sizes.items()}
    entries = {}
    for entry, portable, row in receipt_rows(frame.data_dir):
        entries.setdefault(entry, (portable, []))[1].append(row)
    updates = {}
    for entry, (portable, rows) in entries.items():
        changed = False
        for row in rows:
            paths = {name for files in row.get("groups", {}).values() for name in files}
            if not paths.intersection(set(rename) | deleted | set(sizes)):
                continue
            changed = True
            def updated(files):
                return [rename.get(name, name) for name in files if name not in deleted]
            for key in ("files", "managed_files"):
                if key in row:
                    row[key] = updated(row[key])
            for key, files in list(row["groups"].items()):
                files = updated(files)
                if files:
                    row["groups"][key] = files
                else:
                    del row["groups"][key]
                    row["completed"] = [c for c in row.get("completed", []) if c != key]
            row["sizes"] = {rename.get(p, p): sizes.get(p, n) for p, n in row.get("sizes", {}).items() if p not in deleted}
            row["sizes"].update({p: sizes[p] for p in paths.intersection(sizes)})
            row["cleanup"] = []
            if row.get("root") == str(root):
                row["files"] = updated(row.get("files", []))
        if changed:
            updates[entry] = {"portable_receipts": rows} if portable else rows[0]
    frame.store.transaction.protect(updates)
    for entry, value in updates.items():
        write_json(entry, value)
    frame.save_library()


def plan(frame):
    layout = ArchiveLayout.from_settings(frame.settings)
    groups = frame.store.document["profiles"]
    counts = Counter(path for profile in groups for group in profile["groups"] for path in group["paths"])
    counts.update(protected(frame))
    changes = []
    for profile in groups:
        books = {book["asin"]: edited(book, profile.get("edits", {}).get(book["asin"]))
                 for book in profile["books"] + profile.get("retired", [])}
        for group in profile["groups"]:
            if not group["managed"] or not group["complete"] or group["asin"] not in books:
                continue
            for i, (name, size) in enumerate(zip(group["paths"], group["sizes"]), 1):
                if counts[name] != 1:
                    continue
                source = service.checked(layout.root, name)
                if not source.is_file() or source.stat().st_size != size:
                    continue
                ext = source.suffix[1:].lower()
                multi = len(group["paths"]) > 1
                chapter = multi and group["kind"] == "converted"
                suffix = {"annotations": " - Annotations", "chapters": " - Chapters"}.get(group["kind"], "")
                dest = layout.destination(books[group["asin"]], ext, chapter_number=i if chapter else None,
                                          chapter_title=source.stem if chapter else None,
                                          part_number=i if multi and not chapter else None, original_name=source.name,
                                          name_suffix=suffix, preview=True)
                # The catalogue stores ordered chapter paths, not the raw chapter titles.
                if chapter and (not layout.chapter_filename_template or "{chapter}" in layout.chapter_filename_template):
                    dest = dest.with_name(source.name)
                if dest != source:
                    changes.append(dict(path=name, destination=dest.relative_to(layout.root).as_posix(),
                                        stamp=service.stamp(source), size=size))
    return changes


def apply_plan(frame, changes):
    store = frame.store
    root = store.root
    managed = {p for profile in store.document["profiles"] for group in profile["groups"]
               if group["managed"] and group["complete"] for p in group["paths"]}
    managed.difference_update(protected(frame))
    if any(item["path"] not in managed for item in changes):
        raise ValueError(tr("The selected files have changed. Review them again."))
    with transaction(frame, recycle_source, queues=True) as change:
        request = dict(root=str(root), changes=changes, journal=change.journal)
        items = service.prepare_changes(request)["items"]
        for item in items:
            if item["path"].lower().endswith(".aaxc"):
                client = frame.library.client
                key = voucher_reference(root / item["path"])
                if client.has_session(key):
                    client.save_session(voucher_reference(root / item["destination"]), client.session(key))
        undo = [dict(path=c["destination"], destination=c["path"], stamp=c["targetStamp"], size=c["size"]) for c in items]
        write_json(frame.data_dir / "Reorganisation.json", dict(root=str(root), library=store.document["libraryID"], changes=undo))
        moved = {item["path"]: item["destination"] for item in items}
        names = {str(root / source): str(root / dest) for source, dest in moved.items()}
        frame.queue.relocate(root, root, names, frame.runner, lambda folders: None)
        frame.audiobookshelf.relocate(names)
        service.check_retirement(dict(request, changes=items))
        remap_receipts(frame, moved, {}, [])
    return True


def update_tags(frame, owner, asin, fields, changes):
    with transaction(frame, recycle_source) as change:
        result = service.run(dict(action="tags", root=str(frame.store.root), encoder=str(frame.tools.ffmpeg),
                                  metadata=fields, changes=changes, journal=change.journal))
        if result.get("problem"):
            raise ValueError(result["problem"])
        frame.settings["edits"].setdefault(owner, {})[asin] = fields
        remap_receipts(frame, {}, {item["path"]: item["size"] for item in result["items"]}, [])
    return True


def cleanup(frame, items, age=None):
    frame.store.verify()
    root = frame.store.root
    partial = frame.data_dir / "Partial Downloads"
    folders = {"Partial": partial, "Staged audio": partial, "Original tags": root / "DownAudible Library/Original Tags"}
    request = storage_request(frame)
    if age is not None:
        request["age"] = age
    files = []
    if any(not i["safe"] or i["kind"] not in {*folders, "Duplicate"} for i in items):
        raise ValueError(tr("This file is protected."))
    for kind, folder in folders.items():
        selected = [item for item in items if item["kind"] == kind]
        if not selected:
            continue
        if folder.resolve() != folder:
            raise ValueError(tr("Check the temporary folder for links."))
        service.check_retirement(dict(request, root=str(folder), changes=selected))
        for item in selected:
            file = service.checked(folder, item["path"])
            files.append((item, file, file.lstat()))
    duplicates = [item for item in items if item["kind"] == "Duplicate"]
    if duplicates:
        with transaction(frame, recycle_source) as change:
            service.check_retirement(dict(request, changes=duplicates, journal=change.journal))
            remap_receipts(frame, {}, {}, [item["path"] for item in duplicates])
    for item, file, before in files:
        if service.stamp(file) != item["stamp"] or not recycle_source(file, before):
            raise ValueError(tr("Could not recycle {0}.", file.name))
    return True
