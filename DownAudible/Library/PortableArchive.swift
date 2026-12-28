import CryptoKit
import Darwin
import Foundation

enum PortableArchiveError: LocalizedError {
    case invalidIndex
    case unsafePath(String)
    case emptyArchive
    case accountMarketplace
    case invalidDestination
    case changed(String)
    case conflict(String)

    var errorDescription: String? {
        switch self {
        case .invalidIndex: tr("The archive index is invalid or uses an unsupported version.")
        case .unsafePath(let path): tr("The archive index contains an unsafe file path: {0}.", path)
        case .emptyArchive: tr("No complete saved audio or companion files were found in this archive folder.")
        case .accountMarketplace: tr("This archive has no books from the selected account’s marketplace.")
        case .invalidDestination: tr("Choose separate archive and backup folders.")
        case .changed(let name): tr("{0} changed or moved after the preview. Review the operation again.", name)
        case .conflict(let name): tr("No safe location was available to preserve {0}.", name)
        }
    }
}

struct PortableArchiveFile: Codable, Hashable, Sendable {
    let path: String
    let bytes: Int
    let sha256: String?

    static func capture(
        _ file: URL, root: URL, expectedBytes: Int?, checksums: Bool
    ) throws -> Self? {
        try Task.checkCancellation()
        guard let relative = PortableArchive.relativePath(of: file, in: root),
              let source = try? PortableArchive.file(relative, in: root),
              let before = PortableArchive.revision(source),
              expectedBytes == nil || expectedBytes == before.bytes else { return nil }
        do {
            let hash = try checksums ? PortableArchive.digest(source) : nil
            guard before == PortableArchive.revision(source) else { return nil }
            return Self(path: relative, bytes: before.bytes, sha256: hash)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }

    func matches(in root: URL) throws -> Bool {
        try Task.checkCancellation()
        let file = try PortableArchive.file(path, in: root)
        guard PortableArchive.revision(file)?.bytes == bytes else { return false }
        guard let sha256 else { return true }
        do {
            return try PortableArchive.digest(file) == sha256
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return false
        }
    }
}

struct PortableArchiveGroup: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case original, converted, matched }

    let kind: Kind
    let files: [PortableArchiveFile]
}

struct PortableArchiveExtra: Codable, Hashable, Sendable {
    enum Role: String, Codable, Sendable { case cover, pdf, chapters, annotations }

    let role: Role
    let label: String
    let file: PortableArchiveFile
}

struct PortableArchiveBook: Codable, Identifiable, Sendable {
    let asin: String
    let title: String
    let authors: [String]
    let marketplace: String
    let audio: [PortableArchiveGroup]
    let extras: [PortableArchiveExtra]

    var id: String { "\(marketplace):\(asin)" }
    var files: [PortableArchiveFile] { audio.flatMap(\.files) + extras.map(\.file) }
}

struct PortableArchivePlan: Sendable {
    struct Copy: Sendable {
        let source: URL
        let target: String
        let checksum: String
        let priorChecksum: String?
    }

    struct PlayerBook: Sendable {
        let asin: String
        let title: String
        let author: String?
        let audio: [URL]
    }

    let root: URL
    var copies: [Copy] = []
    var skipped: [String] = []
}

enum PortableArchive {
    static let indexName = "DownAudible Archive.json"
    static let playableAudio: Set<String> = ["m4b", "m4a", "mp3"]
    private static let audio = playableAudio.union(["aa", "aax", "aaxc"])
    private static let indexLimit = 64 * 1_024 * 1_024
    static let invalidPathCharacters = CharacterSet(charactersIn: "/\\:<>\"|?*")
    private static let reservedWindowsNames = Set(
        ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"] +
            (1...9).flatMap { ["COM\($0)", "LPT\($0)"] } + ["COM¹", "COM²", "COM³", "LPT¹", "LPT²", "LPT³"]
    )

    private struct Index: Codable {
        let version: Int
        let books: [PortableArchiveBook]
    }

    struct Revision: Equatable {
        let bytes: Int
        let modified: Date
        let inode: UInt64?
    }

