"""Local archive analysis shared by both apps. Never connects to Audible."""
import base64
from collections import Counter, defaultdict
from hashlib import sha256
import json
import os
import re
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time
from uuid import uuid4

AUDIO = {".m4a", ".m4b", ".mp3", ".aax", ".aaxc", ".aa"}
PLAYABLE = {".m4a", ".m4b", ".mp3"}


def stamp(path):
    stat = path.lstat()
    return f"{stat.st_dev}-{stat.st_ino}-{stat.st_size}-{stat.st_mtime_ns}"


def checked(root, name):
    path = root / name
    if (not name or Path(name).is_absolute() or ".." in Path(name).parts or path.resolve() != path
            or not path.is_relative_to(root) or path == root
            or path.relative_to(root).parts[0].casefold() == "downaudible library"):
        raise ValueError(f"Unsafe file location. Check {name}.")
    return path


def digest(path):
    result = sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def recipe(value):
    if isinstance(value, str):
        try:
            value = json.loads(value)
        except ValueError:
            return None
    if not isinstance(value, dict):
        return None
    # Read both native serialisations, including preferences saved before named conversions.
    keys = {key.lower().replace("_", ""): v for key, v in value.items()}
    return tuple(keys.get(key, default) for key, default in (
        ("format", "m4b"), ("chaptermode", "single"), ("bitrate", 0), ("channels", 0),
        ("samplerate", 0), ("mp3bitratemode", "automatic"), ("mp3quality", 2),
        ("embedartwork", True), ("preservemetadata", True), ("embedchapters", True),
        ("audiomode", "automatic"), ("copychapteraudio", keys.get("losslesschapteraudio", False))))


def available(root, group):
    if not group["complete"] or not group["paths"]:
        return False
    try:
        for name, expected in zip(group["paths"], group["sizes"], strict=True):
            path = checked(root, name)
            if not path.is_file() or not path.stat().st_size or (expected and path.stat().st_size != expected):
                return False
    except (OSError, ValueError):
        return False
    return True


def audit(request):
    root = Path(request["root"]).resolve()
    if not root.is_dir() and not root.parent.is_dir():
        raise ValueError("The library drive is unavailable.")
    profile = request["profile"]
    groups = defaultdict(list)
    for group in profile["groups"]:
        if available(root, group):
            groups[group["asin"]].append(group)
    outputs = request["outputs"]
    retired = {book["asin"]: book for book in profile.get("retired") or []}
    rows = []
    ignored = set(profile.get("ignored", []))
    for book in profile["books"] + list(retired.values()):
        asin = book["asin"]
        saved = groups[asin]
        source = next((g["paths"] for g in saved if g["kind"] == "original"), [])
        pdf = any(g["kind"] == "pdf" for g in saved)
        audio = source or next((g["paths"] for g in saved if g["kind"] in ("converted", "linked")), [])
        missing = []
        choices = {}
        for output in outputs:
            wanted = recipe(output["recipe"])
            for group in saved:
                if group["kind"] not in ("converted", "linked"):
                    continue
                actual = recipe(group.get("settings") or group.get("recipe"))
                paths = group["paths"]
                if actual and actual != wanted:
                    continue
                if not all(Path(p).suffix.lower() == "." + wanted[0] for p in paths):
                    continue
                if not actual and ((len(paths) > 1) != (wanted[1] == "separate") or
                                   sum(recipe(o["recipe"])[:2] == wanted[:2] for o in outputs) > 1):
                    continue
                choices[output["id"]] = paths
                break
            else:
                missing.append(output["id"])
        seconds = book.get("durationSeconds") or 0
        rate = sum((recipe(o["recipe"])[2] or 96) for o in outputs if o["id"] in missing)
        needs_original = request["keepOriginal"] and not source
        if needs_original:
            rate += 96
        rows.append(dict(asin=asin, title=book["title"], original=bool(source), audio=audio, missing=missing,
                         choices=choices, needOriginal=needs_original, pdf=pdf, hasPDF=book.get("hasPDF", False),
                         needPDF=request["includePDF"] and book.get("hasPDF", False) and not pdf,
                         retired=asin in retired, removedOn=book.get("removedOn", ""),
                         plus=bool(book.get("isAudiblePlus")), ignored=asin in ignored,
                         estimatedBytes=int(seconds * rate * 125)))
    return dict(rows=rows)


