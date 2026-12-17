import CryptoKit
import Darwin
import Foundation

/// A complete revision can be read without a device database or credentials.
struct LiveLibrary: Codable, Sendable {
    struct Group: Codable, Sendable {
        let id: String
        let asin: String
        let kind: BookFileKind
        let paths: [String]
        let sizes: [Int]
        let managed: Bool
        let complete: Bool
        let recipe: String?
        var outputID: String?
        var settings: String?
    }

    struct View: Codable, Sendable {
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

    struct Profile: Codable, Sendable {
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
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    var version = 1
    var libraryID = UUID()
    var revision = UUID()
    var profiles: [Profile] = []
    static let name = "DownAudible Library/Library.json"

    static func location(_ root: URL) -> URL { root.appending(path: name) }

    func validate(in root: URL) throws {
        guard version == 1, Set(profiles.map(\.id)).count == profiles.count else {
            throw Failure("Unsupported or invalid DownAudible library.")
        }
        for profile in profiles {
            guard Set(profile.books.map(\.id)).count == profile.books.count else {
                throw Failure("The library contains duplicate title identifiers.")
            }
            for group in profile.groups {
                guard !group.paths.isEmpty, group.sizes.count == group.paths.count, group.sizes.allSatisfy({ $0 >= 0 }) else {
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
        let data = try Data(contentsOf: url)
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard id == nil || result.libraryID == id else { throw Failure("This folder contains a different library.") }
        try result.validate(in: root)
        return result
    }

    func write(_ root: URL, replacing old: UUID?) throws {
        try validate(in: root)
        let url = try PortableArchive.file(Self.name, in: root)
        if let old {
            let current = try Self.read(root, expecting: libraryID)
            guard current.revision == old else { throw Failure("The library changed on another computer. Reopen it before saving.") }
            let backup = try PortableArchive.file("DownAudible Library/Previous.json", in: root)
            try Data(contentsOf: url).write(to: backup, options: .atomic)
        } else if FileManager.default.fileExists(atPath: url.path) {
            throw Failure("There is already a library here. Choose Open Library to use it.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(self)
        _ = try JSONDecoder().decode(Self.self, from: bytes)
        try bytes.write(to: url, options: old == nil ? .withoutOverwriting : .atomic)
        let saved = try Self.read(root, expecting: libraryID)
        guard saved.revision == revision, saved.profiles.map(\.groups.count) == profiles.map(\.groups.count),
              saved.profiles.map(\.books.count) == profiles.map(\.books.count) else { throw ArchiveError.cannotSaveOutput }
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
