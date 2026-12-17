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
        var macViews: String?
        var windowsViews: String?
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
                for path in group.paths {
                    guard !path.lowercased().hasPrefix("downaudible library/") else { throw PortableArchiveError.unsafePath(path) }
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