def inventory(root):
    for folder, names, files in os.walk(root, followlinks=False):
        base = Path(folder)
        names[:] = [name for name in names if not name.startswith(".") and name.casefold() != "downaudible library"
                    and (base / name).resolve() == base / name]
        for file in files:
            path = base / file
            if not file.startswith(".") and path.is_file() and path.resolve() == path:
                yield path


def file_ownership(request):
    owners = Counter()
    linked = set(request.get("protected", []))
    ownership = defaultdict(set)
    for profile in request["profiles"]:
        for group in profile["groups"]:
            for name, size in zip(group["paths"], group["sizes"], strict=True):
                owners[name] += 1
                settings = group.get("settings") or group.get("recipe")
                signature = recipe(settings) or settings
                ownership[name].add((profile.get("id"), group["asin"], Path(name).suffix.lower(), size, signature))
                if not group["managed"] or not group["complete"] or group["kind"] != "converted" or len(group["paths"]) != 1:
                    linked.add(name)
    return owners, linked, ownership


def can_remove_duplicate(root, name, retained, index):
    owners, linked, ownership = index
    path, target = checked(root, name), checked(root, retained)
    return (owners[name] == owners[retained] == 1 and {name, retained}.isdisjoint(linked)
            and ownership[name] == ownership[retained] and name != retained
            and path.stat().st_nlink == target.stat().st_nlink == 1 and not path.samefile(target)
            and path.stat().st_size == target.stat().st_size == next(iter(ownership[name]))[3])


def temporary_kind(path, folder, recovery):
    relative = path.relative_to(folder)
    parts = relative.parts
    suffix = path.suffix.lower()
    if recovery:
        if len(parts) > 1 and re.fullmatch("[0-9a-f]{32}", parts[0]) and suffix in PLAYABLE:
            return "Original tags"
    elif suffix == ".partial":
        return "Partial"
    elif (len(parts) in (2, 3) and re.fullmatch("[0-9a-f]{64}", parts[0]) and suffix in AUDIO
          and (len(parts) == 2 or parts[1] in ("audio", "Conversion Source"))):
        return "Staged audio"
    return None


def temporary_eligible(path, folder, kind, request):
    stat = path.stat()
    modified = stat.st_mtime
    if kind == "Original tags":
        # The backup preserves the audio's old timestamp. Age it from the edit.
        modified = max(modified, (folder / path.relative_to(folder).parts[0]).stat().st_mtime)
    return (stat.st_nlink == 1 and time.time() - modified >= max(1, request["age"]) * 86400
            and temporary_kind(path, folder, kind == "Original tags") == kind
            and path.relative_to(folder).as_posix() not in request.get("protected", ()))


