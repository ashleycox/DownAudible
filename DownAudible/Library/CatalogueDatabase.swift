import Foundation
import SQLite3

/// Keep the portable schema in sync with catalogue_database.py. Connections never cross tasks.
final class CatalogueDatabase {
    private let db: OpaquePointer
    private typealias Failure = LiveLibrary.Failure
    private let sql = """
        INSERT INTO entries VALUES(?,?,?,?,?) ON CONFLICT DO UPDATE SET
        position=excluded.position,payload=excluded.payload
        WHERE position<>excluded.position OR payload<>excluded.payload
        """

    init(_ file: URL, writable: Bool = false) throws {
        var handle: OpaquePointer?
        let flags = (writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY) | SQLITE_OPEN_NOFOLLOW
        // Foundation shortens /private/var to /var, which SQLite correctly rejects under NOFOLLOW.
        guard let parent = realpath(file.deletingLastPathComponent().path, nil) else { throw Failure("Library folder unavailable.") }
        defer { free(parent) }
        let resolved = String(cString: parent) + "/" + file.lastPathComponent
        guard sqlite3_open_v2(resolved, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure("Cannot open the library database.")
        }
        db = handle
        sqlite3_busy_timeout(db, 3000)
        try run("PRAGMA trusted_schema=OFF")
    }

    deinit { sqlite3_close(db) }

