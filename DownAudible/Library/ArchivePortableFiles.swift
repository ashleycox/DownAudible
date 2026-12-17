import Foundation

extension ArchiveWorker {
    func exportPortableArchive(
        books: [AudibleBook], account: String, marketplace: String, layout: ArchiveLayout,
        matches: [String: [URL]], checksums: Bool
    ) throws -> Int {
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        loadRecords()
        let storedRoot = layout.root.standardizedFileURL
        let root = PortableArchive.normalizedRoot(storedRoot)
        let titleRecords = records.keys.sorted().reduce(into: [String: [Record]]()) { result, key in
            guard let parts = Self.recordParts(key), parts.root == storedRoot.path, parts.account == account,
                  let record = records[key] else { return }
            result[parts.asin, default: []].append(record)
        }
        let metadata = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        var entries: [PortableArchiveBook] = []
        var files: [URL: PortableArchiveFile] = [:]

        func members(_ urls: [URL], record: Record?) throws -> [PortableArchiveFile] {
            var captured: [PortableArchiveFile] = []
            for url in urls {
                try Task.checkCancellation()
                guard record?.contains(url) != false else { return [] }
                let member: PortableArchiveFile?
                if let known = files[url] {
                    member = known
                } else {
                    member = try PortableArchiveFile.capture(
                        url, root: root, expectedBytes: record?.fileSizes?[url], checksums: checksums
                    )
                    files[url] = member
                }
                guard let member else { return [] }
                captured.append(member)
            }
            return captured
        }

        for identifier in Set(metadata.keys).union(titleRecords.keys).sorted() {
            var groups: [PortableArchiveGroup] = []
            var extras: [PortableArchiveExtra] = []
            func append(_ kind: PortableArchiveGroup.Kind, _ urls: [URL], _ record: Record?) throws {
                let captured = try members(urls, record: record)
                guard !captured.isEmpty else { return }
                let group = PortableArchiveGroup(kind: kind, files: captured)
                if !groups.contains(group) { groups.append(group) }
            }
            func extra(_ role: PortableArchiveExtra.Role, _ label: String, _ url: URL?, _ record: Record) throws {
                guard let url, let member = try members([url], record: record).first else { return }
                let entry = PortableArchiveExtra(role: role, label: label, file: member)
                if !extras.contains(entry) { extras.append(entry) }
            }
            for record in titleRecords[identifier, default: []] {
                try append(.original, record.originals.map(\.url), record)
                try append(.converted, record.converted.map { [$0] } ?? [], record)
                for copy in (record.conversions ?? [:]).values {
                    try append(.converted, copy, record)
                }
                for copy in record.bookVariants ?? [] where copy.kind == .converted && copy.isExternal != true {
                    try append(.converted, copy.files, record)
                }
                for copy in record.history ?? [] {
                    let kind: PortableArchiveGroup.Kind = copy.allSatisfy {
                        PortableArchive.playableAudio.contains($0.pathExtension.lowercased())
                    } ? .converted : .original
                    try append(kind, copy, record)
                }
                try extra(.cover, "cover", record.cover, record)
                try extra(.pdf, "pdf", record.pdf, record)
                try extra(.annotations, "annotations", record.annotations, record)
                for (label, url) in record.covers ?? [:] { try extra(.cover, label, url, record) }
                for (label, url) in record.chapters ?? [:] { try extra(.chapters, label, url, record) }
            }
            try append(.matched, matches[identifier, default: []], nil)
            if !groups.isEmpty || !extras.isEmpty {
                let book = metadata[identifier]
                entries.append(.init(asin: identifier, title: book?.title ?? identifier, authors: book?.authors ?? [],
                                     marketplace: marketplace, audio: groups, extras: extras))
            }
        }
        try PortableArchive.write(entries, in: root)
        return entries.count
    }

    func readPortableArchive(in root: URL) throws -> [PortableArchiveBook] {
        try PortableArchive.read(in: root)
    }

