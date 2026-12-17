"""Local archive analysis shared by both apps. Never connects to Audible."""
import base64
from collections import Counter, defaultdict
from hashlib import sha256
import json
import os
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
            for name in group["paths"]:
                owners[name] += 1
                ownership[name].add((profile.get("id"), group["asin"]))
                if not group["managed"] or group["kind"] != "converted" or len(group["paths"]) != 1:
                    linked.add(name)
    return owners, linked, ownership


def can_remove_duplicate(name, retained, path, index):
    owners, linked, ownership = index
    return (owners[name] == 1 and name not in linked and path.stat().st_nlink == 1
            and ownership[name] == ownership[retained])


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
    if partial.is_dir() and not partial.is_symlink() and partial.resolve() == partial:
        for path in inventory(partial):
            if path.suffix.lower() != ".partial":
                continue
            age = (time.time() - path.stat().st_mtime) / 86400
            size = path.stat().st_size
            totals["Partial"] += size
            items.append(dict(kind="Partial", path=path.relative_to(partial).as_posix(), size=size, stamp=stamp(path),
                              safe=age >= max(1, request["age"])))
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
                for name, path in sorted(group, key=lambda row: (row[0] not in linked, row[0])):
                    key = stamp(path)
                    entry = db.execute("SELECT digest FROM hashes WHERE id=?", (key,)).fetchone()
                    checksum = entry[0] if entry else digest(path)
                    if key != stamp(path):
                        continue
                    if not entry:
                        db.execute("INSERT OR REPLACE INTO hashes VALUES(?,?)", (key, checksum))
                    if checksum in seen:
                        items.append(dict(kind="Duplicate", path=name, size=size, stamp=key,
                                          keep=seen[checksum], safe=can_remove_duplicate(name, seen[checksum], path, index)))
                    else:
                        seen[checksum] = name
            db.commit()
        finally:
            db.close()
    return dict(items=items, totals=totals, free=shutil.disk_usage(root).free)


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
                staged.append((new, os.fstat(dst.fileno())))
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
        if item.get("kind") == "Duplicate" and index and not can_remove_duplicate(item["path"], other, source, index):
            raise ValueError("File ownership changed. Scan again.")
        if item.get("kind") == "Partial" and source.suffix.lower() != ".partial":
            raise ValueError("Only incomplete downloads can be removed.")
        if other:
            target = checked(root, other)
            checksum = digest(source)
            if source == target or digest(target) != checksum or checksum != item.get("checksum", checksum):
                raise ValueError("Copies no longer match. Scan again.")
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
                target.replace(path)
                installed.append((path, saved))
                output.append(dict(path=path.relative_to(root).as_posix(), size=path.stat().st_size))
        except Exception:
            for path, saved in installed:
                saved.replace(path)
            raise
    return dict(items=output, recovery=str(recovery))


def run(request):
    actions = {"audit": audit, "storage": storage, "stage": prepare_changes, "verify": check_retirement,
               "tags": tag_files}
    try:
        return actions[request["action"]](request)
    except subprocess.CalledProcessError:
        return {"problem": "Could not safely update the audio tags. Check the file and available space."}
    except (OSError, ValueError, sqlite3.Error, subprocess.SubprocessError) as error:
        return {"problem": str(error)}