    static func revision(_ file: URL) -> Revision? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
              values[.type] as? FileAttributeType == .typeRegular,
              let size = values[.size] as? Int, size > 0,
              let modified = values[.modificationDate] as? Date else { return nil }
        return Revision(bytes: size, modified: modified, inode: (values[.systemFileNumber] as? NSNumber)?.uint64Value)
    }

    static func normalizedRoot(_ folder: URL) -> URL {
        folder.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func file(_ path: String, in root: URL) throws -> URL {
        guard !path.isEmpty, path.utf8.count <= 4_096 else { throw PortableArchiveError.unsafePath(path) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ part in
            !part.isEmpty && !part.hasSuffix(".") && !part.hasSuffix(" ") &&
                !isReservedWindowsName(String(part)) &&
                !part.unicodeScalars.contains(where: { $0.value < 32 || invalidPathCharacters.contains($0) })
        }) else { throw PortableArchiveError.unsafePath(path) }
        var current = root
        for part in parts {
            current.append(component: String(part))
            if (try? current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw PortableArchiveError.unsafePath(path)
            }
        }
        return current
    }

    static func relativePath(of file: URL, in root: URL) -> String? {
        let path = file.standardizedFileURL.path
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    static func read(in root: URL) throws -> [PortableArchiveBook] {
        let (books, _) = try loadIndex(in: root)
        guard !books.isEmpty else { throw PortableArchiveError.emptyArchive }
        return books
    }

    private static func loadIndex(in root: URL) throws -> (books: [PortableArchiveBook], original: Data?) {
        let url = try file(indexName, in: root)
        guard let bytes = revision(url)?.bytes, bytes <= indexLimit else { throw PortableArchiveError.invalidIndex }
        let data = try Data(contentsOf: url)
        let index = try JSONDecoder().decode(Index.self, from: data)
        guard index.version == 1 else { throw PortableArchiveError.invalidIndex }
        let unsafe = try validate(index.books, in: root, recoveringPaths: true)
        guard !unsafe.isEmpty else { return (index.books, nil) }
        let books = index.books.compactMap { book -> PortableArchiveBook? in
            let audio = book.audio.filter { group in group.files.allSatisfy { !unsafe.contains($0.path) } }
            let extras = book.extras.filter { !unsafe.contains($0.file.path) }
            guard !audio.isEmpty || !extras.isEmpty else { return nil }
            return .init(asin: book.asin, title: book.title, authors: book.authors, marketplace: book.marketplace,
                         audio: audio, extras: extras)
        }
        return (books, data)
    }

    static func write(_ books: [PortableArchiveBook], in root: URL) throws {
        guard !books.isEmpty else { throw PortableArchiveError.emptyArchive }
        try validate(books, in: root)
        let indexURL = try file(indexName, in: root)
        var original: Data?
        var combined = Dictionary(uniqueKeysWithValues: books.map { (key($0.id), $0) })
        if FileManager.default.fileExists(atPath: indexURL.path) {
            let freshFiles = Dictionary(books.flatMap(\.files).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            let existing = try loadIndex(in: root)
            original = existing.original
            for old in existing.books {
                let identity = key(old.id)
                let current = combined[identity]
                var audio = current?.audio ?? []
                var extras = current?.extras ?? []
                for group in old.audio {
                    let entry = PortableArchiveGroup(kind: group.kind, files: group.files.map { freshFiles[$0.path] ?? $0 })
                    if !audio.contains(entry) { audio.append(entry) }
                }
                for extra in old.extras {
                    let entry = PortableArchiveExtra(role: extra.role, label: extra.label, file: freshFiles[extra.file.path] ?? extra.file)
                    if !extras.contains(entry) { extras.append(entry) }
                }
                let metadata = current ?? old
                combined[identity] = .init(asin: metadata.asin, title: metadata.title, authors: metadata.authors,
                                           marketplace: metadata.marketplace, audio: audio, extras: extras)
            }
        }
        let updated = combined.keys.sorted().compactMap { combined[$0] }
        try validate(updated, in: root)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Index(version: 1, books: updated))
        guard data.count <= indexLimit else { throw PortableArchiveError.invalidIndex }
        try Task.checkCancellation()
        if let original {
            let backup = root.appending(component: "DownAudible Archive Before Path Recovery-\(UUID()).json")
            try original.write(to: backup, options: .withoutOverwriting)
        }
        try data.write(to: indexURL, options: .atomic)
    }

    @discardableResult
    private static func validate(_ books: [PortableArchiveBook], in root: URL, recoveringPaths: Bool = false) throws -> Set<String> {
        var unsafe = Set<String>()
        var identities: Set<String> = []
        var fingerprints: [String: PortableArchiveFile] = [:]
        for book in books {
            try Task.checkCancellation()
            guard !book.asin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, book.asin.utf8.count <= 64,
                  !book.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, book.title.utf8.count <= 4_096,
                  !book.marketplace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, book.marketplace.utf8.count <= 16,
                  book.authors.allSatisfy({ $0.utf8.count <= 4_096 }),
                  identities.insert(key(book.id)).inserted else { throw PortableArchiveError.invalidIndex }
            for group in book.audio {
                guard !group.files.isEmpty, Set(group.files.map { key($0.path) }).count == group.files.count,
                      group.files.allSatisfy({ audio.contains(URL(filePath: $0.path).pathExtension.lowercased()) }) else {
                    throw PortableArchiveError.invalidIndex
                }
            }
            for extra in book.extras {
                let allowed: Set<String> = switch extra.role {
                case .cover: ["jpg", "jpeg", "png", "webp"]
                case .pdf: ["pdf"]
                case .chapters, .annotations: ["json"]
                }
                guard allowed.contains(URL(filePath: extra.file.path).pathExtension.lowercased()) else {
                    throw PortableArchiveError.invalidIndex
                }
            }
            for member in book.files {
                guard member.bytes > 0, member.sha256.map(validDigest) ?? true, key(member.path) != key(indexName) else {
                    throw PortableArchiveError.invalidIndex
                }
                let identity = key(member.path)
                if let existing = fingerprints.updateValue(member, forKey: identity), existing != member {
                    throw PortableArchiveError.invalidIndex
                }
                do {
                    _ = try file(member.path, in: root)
                } catch PortableArchiveError.unsafePath where recoveringPaths {
                    unsafe.insert(member.path)
                }
            }
        }
        return unsafe
    }

    private static func validDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func key(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func isReservedWindowsName(_ name: String) -> Bool {
        let stem = (name.components(separatedBy: ".").first ?? name).trimmingCharacters(in: .whitespaces)
        return reservedWindowsNames.contains(stem.uppercased())
    }

    static func digest(_ file: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hex(hash.finalize())
    }

    private static func hex(_ hash: SHA256.Digest) -> String {
        hash.map {
            let digits = String($0, radix: 16)
            return digits.count < 2 ? "0" + digits : digits
        }.joined()
    }

    static func repair(from backup: URL, to root: URL, selecting paths: Set<String>? = nil) throws -> PortableArchivePlan {
        guard root != backup, relativePath(of: root, in: backup) == nil,
              relativePath(of: backup, in: root) == nil else { throw PortableArchiveError.invalidDestination }
        var plan = PortableArchivePlan(root: root)
        var seen: Set<String> = []
        for member in try read(in: backup).flatMap(\.files)
        where (paths?.contains(member.path) ?? true) && seen.insert(member.path).inserted {
            try Task.checkCancellation()
            let source = try file(member.path, in: backup)
            let target = try file(member.path, in: root)
            guard try member.matches(in: backup) else {
                plan.skipped.append(tr("{0} needs a valid backup copy", member.path))
                continue
            }
            let expected = try member.sha256 ?? digest(source)
            let current: String?
            if FileManager.default.fileExists(atPath: target.path) {
                guard (try target.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else {
                    plan.skipped.append(tr("{0} is blocked by an existing folder", member.path))
                    continue
                }
                current = try digest(target)
            } else {
                current = nil
            }
            if current != expected {
                plan.copies.append(.init(source: source, target: member.path, checksum: expected, priorChecksum: current))
            }
        }
        for path in (paths ?? []).subtracting(seen).sorted() { plan.skipped.append(tr("{0} needs a valid backup copy", path)) }
        return plan
    }

    static func player(_ books: [PortableArchivePlan.PlayerBook], to root: URL) throws -> PortableArchivePlan {
        var plan = PortableArchivePlan(root: root)
        var destinations: Set<String> = []
        for book in books {
            try Task.checkCancellation()
            guard !book.audio.isEmpty, book.audio.allSatisfy({
                playableAudio.contains($0.pathExtension.lowercased()) && revision($0) != nil
            }) else {
                plan.skipped.append(tr("{0} has no complete playable copy", book.title))
                continue
            }
            let parent = "\(safeComponent(book.author ?? "Unknown Author"))/\(safeComponent(book.title)) (\(safeComponent(book.asin)))"
            var group: [PortableArchivePlan.Copy] = []
            var groupDestinations: Set<String> = []
            var conflict = false
            var identical = 0
            for (offset, source) in book.audio.enumerated() {
                var stem = safeComponent(source.deletingPathExtension().lastPathComponent)
                if book.audio.count > 1 {
                    let number = String(offset + 1)
                    stem = String(repeating: "0", count: max(0, 3 - number.count)) + number + " - " + stem
                }
                let relative = "\(parent)/\(stem).\(source.pathExtension.lowercased())"
                let target = try file(relative, in: root)
                let identity = key(relative)
                if destinations.contains(identity) || !groupDestinations.insert(identity).inserted ||
                    source.resolvingSymlinksInPath() == target.resolvingSymlinksInPath() {
                    conflict = true
                    break
                }
                let checksum = try digest(source)
                if FileManager.default.fileExists(atPath: target.path) {
                    guard revision(target) != nil, try digest(target) == checksum else {
                        conflict = true
                        break
                    }
                    identical += 1
                } else {
                    group.append(.init(source: source, target: relative, checksum: checksum, priorChecksum: nil))
                }
            }
            if conflict {
                plan.skipped.append(tr("{0} conflicts with files at the destination", book.title))
            } else {
                plan.copies += group
                destinations.formUnion(groupDestinations)
                if identical > 0 {
                    plan.skipped.append(identical == 1
                        ? tr("{0} already has 1 matching file at the destination", book.title)
                        : tr("{0} already has {1} matching files at the destination", book.title, identical))
                }
            }
        }
        return plan
    }

    private static func safeComponent(_ text: String) -> String {
        let trim = CharacterSet(charactersIn: " .")
        let sanitized = text.precomposedStringWithCanonicalMapping.unicodeScalars.map { scalar in
            scalar.value < 32 || invalidPathCharacters.contains(scalar) ? "_" : String(scalar)
        }.joined().trimmingCharacters(in: trim)
        var bytes = 0
        let prefix = sanitized.unicodeScalars.prefix { scalar in
            bytes += String(scalar).utf8.count
            return bytes <= 80
        }
        var result = String(String.UnicodeScalarView(prefix)).trimmingCharacters(in: trim)
        if isReservedWindowsName(result) { result = "_" + result }
        return result.isEmpty ? "Audiobook" : result
    }

    static func perform(_ plan: PortableArchivePlan) throws -> Int {
        for copy in plan.copies {
            try Task.checkCancellation()
            try perform(copy, in: plan.root)
        }
        return plan.copies.count
    }

    private static func perform(_ copy: PortableArchivePlan.Copy, in root: URL) throws {
        let manager = FileManager.default
        guard revision(copy.source) != nil else { throw PortableArchiveError.changed(copy.source.lastPathComponent) }
        let target = try file(copy.target, in: root)
        let directory = target.deletingLastPathComponent()
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appending(component: ".downaudible-copy-\(UUID().uuidString)")
        guard manager.createFile(atPath: temporary.path, contents: nil) else {
            throw PortableArchiveError.conflict(target.lastPathComponent)
        }
        defer { try? manager.removeItem(at: temporary) }
        let input = try FileHandle(forReadingFrom: copy.source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        var hash = SHA256()
        while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
            try output.write(contentsOf: data)
        }
        try output.synchronize()
        guard hex(hash.finalize()) == copy.checksum else { throw PortableArchiveError.changed(copy.source.lastPathComponent) }
        _ = try file(copy.target, in: root)
        let damaged: URL?
        if let previous = copy.priorChecksum {
            guard (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  try digest(target) == previous else {
                throw PortableArchiveError.changed(target.lastPathComponent)
            }
            let name = target.lastPathComponent
            guard let available = (1...1_000).map({ directory.appending(component: "\(name).damaged-\($0)") })
                .first(where: { !manager.fileExists(atPath: $0.path) }) else {
                throw PortableArchiveError.conflict(name)
            }
            try moveNew(at: target, to: available)
            damaged = available
        } else {
            damaged = nil
        }
        do {
            try moveNew(at: temporary, to: target)
        } catch {
            if let damaged { try? moveNew(at: damaged, to: target) }
            throw error
        }
    }

    private static func moveNew(at source: URL, to target: URL) throws {
        let result = renamex_np(source.path, target.path, UInt32(RENAME_EXCL))
        guard result != 0 else { return }
        let failure = errno
        if failure == ENOTSUP {
            try FileManager.default.moveItem(at: source, to: target)
        } else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure), userInfo: [NSFilePathErrorKey: target.path])
        }
    }
}