    private var error: Failure {
        Failure("Library database error. " + String(cString: sqlite3_errmsg(db)))
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error }
        return stmt
    }

    private func execute(_ stmt: OpaquePointer, _ values: [String]) throws {
        defer { sqlite3_reset(stmt) }
        for (i, value) in values.enumerated() {
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt, Int32(i + 1), value, -1, copy) == SQLITE_OK else { throw error }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw error }
    }

    private func run(_ sql: String, _ values: [String] = []) throws {
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        try execute(stmt, values)
    }

    private func rows(_ sql: String, _ consume: ([String]) throws -> Void) throws {
        let stmt = try prepare(sql)
        defer { sqlite3_finalize(stmt) }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return
            case SQLITE_ROW:
                let row = try (0..<sqlite3_column_count(stmt)).map { index in
                    guard let text = sqlite3_column_text(stmt, index) else { throw error }
                    return String(cString: text)
                }
                try consume(row)
            default: throw error
            }
        }
    }

    func snapshots() throws -> [UUID: LibraryCatalog] {
        var results: [UUID: LibraryCatalog] = [:]
        try rows("SELECT account,payload FROM snapshots") { row in
            guard let id = UUID(uuidString: row[0]) else { throw Failure("Invalid saved account.") }
            results[id] = try JSONDecoder().decode(LibraryCatalog.self, from: Data(row[1].utf8))
        }
        return results
    }

    func saveSnapshots(_ catalogs: [UUID: LibraryCatalog]) throws {
        try run("BEGIN IMMEDIATE")
        defer { try? run("ROLLBACK") }
        try run("CREATE TABLE IF NOT EXISTS snapshots(account TEXT PRIMARY KEY,payload TEXT NOT NULL)")
        var old: [String] = []
        try rows("SELECT account FROM snapshots") { old.append($0[0]) }
        for (id, catalog) in catalogs {
            try run("INSERT INTO snapshots VALUES(?,?) ON CONFLICT DO UPDATE SET payload=excluded.payload WHERE payload<>excluded.payload",
                    [id.uuidString, String(decoding: try JSONEncoder().encode(catalog), as: UTF8.self)])
        }
        for key in old where !catalogs.keys.contains(where: { $0.uuidString == key }) {
            try run("DELETE FROM snapshots WHERE account=?", [key])
        }
        try run("COMMIT")
    }

    func header() throws -> LiveLibrary {
        var result: LiveLibrary?
        try rows("SELECT version,library,revision FROM catalogue WHERE id=1") { row in
            guard row[0] == "1", let library = UUID(uuidString: row[1]), let revision = UUID(uuidString: row[2])
            else { throw Failure("Invalid library or unsupported catalogue version.") }
            result = LiveLibrary(libraryID: library, revision: revision)
        }
        guard let result else { throw Failure("Missing library information.") }
        return result
    }

    func load() throws -> LiveLibrary {
        try run("BEGIN")
        defer { try? run("ROLLBACK") }
        var document = try header()
        let decoder = JSONDecoder()
        var indices: [String: Int] = [:]
        try rows("SELECT kind,owner,identifier,payload FROM entries ORDER BY kind,owner,position") { row in
            let bytes = Data(row[3].utf8)
            if row[0] == "0" {
                var attributes = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] ?? [:]
                attributes["books"] = []
                attributes["groups"] = []
                let profile = try decoder.decode(LiveLibrary.Profile.self, from: JSONSerialization.data(withJSONObject: attributes))
                guard UUID(uuidString: row[2]) == profile.id else { throw Failure("Invalid library profile.") }
                indices[row[2]] = document.profiles.count
                document.profiles.append(profile)
            } else {
                guard let index = indices[row[1]] else { throw Failure("Missing profile in catalogue.") }
                switch row[0] {
                case "1": document.profiles[index].books.append(try decoder.decode(AudibleBook.self, from: bytes))
                case "2": document.profiles[index].groups.append(try decoder.decode(LiveLibrary.Group.self, from: bytes))
                default: throw Failure("Unknown catalogue record.")
                }
            }
        }
        return document
    }

    private func update(_ document: LiveLibrary, previous: UUID?) throws {
        try run("BEGIN IMMEDIATE")
        defer { try? run("ROLLBACK") }
        if let previous {
            let saved = try header()
            guard saved.libraryID == document.libraryID, saved.revision == previous else {
                throw Failure("The library changed. Reopen it before saving.")
            }
        } else {
            try run("CREATE TABLE catalogue(id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL,library TEXT NOT NULL,revision TEXT NOT NULL)")
            try run("CREATE TABLE entries(kind INTEGER,owner TEXT,identifier TEXT,position INTEGER NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(kind,owner,identifier)) WITHOUT ROWID")
        }
        try run("INSERT OR REPLACE INTO catalogue VALUES(1,1,?,?)", [document.libraryID.uuidString, document.revision.uuidString])
        var old = Set<[String]>()
        try rows("SELECT kind,owner,identifier FROM entries") { old.insert($0) }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var seen = Set<[String]>()
        func add(_ kind: String, _ owner: String, _ key: String, _ index: Int, _ data: Data) throws {
            let identity = [kind, owner, key]
            guard seen.insert(identity).inserted, !key.utf8.contains(0) else { throw Failure("Invalid or duplicate catalogue record.") }
            try execute(statement, identity + [String(index), String(decoding: data, as: UTF8.self)])
        }
        for (position, profile) in document.profiles.enumerated() {
            let owner = profile.id.uuidString
            var info = profile
            info.groups = []
            info.books = []
            var attributes = try JSONSerialization.jsonObject(with: encoder.encode(info)) as? [String: Any] ?? [:]
            attributes.removeValue(forKey: "books")
            attributes.removeValue(forKey: "groups")
            try add("0", "", owner, position, JSONSerialization.data(withJSONObject: attributes, options: [.sortedKeys]))
            for (i, book) in profile.books.enumerated() { try add("1", owner, book.asin, i, encoder.encode(book)) }
            for (i, group) in profile.groups.enumerated() { try add("2", owner, group.id, i, encoder.encode(group)) }
        }
        for row in old.subtracting(seen) { try run("DELETE FROM entries WHERE kind=? AND owner=? AND identifier=?", row) }
        try run("COMMIT")
    }

    static func save(_ document: LiveLibrary, at file: URL, previous: UUID?) throws {
        if let previous {
            let database = try CatalogueDatabase(file, writable: true)
            try database.update(document, previous: previous)
        } else {
            let manager = FileManager.default
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let temp = file.deletingLastPathComponent().appending(path: ".\(UUID()).sqlite")
            try Data().write(to: temp, options: .withoutOverwriting)
            defer { try? manager.removeItem(at: temp) }
            try CatalogueDatabase(temp, writable: true).update(document, previous: nil)
            let check = try CatalogueDatabase(temp).load()
            guard check.revision == document.revision,
                  check.profiles.map(\.books.count) == document.profiles.map(\.books.count),
                  check.profiles.map(\.groups.count) == document.profiles.map(\.groups.count) else {
                throw Failure("Could not verify the new library.")
            }
            try manager.moveItem(at: temp, to: file)
        }
    }
}
