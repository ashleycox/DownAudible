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
            filters["status"] = saved.filters.status?.displayName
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
            restored.status = LibraryDownloadStatus.allCases.first { $0.displayName == filters["status"] }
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
    static let name = "DownAudible Library/Library.sqlite"
    static let legacy = "DownAudible Library/Library.json"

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
        guard try CatalogueDatabase(database).header().libraryID == libraryID else { throw Failure("Different library.") }
        try FileManager.default.moveItem(at: old, to: old.deletingLastPathComponent().appending(path: "Before SQLite-\(UUID()).json"))
    }

    static func location(_ root: URL) -> URL { root.appending(path: name) }

    func validate(in root: URL) throws {
        guard version == 1, Set(profiles.map(\.id)).count == profiles.count else {
            throw Failure("Unsupported or invalid DownAudible library.")
        }
        for profile in profiles {
            let titles = profile.books + (profile.retired ?? [])
            guard !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  titles.allSatisfy({ !$0.id.isEmpty }), Set(titles.map(\.id)).count == titles.count,
                  Set(profile.groups.map(\.id)).count == profile.groups.count else {
                throw Failure("The library contains an invalid profile or duplicate title or file identifiers.")
            }
            for group in profile.groups {
                guard !group.id.isEmpty, !group.asin.isEmpty, !group.paths.isEmpty, group.sizes.count == group.paths.count, group.sizes.allSatisfy({ $0 >= 0 }) else {
                    throw Failure("Invalid file group in the library.")
                }
                let extensions: Set<String> = switch group.kind {
                case .cover: ["jpg", "jpeg", "png", "webp"]
                case .pdf: ["pdf"]
                case .chapters, .annotations: ["json"]
                default: PortableArchive.playableAudio.union(["aa", "aax", "aaxc"])
                }
                for path in group.paths {
                    guard !path.lowercased().hasPrefix("downaudible library/"),
                          extensions.contains(URL(filePath: path).pathExtension.lowercased()),
                          !(group.managed && group.kind == .linked) else {
                        throw PortableArchiveError.unsafePath(path)
                    }
                    _ = try PortableArchive.file(path, in: root)
                }
            }
        }
    }

    static func read(_ root: URL, expecting id: UUID? = nil) throws -> Self {
        let url = try PortableArchive.file(name, in: root)
        let result = if FileManager.default.fileExists(atPath: url.path) {
            try CatalogueDatabase(url).load()
        } else {
            try JSONDecoder().decode(Self.self, from: Data(contentsOf: PortableArchive.file(legacy, in: root)))
        }
        guard id == nil || result.libraryID == id else { throw Failure("This folder contains a different library.") }
        try result.validate(in: root)
        return result
    }

    func write(_ root: URL, replacing old: UUID?, baseline: LiveLibrary? = nil) throws {
        try validate(in: root)
        let url = try PortableArchive.file(Self.name, in: root)
        if old == nil, Self.exists(root) { throw Failure("This folder already contains a library.") }
        try CatalogueDatabase.save(self, at: url, previous: old, baseline: baseline)
    }

    final class Lease: Sendable {
        private let fd: Int32
        init(_ root: URL, creating: Bool = false) throws {
            let lock = try PortableArchive.file("DownAudible Library/Write.lock", in: root)
            if creating {
                try FileManager.default.createDirectory(at: lock.deletingLastPathComponent(), withIntermediateDirectories: true)
            }
            let handle = open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard handle >= 0 else { throw Failure("The library folder isn’t writable.") }
            guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
                close(handle)
                throw Failure("Another copy of DownAudible has this library open.")
            }
            fd = handle
        }
        deinit { close(fd) }
    }
}
