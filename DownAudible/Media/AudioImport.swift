import Foundation

struct AudioImport: Identifiable, Sendable {
    enum Action: String, CaseIterable, Identifiable {
        case copy = "Copy", move = "Move", link = "Link in Place"
        var id: Self { self }
    }

    struct Choice: Identifiable, Sendable {
        let files: [LocalAudioFile]
        let revisions: [FileRevision]
        let reason: String
        let incomplete: Bool
        var asin: String?
        var selected: Bool
        var id: URL { files[0].url }
    }

    let id = UUID()
    let directory: URL
    let account: UUID
    let layout: ArchiveLayout
    var choices: [Choice]

    static func matches(_ files: [LocalAudioFile], books: [AudibleBook], existing: Set<String>) throws -> [Choice] {
        var claimed = existing
        let byID = Dictionary(grouping: books) { $0.asin.uppercased() }
        let numbered = files.map { original in
            var file = original
            let stem = file.url.deletingPathExtension().lastPathComponent
            if let part = stem.firstMatch(of: /(?i)^(.+?)[ _.-]+(?:part|chapter|track)[ _.-]*(\d{1,5})(?:[ _.-]+of[ _.-]+(\d{1,5}))?$/) {
                file.collectionTitle = file.collectionTitle ?? String(part.1)
                file.trackNumber = Int(part.2)
                file.trackTotal = part.3.flatMap { Int($0) } ?? file.trackTotal
                file.isSegment = true
            } else if file.trackNumber == nil,
                      let prefix = stem.firstMatch(of: /(?i)^(?:part|chapter|track)?[ _.-]*(\d{1,3})(?:[ _.-]|$)/) {
                file.trackNumber = Int(prefix.1)
            }
            return file
        }
        let groups = Dictionary(grouping: numbered) { file -> String in
            guard (file.trackNumber != nil || file.isSegment == true) && file.edited != true else { return file.url.path }
            return [file.url.deletingLastPathComponent().path, file.format, file.asin ?? "", file.collectionTitle ?? ""]
                .joined(separator: "\u{0}")
        }
        var results: [Choice] = []
        for key in groups.keys.sorted() {
            guard let group = groups[key] else { continue }
            try Task.checkCancellation()
            let ordered = group.sorted {
                if let a = $0.trackNumber, let b = $1.trackNumber, a != b { return a < b }
                return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
            }
            let revisions = ordered.compactMap { FileRevision($0.url) }
            guard let first = ordered.first, revisions.count == ordered.count else { continue }
            let numbers = ordered.compactMap(\.trackNumber)
            let incomplete = ordered.contains { $0.edited == true || ($0.trackTotal.map { $0 != ordered.count } ?? false) }
                || (ordered.count > 1 && !numbers.isEmpty && numbers != Array(1...ordered.count))
                || (ordered.count == 1 && first.isSegment == true)
            let durations = ordered.compactMap(\.durationSeconds)
            let duration = durations.count == ordered.count ? durations.reduce(0, +) : nil
            let candidate = LocalAudioFile(url: first.url, format: first.format,
                title: first.collectionTitle ?? first.title, author: first.collectionAuthor ?? first.author,
                asin: first.asin, durationSeconds: duration, collectionTitle: first.title, collectionAuthor: first.author)
            let candidates = first.asin.map { byID[$0.uppercased()] ?? [] } ?? books
            let matches = try LocalAudioIndex(files: [candidate]).matches(for: candidates)
            let asin = matches.keys.first
            let known = asin.map(claimed.contains) == true
            if let asin, !incomplete { claimed.insert(asin) }
            let reason = incomplete ? tr("Edited or incomplete set") : known ? tr("Another copy is saved")
                : asin == nil ? tr("Choose a book or skip") : first.asin == nil ? tr("Title and book details") : tr("Audible identifier")
            results.append(Choice(files: ordered, revisions: revisions, reason: reason, incomplete: incomplete,
                                  asin: incomplete ? nil : asin, selected: !incomplete && asin != nil && !known))
        }
        return results.sorted { $0.id.path.localizedStandardCompare($1.id.path) == .orderedAscending }
    }
}

// A source may be retired only after every destination is verified and its library entry is durable.
struct VerifiedCopy: Codable, Sendable {
    let source: URL
    let target: URL
    let revision: FileRevision
    let checksum: String

    static func stage(_ source: URL, to target: URL, root: URL, revision: FileRevision) throws -> Self {
        guard let relative = PortableArchive.relativePath(of: target, in: root),
              try PortableArchive.file(relative, in: root) == target, FileRevision(source) == revision else {
            throw PortableArchiveError.changed(source.lastPathComponent)
        }
        let checksum = try PortableArchive.digest(source)
        let operation = PortableArchivePlan.Copy(source: source, target: relative, checksum: checksum, priorChecksum: nil)
        _ = try PortableArchive.perform(.init(root: root, copies: [operation]))
        guard try PortableArchive.digest(target) == checksum, FileRevision(source) == revision else {
            throw PortableArchiveError.changed(source.lastPathComponent)
        }
        return Self(source: source, target: target, revision: revision, checksum: checksum)
    }

    func retire() throws {
        guard FileRevision(source) == revision, try PortableArchive.digest(target) == checksum,
              try PortableArchive.digest(source) == checksum, FileRevision(source) == revision else {
            throw PortableArchiveError.changed(source.lastPathComponent)
        }
        try FileManager.default.trashItem(at: source, resultingItemURL: nil)
    }
}
