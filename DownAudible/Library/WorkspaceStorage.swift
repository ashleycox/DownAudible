import Foundation

extension WorkspaceModel {
    var cacheFolder: URL { URL.cachesDirectory.appending(path: "DownAudible/Archive") }

    func clearArchiveCache() throws {
        guard !maintenanceBusy, !isCheckingFiles else { throw ArchiveVerificationError.transfersRunning }
        let manager = FileManager.default
        if manager.fileExists(atPath: cacheFolder.path) { try manager.removeItem(at: cacheFolder) }
        for key in defaults.dictionaryRepresentation().keys where
            (key.hasPrefix("ArchiveIndex") && key.contains(".FileIdentities.")) || key.hasPrefix("ReviewedFiles.") {
            defaults.removeObject(forKey: key)
        }
    }

    private func beginMaintenance() async throws -> LiveLibrary {
        guard canMaintain, libraryAvailable else { throw ArchiveVerificationError.transfersRunning }
        maintenanceBusy = true
        do {
            librarySave?.cancel()
            try await flushLibrary()
            guard let libraryDocument, libraryLease != nil else { throw BookFilesError.stale }
            return libraryDocument
        } catch {
            maintenanceBusy = false
            throw error
        }
    }

    private var protectedPaths: Set<String> {
        var paths = Set<String>()
        for matches in Array(matchesByAccount.values) + [localMatches] {
            for file in (Array(matches.manual.values) + Array(matches.automatic.values)).joined() {
                if let path = PortableArchive.relativePath(of: file, in: outputDirectory) { paths.insert(path) }
            }
        }
        return paths
    }

    func storageReport() async throws -> ArchiveReport {
        let document = try await beginMaintenance()
        defer { maintenanceBusy = false }
        return try await inspectArchive(.init(action: "storage", root: outputDirectory.path, profiles: document.profiles,
                                              protected: Array(protectedPaths), cache: cacheFolder.path,
                                              age: automation.age, duplicates: automation.duplicates,
                                              staged: automation.staged, originalTags: automation.originalTags))
    }

    func cleanup(_ items: [ArchiveChange]) async throws {
        let document = try await beginMaintenance()
        defer { maintenanceBusy = false }
        let partial = outputDirectory.appending(path: ".downaudible-incomplete")
        let recovery = outputDirectory.appending(path: "DownAudible Library/Original Tags")
        let folders = ["Partial": partial, "Staged audio": partial, "Original tags": recovery]
        var files = [(URL, FileRevision)]()
        for (kind, root) in folders {
            let selected = items.filter { $0.safe == true && $0.kind == kind }
            guard !selected.isEmpty else { continue }
            guard root.resolvingSymlinksInPath().standardizedFileURL.path == root.standardizedFileURL.path else {
                throw BookFilesError.stale
            }
            for item in selected {
                let file = try PortableArchive.file(item.path, in: root)
                guard let revision = FileRevision(file) else { throw BookFilesError.stale }
                files.append((file, revision))
            }
            _ = try await inspectArchive(.init(action: "verify", root: root.path, protected: Array(protectedPaths),
                                               age: automation.age, changes: selected))
        }
        let duplicates = items.filter { $0.safe == true && $0.kind == "Duplicate" }
        guard files.count + duplicates.count == items.count, libraryAvailable else { throw BookFilesError.stale }
        if !duplicates.isEmpty {
            try await withArchiveTransaction(document) { plan in
                _ = try await inspectArchive(.init(action: "verify", root: outputDirectory.path, profiles: document.profiles,
                    protected: Array(protectedPaths), journal: plan.journal(in: currentLocation).path, changes: duplicates))
                try await updateFiles(document, revision: plan.after, removed: Set(duplicates.map(\.path)))
            }
        }
        for (file, revision) in files {
            guard revision == FileRevision(file) else { throw BookFilesError.stale }
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
        }
        await recheckFiles()
    }

    private var undoFile: URL { currentLocation.local.appending(path: "Reorganisation.json") }

