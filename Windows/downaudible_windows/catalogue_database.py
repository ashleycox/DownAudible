"""Version 1 of the portable SQLite catalogue. Only a writer holding the library lease may commit."""
from contextlib import closing
import json
from pathlib import Path
import sqlite3
from tempfile import NamedTemporaryFile


from .localization import tr


def connect(file, mode="ro"):
    db = sqlite3.connect(file.absolute().as_uri() + "?mode=" + mode, uri=True, timeout=3)
    db.execute("PRAGMA trusted_schema=OFF")
    db.execute("PRAGMA foreign_keys=ON")
    return db


def header(db):
    row = db.execute("SELECT version, library, revision FROM catalogue WHERE id=1").fetchone()
    if not row or row[0] != 1:
        raise ValueError(tr("Unknown catalogue version."))
    return dict(version=1, libraryID=row[1], revision=row[2])


def inspect(file):
    try:
        with closing(connect(file)) as db:
            return header(db)
    except sqlite3.Error as error:
        raise ValueError(tr("Cannot read the library database. Check the library folder or choose another library.")) from error


def load(file):
    try:
        with closing(connect(file)) as db:
            db.execute("BEGIN")
            doc = header(db)
            profiles = {}
            for kind, owner, key, body in db.execute(
                    "SELECT kind,owner,identifier,payload FROM entries ORDER BY kind,owner,position"):
                entry = json.loads(body)
                if kind == 0:
                    if entry["id"] != key:
                        raise ValueError(tr("Invalid profile identifier."))
                    profiles[key] = dict(entry, books=[], groups=[])
                elif kind in (1, 2):
                    if entry["asin" if kind == 1 else "id"] != key:
                        raise ValueError(tr("Invalid book or file group identifier."))
                    profiles[owner]["books" if kind == 1 else "groups"].append(entry)
                else:
                    raise ValueError(tr("Unknown catalogue record."))
            doc["profiles"] = list(profiles.values())
            return doc
    except (KeyError, TypeError, sqlite3.Error) as error:
        raise ValueError(tr("Cannot read the library database. Check the library folder or choose another library.")) from error


def entries(document):
    for pos, profile in enumerate(document["profiles"]):
        owner = profile["id"]
        yield (0, "", owner, pos, {k: v for k, v in profile.items() if k not in ("books", "groups")})
        for kind, name, key in ((1, "books", "asin"), (2, "groups", "id")):
            for index, row in enumerate(profile[name]):
                yield (kind, owner, row[key], index, row)


def save(file, document, previous=None, baseline=None):
    new = previous is None
    if new:
        file.parent.mkdir(parents=True, exist_ok=True)
        with NamedTemporaryFile(dir=file.parent, delete=False) as temp:
            path = Path(temp.name)
    else:
        path = file
    try:
        with closing(connect(path, "rw")) as db, db:
            db.execute("BEGIN IMMEDIATE")
            if new:
                db.execute("CREATE TABLE catalogue(id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL,"
                           "library TEXT NOT NULL,revision TEXT NOT NULL)")
                db.execute("CREATE TABLE entries(kind INTEGER, owner TEXT, identifier TEXT, position INTEGER NOT NULL,"
                           "payload TEXT NOT NULL, PRIMARY KEY(kind,owner,identifier)) WITHOUT ROWID")
            elif header(db) != dict(version=1, libraryID=document["libraryID"], revision=previous):
                raise ValueError(tr("The library changed. Reopen it before saving."))
            db.execute("INSERT OR REPLACE INTO catalogue VALUES(1,1,?,?)",
                       (document["libraryID"], document["revision"]))
            old = set(db.execute("SELECT kind,owner,identifier FROM entries"))
            unchanged = {}
            if not new and baseline and baseline["revision"] == previous:
                unchanged = {(kind, owner, key): (position, row)
                             for kind, owner, key, position, row in entries(baseline)}
            seen = set()
            for kind, owner, key, index, entry in entries(document):
                identity = kind, owner, key
                if identity in seen:
                    raise ValueError(tr("Duplicate catalogue record."))
                seen.add(identity)
                if identity in old and unchanged.get(identity) == (index, entry):
                    continue
                db.execute("INSERT INTO entries VALUES(?,?,?,?,?) ON CONFLICT DO UPDATE SET "
                           "position=excluded.position,payload=excluded.payload WHERE "
                           "position<>excluded.position OR payload<>excluded.payload",
                           (*identity, index, json.dumps(entry, sort_keys=True, ensure_ascii=False,
                                                        allow_nan=False, separators=(",", ":"))))
            db.executemany("DELETE FROM entries WHERE kind=? AND owner=? AND identifier=?", old - seen)
        if new:
            if load(path) != document:
                raise ValueError(tr("The library copy could not be verified."))
            if file.exists():
                raise FileExistsError(tr("This folder already contains a library."))
            path.rename(file)
    except sqlite3.Error as error:
        raise ValueError(tr("Could not save the catalogue. {0}", error)) from error
    finally:
        if new:
            path.unlink(missing_ok=True)