def storage(request):
    root = Path(request["root"]).resolve(strict=True)
    totals, sizes, items = Counter(), defaultdict(list), []
    index = file_ownership(request)
    owners, linked, _ = index
    for path in inventory(root):
        name = path.relative_to(root).as_posix()
        suffix = path.suffix.lower()
        if suffix not in AUDIO and name not in owners:
            continue
        size = path.stat().st_size
        totals[suffix[1:].upper()] += size
        if name not in owners:
            if name not in linked:
                items.append(dict(kind="Unmatched", path=name, size=size, stamp=stamp(path), safe=False))
        elif size and suffix in PLAYABLE:
            sizes[size].append((name, path))
    partial = Path(request.get("partial") or root / ".downaudible-incomplete")
    recovery = root / "DownAudible Library" / "Original Tags"
    for folder in (partial, recovery):
        if not folder.is_dir() or folder.resolve() != folder or folder.is_symlink():
            continue
        for path in inventory(folder):
            kind = temporary_kind(path, folder, folder == recovery)
            if not kind:
                continue
            size = path.stat().st_size
            totals[kind] += size
            if kind == "Staged audio" and not request.get("staged"):
                continue
            if kind == "Original tags" and not request.get("originalTags"):
                continue
            items.append(dict(kind=kind, path=path.relative_to(folder).as_posix(), size=size, stamp=stamp(path),
                              safe=temporary_eligible(path, folder, kind, request)))
    if request["duplicates"]:
        cache = Path(request["cache"])
        cache.mkdir(parents=True, exist_ok=True)
        db = sqlite3.connect(cache / "Checksums.sqlite")
        try:
            db.execute("CREATE TABLE IF NOT EXISTS hashes(id TEXT PRIMARY KEY, digest TEXT NOT NULL)")
            for size, group in sizes.items():
                if len(group) < 2:
                    continue
                seen = {}
                for name, path in sorted(group, key=lambda row: (row[0] in linked or owners[row[0]] != 1, row[0])):
                    key = stamp(path)
                    entry = db.execute("SELECT digest FROM hashes WHERE id=?", (key,)).fetchone()
                    checksum = entry[0] if entry else digest(path)
                    if key != stamp(path):
                        continue
                    if not entry:
                        db.execute("INSERT OR REPLACE INTO hashes VALUES(?,?)", (key, checksum))
                    if checksum in seen:
                        items.append(dict(kind="Duplicate", path=name, size=size, stamp=key,
                                          keep=seen[checksum], targetStamp=stamp(checked(root, seen[checksum])),
                                          safe=can_remove_duplicate(root, name, seen[checksum], index)))
                    else:
                        seen[checksum] = name
            db.commit()
        finally:
            db.close()
    return dict(items=items, totals=totals, free=shutil.disk_usage(root).free)


def record_media(request, entry):
    """Flush the recovery record before publishing a file or replacing its tags."""
    if not request.get("journal"):
        return
    with Path(request["journal"]).open("ab") as stream:
        stream.write((json.dumps(entry, separators=(",", ":")) + "\n").encode())
        stream.flush()
        os.fsync(stream.fileno())


def _restore_tags(root, path, item):
    folder = root / "DownAudible Library" / "Original Tags"
    if folder.resolve() != folder:
        raise ValueError("Check the original tags folder.")
    backup = checked(folder, item["backup"])
    before = stamp(path)
    current = digest(path)
    if current == item["checksum"]:
        return
    if (current != item["replacement"] or digest(backup) != item["checksum"]
            or stamp(path) != before):
        raise ValueError(f"Audio changed during recovery. Check {path}.")
    backup.replace(path)


def _discard_copy(root, source, item):
    copy = checked(root, item["destination"])
    if not copy.exists():
        return
    info = copy.lstat()
    before = stamp(copy)
    if (not source.is_file() or stamp(source) != item["stamp"]
            or [info.st_dev, info.st_ino] != item["identity"] or info.st_nlink != 1):
        raise ValueError(f"Copies changed during recovery. Check {copy}.")
    # An interrupted write can leave just a prefix of the original.
    with copy.open("rb") as created, source.open("rb") as original:
        while chunk := created.read(1024 * 1024):
            if original.read(len(chunk)) != chunk:
                raise ValueError(f"Contents changed during recovery. Check {copy}.")
    if stamp(source) != item["stamp"] or stamp(copy) != before:
        raise ValueError(f"File changed during recovery. Check {copy}.")
    copy.unlink()


def _verify_committed_copy(root, source, item):
    target = checked(root, item.get("destination") or item["keep"])
    before = stamp(target)
    info = target.lstat()
    if (stamp(source) != item["stamp"] or not target.is_file() or target.samefile(source)
            or info.st_size != item["size"] or before != item.get("targetStamp", before)
            or ("identity" in item and [info.st_dev, info.st_ino] != item["identity"])
            or digest(source) != digest(target) or stamp(target) != before or stamp(source) != item["stamp"]):
        raise ValueError(f"File changed after saving. Check {source}.")
    return dict(item, targetStamp=before)