    func organisationPlan(undo: Bool) async throws -> [ArchiveChange] {
        let document = try await beginMaintenance()
        defer { maintenanceBusy = false }
        if undo {
            guard FileManager.default.fileExists(atPath: undoFile.path) else { throw LiveLibrary.Failure(tr("No saved reorganisation.")) }
            let plan = try JSONDecoder().decode(SavedPlan.self, from: Data(contentsOf: undoFile))
            guard plan.root == outputDirectory else { throw BookFilesError.stale }
            return plan.changes
        }
        return try await Self.plan(document, layout: layout, protected: protectedPaths)
    }

    private struct SavedPlan: Codable {
        var root: URL
        var changes: [ArchiveChange]
    }

    @concurrent private static func plan(_ document: LiveLibrary, layout: ArchiveLayout,
                                        protected: Set<String>) async throws -> [ArchiveChange] {
        let counts = Dictionary(grouping: document.profiles.flatMap(\.groups).flatMap(\.paths), by: { $0 })
        var plan = [ArchiveChange]()
        for profile in document.profiles {
            let books = Dictionary((profile.books + (profile.retired ?? [])).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for group in profile.groups where group.managed && group.complete {
                guard var book = books[group.asin] else { continue }
                if let edits = profile.edits?[book.id] {
                    book.title = edits["title"] ?? book.title
                    book.series = edits["series"] ?? book.series
                    book.seriesSequence = edits["seriesSequence"] ?? book.seriesSequence
                    if let authors = edits["authors"] { book.authors = names(authors) }
                    if let narrators = edits["narrators"] { book.narrators = names(narrators) }
                }
                let title = ArchiveTitle(book)
                for (i, name) in group.paths.enumerated() where counts[name]?.count == 1 && !protected.contains(name) {
                    let file = try PortableArchive.file(name, in: layout.root)
                    guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == group.sizes[i] else { continue }
                    let ext = file.pathExtension.lowercased()
                    let multi = group.paths.count > 1
                    let chapter = multi && group.kind == .converted ? i + 1 : nil
                    let part = multi && chapter == nil ? i + 1 : nil
                    let text = chapter == nil ? nil : file.deletingPathExtension().lastPathComponent
                    let dir = try layout.directory(for: title, format: ext, chapterNumber: chapter, chapterTitle: text, partNumber: part)
                    var stem = layout.filenameStem(for: title, format: ext, chapterNumber: chapter, chapterTitle: text, partNumber: part)
                    if group.kind == .annotations { stem += " - Annotations" }
                    if group.kind == .chapters { stem += " - Chapters" }
                    // The library retains ordered paths but may not have the original chapter titles.
                    let template = layout.naming.chapterFilenameTemplate
                    let keepChapter = chapter != nil && (template.isEmpty || template.contains("{chapter}"))
                    let filename = keepChapter ? file.lastPathComponent : layout.originalAAXFilename(file.lastPathComponent)
                        ?? ArchiveLayout.filename(stem, maxBytes: layout.filenameLength - ext.utf8.count - 1) + "." + ext
                    let target = dir.appending(component: filename)
                    if let path = PortableArchive.relativePath(of: target, in: layout.root), path != name {
                        guard let revision = FileRevision(file) else { continue }
                        plan.append(.init(path: name, size: size, destination: path, revision: revision))
                    }
                }
            }
        }
        return plan
    }

    func reorganise(_ changes: [ArchiveChange]) async throws {
        let document = try await beginMaintenance()
        defer { maintenanceBusy = false }
        let root = outputDirectory
        let managed = Set(document.profiles.flatMap(\.groups).filter { $0.managed && $0.complete }.flatMap(\.paths))
        let protected = protectedPaths
        for item in changes {
            let file = try PortableArchive.file(item.path, in: root)
            guard managed.contains(item.path), !protected.contains(item.path),
                  item.stamp != nil || (item.revision != nil && item.revision == FileRevision(file)) else {
                throw BookFilesError.stale
            }
        }
        try await withArchiveTransaction(document, queues: true) { plan in
            try await moveFiles(changes, document: document, plan: plan)
        }
        await recheckFiles()
    }

    private func moveFiles(_ changes: [ArchiveChange], document: LiveLibrary, plan: ArchiveTransaction) async throws {
        let root = outputDirectory
        let report = try await inspectArchive(.init(action: "stage", root: root.path,
                                                    journal: plan.journal(in: currentLocation).path, changes: changes))
        guard let copies = report.items, copies.count == changes.count else { throw BookFilesError.stale }
        var moved = [String: String]()
        var undo = [ArchiveChange]()
        var paths = [URL: URL]()
        for copy in copies {
            guard let destination = copy.destination else { throw BookFilesError.stale }
            moved[copy.path] = destination
            paths[root.appending(path: copy.path).standardizedFileURL] = root.appending(path: destination)
            undo.append(.init(path: destination, size: copy.size, destination: copy.path, stamp: copy.targetStamp))
        }
        var batch = lastBatch, current = transfers, history = transferHistory
        try batch?.relocate(from: root, to: root, files: paths, transfers: &current)
        for index in history.indices {
            var entry = history[index]
            try entry.batch.relocate(from: root, to: root, files: paths, transfers: &entry.transfers)
            history[index] = entry
        }
        try FileManager.default.createDirectory(at: currentLocation.local, withIntermediateDirectories: true)
        try JSONEncoder().encode(SavedPlan(root: root, changes: undo)).write(to: undoFile, options: .atomic)
        lastBatch = batch
        transfers = current
        transferHistory = history
        try await saveQueue()
        try await shelfQueue.relocate(paths)
        _ = try await inspectArchive(.init(action: "verify", root: root.path, changes: copies))
        try await updateFiles(document, revision: plan.after, moved: moved)
    }

    private func updateFiles(_ original: LiveLibrary, revision: UUID, moved: [String: String] = [:],
                             sizes: [String: Int] = [:], removed: Set<String> = []) async throws {
        var document = original
        for index in document.profiles.indices {
            document.profiles[index].groups = original.profiles[index].groups.compactMap { old in
                guard removed.isDisjoint(with: old.paths) else { return nil }
                var group = old
                group.paths = old.paths.map { moved[$0] ?? $0 }
                group.sizes = old.paths.enumerated().map { sizes[$0.element] ?? old.sizes[$0.offset] }
                return group
            }
        }
        document.revision = revision
        try await installArchive(document)
        try document.write(currentLocation.storage, replacing: original.revision, baseline: libraryDocument, mediaRoot: outputDirectory)
        libraryDocument = document
        rememberLibrary()
    }

    func saveMetadata(_ book: AudibleBook, fields: [String: String], update: Bool) async throws {
        let document = try await beginMaintenance()
        defer { maintenanceBusy = false }
        guard let id = activeAccountID, let profile = document.profiles.first(where: { $0.id == (profileIDs[id] ?? id) }) else {
            throw BookFilesError.stale
        }
        let groups = profile.groups.filter { $0.asin == book.id && $0.kind == .converted && $0.managed && $0.complete }
        let changes = groups.flatMap { group in
            zip(group.paths, group.sizes).map { ArchiveChange(path: $0, size: $1, chapter: group.paths.count > 1) }
        }
        try await withArchiveTransaction(document) { plan in
            var sizes = [String: Int]()
            if update && !changes.isEmpty {
                let request = ArchiveRequest(action: "tags", root: outputDirectory.path,
                                             journal: plan.journal(in: currentLocation).path, changes: changes,
                                             encoder: try media.executable(named: "ffmpeg").path, metadata: fields)
                let result = try await inspectArchive(request)
                guard let items = result.items, items.count == changes.count else { throw BookFilesError.stale }
                for item in items { sizes[item.path] = item.size }
            }
            var editedDocument = document
            guard let index = document.profiles.firstIndex(where: { $0.id == profile.id }) else { throw BookFilesError.stale }
            var edits = profile.edits ?? [:]
            edits[book.id] = fields
            editedDocument.profiles[index].edits = edits
            try await updateFiles(editedDocument, revision: plan.after, sizes: sizes)
            metadataEdits[id] = edits
            books = (catalogSnapshots[id]?.books ?? []).map { edited($0, for: id) }
        }
    }
}
