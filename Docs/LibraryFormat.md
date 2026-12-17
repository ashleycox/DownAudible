# DownAudible library format

## Scope

Both apps read version 1 of the catalogue at `DownAudible Library/Library.sqlite` under the selected library storage folder. When the library travels with the audiobooks, the storage folder is the audio root. Device-specific storage keeps a separate pointer to the audio root.

The library ID and revision are UUID strings. A writer holds the adjacent `Write.lock`, checks both values and starts a SQLite immediate transaction before changing the revision or records. An open reader sees one committed revision. A disconnected drive or unexpected revision blocks writes. Read-only access does not migrate data.

## Tables

| Table | Columns and meaning |
| --- | --- |
| catalogue | A single row with id 1, integer version 1, library UUID and revision UUID. |
| entries | Composite primary key of kind, owner and identifier. The integer position orders siblings from zero. The payload is a UTF-8 JSON object for one record. |

Kind 0 stores one profile with an empty owner and the profile UUID as identifier. Its payload omits books and groups. Kind 1 stores a title using the profile UUID as owner and the Audible identifier as key. Kind 2 stores a file group using the profile UUID and a group identifier. Current writers generate group identifiers from the SHA-256 digest of the ASIN, kind and relative paths separated by null bytes.

A profile includes a public name, marketplace, tags, hidden and ignored titles, pending downloads and excluded matches. Optional fields include saved views, retired titles with removal dates, local metadata edits and smart collections. A collection stores an array of conditions. All conditions must match. An output identifier means that conversion is missing. A local cover is a base64 JPEG in the artwork field.

File groups identify a title, kind, ordered paths, expected byte counts, ownership and completeness. The path and size arrays must have the same nonzero length. Paths are relative to the audio root and use forward slashes. Reject absolute paths, traversal, links outside the root, paths in the catalogue directory and extensions inconsistent with the group kind. A linked group is never managed. Output identifiers and recipes describe conversion choices. The shared archive helper reads both native recipe encodings.

[The shared fixture](../Windows/tests/portable-catalogue.json) shows the logical document. Swift and Python both read it, persist it, update a profile and check the resulting contents. The Swift checks also open and modify a real SQLite library through the Windows implementation.

## Migration and local data

On the first writable open of a legacy library, validate the JSON document, populate a temporary database, check it, publish it and preserve the JSON under a unique name. The database takes precedence if both files exist. Opening another library preserves the original location and its local account mapping. Sign-in data, credentials and transfer queues stay on the device.

The device-specific offline snapshots have separate SQLite tables for account summaries and ordered book records. They can be rebuilt from a portable catalogue. Receipt caches and checksum indexes are disposable. Run `python3 Scripts/check-catalogue.py` to verify and time synthetic libraries with 1,000, 5,000 and 10,000 titles.