def recover_media(request):
    """Roll back unpublished changes or return verified sources for native recycling."""
    root = Path(request["root"]).resolve(strict=True)
    journal = Path(request["journal"])
    remaining, conflicts = [], []
    if not journal.exists():
        return dict(items=[])
    with journal.open("rb") as stream:
        for line in stream:
            if not line.endswith(b"\n"):
                break  # The interrupted intent was never published.
            item = json.loads(line)
            try:
                source = checked(root, item["path"])
                if request["committed"]:
                    if not item.get("backup") and source.exists():
                        remaining.append(_verify_committed_copy(root, source, item))
                elif item.get("backup"):
                    _restore_tags(root, source, item)
                elif item.get("destination"):
                    _discard_copy(root, source, item)
            except (ValueError, FileNotFoundError) as error:
                # Preserve changed files and continue recovering independent entries.
                conflicts.append(str(error))
    return dict(items=remaining, conflicts=conflicts) if conflicts else dict(items=remaining)


def prepare_changes(request):
    """Publish verified copies with exclusive creation. The caller commits the catalogue before retiring sources."""
    root = Path(request["root"]).resolve(strict=True)
    targets, staged, results = set(), [], []
    try:
        for item in request["changes"]:
            old = checked(root, item["path"])
            new = checked(root, item["destination"])
            key = str(new).casefold()
            if (key in targets or new.exists() or not old.is_file() or old.stat().st_size != item["size"]
                    or item.get("stamp") and stamp(old) != item["stamp"]):
                raise ValueError(f"File changed or destination conflict. Check {old.name}.")
            targets.add(key)
        for item in request["changes"]:
            old, new = (checked(root, item[key]) for key in ("path", "destination"))
            before = stamp(old)
            if item.get("stamp") and before != item["stamp"]:
                raise ValueError(f"File changed since review. Check {old.name}.")
            new.parent.mkdir(parents=True, exist_ok=True)
            with old.open("rb") as src, new.open("xb") as dst:
                info = os.fstat(dst.fileno())
                staged.append((new, info))
                record_media(request, dict(item, stamp=before, identity=[info.st_dev, info.st_ino]))
                shutil.copyfileobj(src, dst, 1024 * 1024)
                dst.flush()
                os.fsync(dst.fileno())
            checksum = digest(old)
            if checksum != digest(new) or stamp(old) != before:
                raise ValueError(f"Copy could not be verified. Check {old.name}.")
            results.append(dict(item, stamp=before, checksum=checksum, targetStamp=stamp(new)))
        return dict(items=results)
    except Exception:
        for path, created in staged:
            try:
                if os.path.samestat(created, path.lstat()):
                    path.unlink()
            except OSError:
                pass
        raise


def check_retirement(request):
    root = Path(request["root"]).resolve(strict=True)
    index = file_ownership(request) if "profiles" in request else None
    for item in request["changes"]:
        source = checked(root, item["path"])
        if stamp(source) != item["stamp"]:
            raise ValueError("File changed since review. Scan again.")
        other = item.get("destination") or item.get("keep")
        if item.get("kind") == "Duplicate" and not other:
            raise ValueError("No retained copy was selected.")
        if item.get("kind") == "Duplicate" and (
                not index or not can_remove_duplicate(root, item["path"], other, index)
                or stamp(checked(root, other)) != item.get("targetStamp")
                or any(change["path"] == other for change in request["changes"])):
            raise ValueError("File ownership changed. Scan again.")
        if item.get("kind") in ("Partial", "Staged audio", "Original tags") and (
                not request.get("age") or not temporary_eligible(source, root, item["kind"], request)):
            raise ValueError("This file is too recent or protected. Scan again.")
        if other:
            target = checked(root, other)
            checksum = digest(source)
            if (source == target or digest(target) != checksum or checksum != item.get("checksum", checksum)
                    or item.get("targetStamp") and stamp(target) != item["targetStamp"]):
                raise ValueError("Copies no longer match. Scan again.")
            if item.get("kind") == "Duplicate":
                record_media(request, item)
    return {}