    func attachPortableArchive(
        _ books: [PortableArchiveBook], account: String, marketplace: String, layout: ArchiveLayout
    ) throws -> Int {
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        loadRecords()
        var updated = records
        let root = layout.root
        var added = 0
        for book in books where book.marketplace == marketplace {
            try Task.checkCancellation()
            let key = recordKey(layout, account, book.asin)
            var record = updated[key] ?? Record()
            var sizes = record.fileSizes ?? [:]
            func available(_ member: PortableArchiveFile) throws -> URL? {
                guard try member.matches(in: root) else { return nil }
                return try? PortableArchive.file(member.path, in: root)
            }
            var saved = false
            for group in book.audio {
                var paths: [URL] = []
                for member in group.files {
                    if let path = try available(member) { paths.append(path) }
                }
                guard paths.count == group.files.count else { continue }
                for (path, member) in zip(paths, group.files) { sizes[path] = member.bytes }
                let newPaths = paths.filter { !record.knownFiles.contains($0) }
                if record.excludedFromTrash == nil { record.excludedFromTrash = [] }
                record.excludedFromTrash?.formUnion(newPaths)
                record.removedOriginals?.subtract(paths)
                if group.kind == .original && record.originals.isEmpty {
                    record.originals = paths.map { StoredAudio(url: $0, asin: book.asin) }
                } else if !record.audioGroups.contains(paths) {
                    record.history = (record.history ?? []) + [paths]
                }
                saved = true
            }
            for extra in book.extras {
                guard let path = try available(extra.file) else { continue }
                if record.excludedFromTrash == nil { record.excludedFromTrash = [] }
                if !record.knownFiles.contains(path) { record.excludedFromTrash?.insert(path) }
                sizes[path] = extra.file.bytes
                switch extra.role {
                case .cover:
                    if record.covers == nil { record.covers = [:] }
                    record.covers?[extra.label] = path
                    if extra.label == "cover", record.cover == nil { record.cover = path }
                case .pdf:
                    if record.pdf == nil { record.pdf = path }
                case .chapters:
                    if record.chapters == nil { record.chapters = [:] }
                    record.chapters?[extra.label == "chapters" ? "tree" : extra.label] = path
                case .annotations:
                    if record.annotations == nil { record.annotations = path }
                }
                saved = true
            }
            if saved {
                record.fileSizes = sizes
                updated[key] = record
                added += 1
            }
        }
        guard added > 0 else { throw PortableArchiveError.emptyArchive }
        let data = try JSONEncoder().encode(updated)
        records = updated
        defaults.set(data, forKey: indexKey)
        return added
    }

    func portableBackupPlan(from backup: URL, to root: URL) throws -> PortableArchivePlan {
        try PortableArchive.repair(from: backup, to: root)
    }

    func portablePlayerPlan(
        books: [AudibleBook], account: String, layout: ArchiveLayout, matches: [String: [URL]], destination: URL
    ) throws -> PortableArchivePlan {
        let sources = books.map { book in
            let item = shelfBook(book, account: account, layout: layout, matches: matches[book.id, default: []], includePDF: false)
            let available = item?.audio ?? bookFileCopies(for: book.id, account: account, matched: matches[book.id, default: []])
                .first { $0.isPlayable && $0.kind != .edited }?.files ?? []
            return PortableArchivePlan.PlayerBook(asin: book.asin, title: book.title, author: book.authors.first,
                                                  audio: available)
        }
        return try PortableArchive.player(sources, to: destination)
    }

    func bookFileDevicePlan(book: AudibleBook, copy: BookFileCopy, destination: URL) throws -> PortableArchivePlan {
        guard copy.isPlayable, copy.members.allSatisfy({ FileRevision($0.url) == $0.revision }) else {
            throw BookFilesError.stale
        }
        return try PortableArchive.player([.init(asin: book.asin, title: book.title, author: book.authors.first, audio: copy.files)],
                                          to: destination)
    }

    func bookFileRepairPlan(copy: BookFileCopy, from backup: URL) throws -> PortableArchivePlan {
        guard let archiveRoot = copy.archiveRoot else { throw BookFilesError.unavailable }
        let root = PortableArchive.normalizedRoot(archiveRoot)
        let paths = Set(copy.files.compactMap { PortableArchive.relativePath(of: $0.standardizedFileURL, in: archiveRoot) })
        guard !paths.isEmpty else { throw BookFilesError.unavailable }
        return try PortableArchive.repair(from: backup, to: root, selecting: paths)
    }

    func performPortableCopy(_ plan: PortableArchivePlan) throws -> Int {
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        return try PortableArchive.perform(plan)
    }
}
