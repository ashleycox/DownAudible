import CryptoKit
import Darwin
import Foundation

/// A complete revision can be read without a device database or credentials.
struct LiveLibrary: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Sendable {
        let id: String
        let asin: String
        let kind: BookFileKind
        var paths: [String]
        var sizes: [Int]
        let managed: Bool
        let complete: Bool
        let recipe: String?
        var outputID: String?
        var settings: String?

        static func unsafePath(in paths: [String], kind: BookFileKind, root: URL) -> String? {
            let extensions: Set<String> = switch kind {
            case .cover: ["jpg", "jpeg", "png", "webp"]
            case .pdf: ["pdf"]
            case .chapters, .annotations: ["json"]
            default: PortableArchive.playableAudio.union(["aa", "aax", "aaxc"])
            }
            return paths.first { path in
                path.lowercased().hasPrefix(LiveLibrary.directoryName.lowercased() + "/") ||
                    !extensions.contains(URL(filePath: path, directoryHint: .notDirectory).pathExtension.lowercased()) ||
                    (try? PortableArchive.file(path, in: root)) == nil
            }
        }
    }

    struct View: Codable, Equatable, Sendable {
        var id: UUID?
        var search: String
        var sort: String
        var reverse: Bool
        var filters: [String: String]

        private static let names = ["author": "authors", "narrator": "narrators", "genre": "genres",
                                    "downloadStatus": "status", "duration": "durationSeconds"]

        init(_ saved: SavedLibraryView) {
            id = saved.id
            search = saved.search
            sort = Self.names[saved.sort.field.rawValue] ?? saved.sort.field.rawValue
            reverse = saved.sort.direction == .descending
            filters = [:]
            for field in LibraryFilters.Field.allCases {
                filters[Self.names[field.rawValue] ?? field.rawValue] = saved.filters[field]
            }
            filters["status"] = saved.filters.status?.catalogueValue
            filters["tags"] = saved.filters.tag
            filters["listeningProgress"] = saved.filters.listening?.rawValue
            filters["access"] = saved.filters.access?.rawValue
            filters["visibility"] = saved.filters.visibility?.rawValue
        }

        func saved(name: String) -> SavedLibraryView {
            var restored = LibraryFilters()
            for field in LibraryFilters.Field.allCases {
                restored[field] = filters[Self.names[field.rawValue] ?? field.rawValue]
            }
            restored.status = LibraryDownloadStatus.allCases.first { $0.catalogueValue == filters["status"] }
            restored.tag = filters["tags"]
            restored.listening = filters["listeningProgress"].flatMap(LibraryFilters.Listening.init(rawValue:))
            restored.access = filters["access"].flatMap(LibraryFilters.Access.init(rawValue:))
            restored.visibility = filters["visibility"].flatMap(LibraryFilters.Visibility.init(rawValue:))
            let key = Self.names.first { $0.value == sort }?.key ?? sort
            let order = LibrarySort(field: LibrarySortField(rawValue: key) ?? .title, direction: reverse ? .descending : .ascending)
            return SavedLibraryView(id: id ?? UUID(), name: name, search: search, sort: order, filters: restored)
        }
    }

    struct Profile: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
        let marketplace: AudibleMarketplace
        var books: [AudibleBook]
        var groups: [Group] = []
        var tags: [String: [String]] = [:]
        var hidden: [String] = []
        var ignored: [String] = []
        var pending: [String] = []
        var excluded: [String] = []
        var views: [String: View]?
        var retired: [AudibleBook]?
        var edits: [String: [String: String]]?
        var collections: [String: [String]]?
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    var version = 1
    var libraryID = UUID()
    var revision = UUID()
    var profiles: [Profile] = []
    static let directoryName = "DownAudible Library"
    static let name = "\(directoryName)/Library.sqlite"
    static let legacy = "\(directoryName)/Library.json"

    static func exists(_ root: URL) -> Bool {
        [name, legacy].contains { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
    }

    func migrate(in root: URL) throws {
        let old = try PortableArchive.file(Self.legacy, in: root)
        guard FileManager.default.fileExists(atPath: old.path) else { return }
        let database = try PortableArchive.file(Self.name, in: root)
        if !FileManager.default.fileExists(atPath: database.path) {
            try CatalogueDatabase.save(self, at: database, previous: nil)
        }
        guard try CatalogueDatabase(database).header().libraryID == libraryID else { throw Failure(tr("Different library.")) }
        try FileManager.default.moveItem(at: old, to: old.deletingLastPathComponent().appending(path: "Before SQLite-\(UUID()).json"))
    }

    static func location(_ root: URL) -> URL { root.appending(path: name) }

    private func validateStructure() throws {
        guard version == 1, Set(profiles.map(\.id)).count == profiles.count else {
            throw Failure(tr("Unsupported or invalid DownAudible library."))
        }
        for profile in profiles {
            let titles = profile.books + (profile.retired ?? [])
            guard !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  titles.allSatisfy({ !$0.id.isEmpty }), Set(titles.map(\.id)).count == titles.count,
                  Set(profile.groups.map(\.id)).count == profile.groups.count else {
                throw Failure(tr("The library contains an invalid profile or duplicate title or file identifiers."))
            }
            for group in profile.groups {
                guard !group.id.isEmpty, !group.asin.isEmpty, !group.paths.isEmpty, group.sizes.count == group.paths.count, group.sizes.allSatisfy({ $0 >= 0 }) else {
                    throw Failure(tr("Invalid file group in the library."))
                }
                guard !(group.managed && group.kind == .linked) else {
                    throw Failure(tr("A linked file cannot be managed by the library."))
                }
            }
        }
    }

    func validate(in root: URL) throws {
        try validateStructure()
        for profile in profiles {
            for group in profile.groups {
                if let path = Group.unsafePath(in: group.paths, kind: group.kind, root: root) {
                    throw PortableArchiveError.unsafePath(path)
                }
            }
        }
    }

    private static func decode(_ root: URL, expecting id: UUID?) throws -> Self {
        let url = try PortableArchive.file(name, in: root)
        let result = if FileManager.default.fileExists(atPath: url.path) {
            try CatalogueDatabase(url).load()
        } else {
            try JSONDecoder().decode(Self.self, from: Data(contentsOf: PortableArchive.file(legacy, in: root)))
        }
        guard id == nil || result.libraryID == id else { throw Failure(tr("This folder contains a different library.")) }
        return result
    }

    static func read(_ root: URL, expecting id: UUID? = nil) throws -> Self {
        let result = try decode(root, expecting: id)
        try result.validate(in: root)
        return result
    }

    /// Only file locations are recoverable. Keep all profile, ownership and identity checks strict.
    static func open(_ storage: URL, mediaRoot: URL, expecting id: UUID? = nil, lease: Lease? = nil) throws -> Self {
        let original = try decode(storage, expecting: id)
        try original.validateStructure()
        var document = original
        var changed = false
        for (index, profile) in original.profiles.enumerated() {
            let safe = profile.groups.filter { Group.unsafePath(in: $0.paths, kind: $0.kind, root: mediaRoot) == nil }
            if safe.count != profile.groups.count {
                document.profiles[index].groups = safe
                changed = true
            }
        }
        guard let lease else { return document }
        guard lease.root == storage else { throw Failure(tr("The library location changed.")) }
        // Migration already retains the original JSON. Back up an existing database before replacing its revision.
        if changed {
            document.revision = UUID()
            if FileManager.default.fileExists(atPath: location(storage).path) {
                let backup = try PortableArchive.file("\(directoryName)/Before Path Recovery-\(UUID()).sqlite", in: storage)
                try CatalogueDatabase.save(original, at: backup, previous: nil)
                try document.write(storage, replacing: original.revision, baseline: original, mediaRoot: mediaRoot)
            }
        }
        try document.migrate(in: storage)
        return document
    }

    func write(_ root: URL, replacing old: UUID?, baseline: LiveLibrary? = nil, mediaRoot: URL? = nil) throws {
        try validate(in: mediaRoot ?? root)
        let url = try PortableArchive.file(Self.name, in: root)
        if old == nil, Self.exists(root) { throw Failure(tr("This folder already contains a library.")) }
        try CatalogueDatabase.save(self, at: url, previous: old, baseline: baseline)
    }

    final class Lease: Sendable {
        let root: URL
        private let fd: Int32
        init(_ root: URL, creating: Bool = false) throws {
            self.root = root
            let lock = try PortableArchive.file("\(LiveLibrary.directoryName)/Write.lock", in: root)
            if creating {
                try FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            let handle = Darwin.open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard handle >= 0 else { throw Failure(tr("The library folder isn’t writable.")) }
            guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
                close(handle)
                throw Failure(tr("Another copy of DownAudible has this library open."))
            }
            fd = handle
        }
        deinit { close(fd) }
    }
}