def tag_files(request):
    """Remux playable files without re-encoding. Keep the originals in a dated recovery folder."""
    root = Path(request["root"]).resolve(strict=True)
    values = request["metadata"]
    if Path(request["encoder"]).name.lower() not in ("ffmpeg", "ffmpeg.exe"):
        raise ValueError("Use the bundled media encoder.")
    if len(set(item["path"] for item in request["changes"])) != len(request["changes"]):
        raise ValueError("Multiple file groups refer to the same conversion.")
    output = []
    recovery = root / "DownAudible Library" / "Original Tags" / uuid4().hex
    if recovery.resolve() != recovery:
        raise ValueError("Check the recovery directory for links.")
    recovery.mkdir(parents=True)
    with tempfile.TemporaryDirectory(dir=root, prefix=".downaudible-tags-") as tmp:
        artwork = None
        if values.get("artwork"):
            artwork = Path(tmp) / "Cover.jpg"
            artwork.write_bytes(base64.b64decode(values["artwork"], validate=True))
        pending = []
        for item in request["changes"]:
            path = checked(root, item["path"])
            if path.suffix.lower() not in PLAYABLE or path.stat().st_size != item["size"]:
                raise ValueError(f"Review the audio file again. {path.name}")
            original = stamp(path)
            target = Path(tmp) / (uuid4().hex + path.suffix)
            command = [request["encoder"], "-nostdin", "-v", "error", "-i", str(path)]
            if artwork:
                command += ["-i", str(artwork)]
            command += ["-map", "0:a", "-map", "1:v:0" if artwork else "0:v?", "-map_metadata", "0",
                        "-map_chapters", "0", "-c", "copy"]
            if artwork:
                command += ["-disposition:v:0", "attached_pic"]
            for key, tag in (("title", "album" if item.get("chapter") else "title"), ("authors", "artist"),
                             ("narrators", "composer"), ("series", "series"), ("seriesSequence", "series-part")):
                command += ["-metadata", f"{tag}={values.get(key, '')}"]
            if path.suffix.lower() == ".mp3":
                command += ["-id3v2_version", "3"]
            else:
                # The MP4 muxer only emits known atoms. Keep cover art and chapters.
                command += ["-metadata", f"grouping={values.get('series', '')}",
                            "-metadata", f"show={values.get('series', '')}",
                            "-metadata", f"episode_id={values.get('seriesSequence', '')}"]
            flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            subprocess.run(command + [str(target)], check=True, capture_output=True, creationflags=flags)
            subprocess.run([request["encoder"], "-nostdin", "-v", "error", "-xerror", "-i", str(target),
                            "-map", "0:a", "-f", "null", "-"], check=True, capture_output=True, creationflags=flags)
            pending.append((path, original, target, recovery / item["path"]))
        installed = []
        try:
            for path, original, target, saved in pending:
                if original != stamp(path):
                    raise ValueError(f"File changed during editing. {path.name}")
                saved.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, saved)
                if digest(path) != digest(saved) or original != stamp(path):
                    raise ValueError("Could not verify the original audio.")
                record_media(request, dict(path=path.relative_to(root).as_posix(), checksum=digest(saved),
                                           replacement=digest(target),
                                           backup=saved.relative_to(recovery.parent).as_posix()))
                target.replace(path)
                installed.append((path, saved))
                output.append(dict(path=path.relative_to(root).as_posix(), size=path.stat().st_size))
        except Exception:
            for path, saved in installed:
                saved.replace(path)
            raise
    return dict(items=output, recovery=str(recovery))


def run(request):
    actions = {"recover": recover_media, "audit": audit, "storage": storage, "stage": prepare_changes, "verify": check_retirement,
               "tags": tag_files}
    try:
        return actions[request["action"]](request)
    except subprocess.CalledProcessError:
        return {"problem": "Could not safely update the audio tags. Check the file and available space."}
    except (OSError, ValueError, sqlite3.Error, subprocess.SubprocessError) as error:
        return {"problem": str(error)}
