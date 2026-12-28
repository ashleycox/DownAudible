import CryptoKit
import Foundation

extension ArchiveWorker {
    func retire(_ copies: [VerifiedCopy]) throws {
        for copy in copies { try copy.retire() }
    }
}

extension ArchiveWorker {
    func libraryGroups(in root: URL, account: String) -> [LiveLibrary.Group] {
        loadRecords()
        // Use the same spelling as recordKey and relativePath, including for /private/var.
        let root = root.standardizedFileURL
        var result: [LiveLibrary.Group] = []
        var seen = Set<String>()
        for (key, record) in records.sorted(by: { $0.key < $1.key }) {
            guard let parts = Self.recordParts(key), parts.root == root.path, parts.account == account else { continue }
            func add(_ kind: BookFileKind, _ files: [URL], managed: Bool = true, recipe: String? = nil,
                     variant: BookFileVariant? = nil) {
                let paths = files.compactMap { PortableArchive.relativePath(of: $0, in: root) }
                // Keep the whole copy in the local record if any part cannot travel with the library.
                guard paths.count == files.count, !files.isEmpty,
                      LiveLibrary.Group.unsafePath(in: paths, kind: kind, root: root) == nil else { return }
                let identity = ([parts.asin, kind.rawValue] + paths).joined(separator: "\u{0}")
                guard seen.insert(identity).inserted else { return }
                let id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
                let sizes = files.map { record.fileSizes?[$0] ?? Self.fileSize($0) ?? 0 }
                let owned = managed && kind != .linked && files.allSatisfy { record.excludedFromTrash?.contains($0) != true }
                result.append(.init(id: id, asin: parts.asin, kind: kind, paths: paths, sizes: sizes, managed: owned,
                                    complete: kind != .incomplete && kind != .edited, recipe: recipe,
                                    outputID: variant?.outputID ?? recipe.flatMap { record.outputIDs?[$0] },
                                    settings: variant?.settings ?? recipe.flatMap { record.conversionSettings?[$0] }))
            }
            add(.original, record.originals.map(\.url))
            for (recipe, files) in (record.conversions ?? [:]).sorted(by: { $0.key < $1.key }) {
                add(.converted, files, recipe: recipe)
            }
            if let converted = record.converted { add(.converted, [converted]) }
            for files in record.history ?? [] {
                let original = files.allSatisfy { ["aa", "aax", "aaxc"].contains($0.pathExtension.lowercased()) }
                add(original ? .original : .converted, files)
            }
            for variant in record.bookVariants ?? [] {
                add(variant.kind, variant.files, managed: variant.isExternal != true, recipe: variant.recipe, variant: variant)
            }
            for (kind, file) in record.companions { add(kind, [file]) }
        }
        return result.sorted { $0.id < $1.id }
    }

    func selectIndex(_ id: UUID?) {
        indexKey = id.map { "ArchiveIndex.\($0)" } ?? "ArchiveIndex"
        loaded = false
        records = [:]
    }

    func installGroups(_ groups: [LiveLibrary.Group], account: String, layout: ArchiveLayout,
                       previousRoot: URL? = nil, keepPrevious: Bool = false) throws {
        loadRecords()
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        let layout = layout.moved(to: layout.root.standardizedFileURL)
        let previousRoot = previousRoot?.standardizedFileURL
        var updated = records
        var links: [String: [BookFileVariant]] = [:]
        for (key, record) in records {
            guard let parts = Self.recordParts(key), parts.account == account,
                  parts.root == layout.root.path || parts.root == previousRoot?.path else { continue }
            let external = (record.bookVariants ?? []).filter {
                ($0.kind == .linked || $0.isExternal == true) && !$0.files.allSatisfy {
                    PortableArchive.relativePath(of: $0, in: layout.root) != nil
                }
            }
            links[parts.asin, default: []] += external
            if parts.root != layout.root.path {
                for files in record.audioGroups where keepPrevious || files.contains(where: {
                    record.excludedFromTrash?.contains($0) == true
                }) {
                    links[parts.asin, default: []].append(.init(kind: .linked, files: files, added: .now,
                                                               isExternal: true, expectedSizes: record.fileSizes))
                }
            }
            if !keepPrevious || parts.root == layout.root.path { updated.removeValue(forKey: key) }
        }
        for group in groups {
            let files = try group.paths.map { try PortableArchive.file($0, in: layout.root) }
            let key = recordKey(layout, account, group.asin)
            var record = updated[key] ?? Record()
            var sizes = record.fileSizes ?? [:]
            for (url, size) in zip(files, group.sizes) where size > 0 { sizes[url] = size }
            record.fileSizes = sizes
            if !group.managed { record.excludedFromTrash = (record.excludedFromTrash ?? []).union(files) }
            let kind = group.kind.isAudio && group.kind != .edited && !group.complete ? .incomplete : group.kind
            let settings = group.settings ?? group.recipe
            let normalized = kind == .converted ? ConversionPreferences.portableRecipe(settings) : nil
            let recipe = try normalized.map(Self.recipeKey) ?? group.recipe
            switch kind {
            case .original where record.originals.isEmpty:
                record.originals = files.map { StoredAudio(url: $0, asin: group.asin) }
            case .converted where recipe != nil && recipe.flatMap({ record.conversions?[$0] }) == nil:
                if let recipe {
                    record.addConversion(files, key: recipe, output: normalized)
                    if record.outputIDs == nil { record.outputIDs = [:] }
                    if record.conversionSettings == nil { record.conversionSettings = [:] }
                    record.outputIDs?[recipe] = group.outputID
                    if let saved = group.settings { record.conversionSettings?[recipe] = saved }
                }
            case .pdf where record.pdf == nil && files.count == 1: record.pdf = files.first
            case .annotations where record.annotations == nil && files.count == 1: record.annotations = files.first
            case .cover where files.count == 1:
                if record.cover == nil { record.cover = files.first }
                else {
                    var covers = record.covers ?? [:]
                    covers[group.id] = files.first
                    record.covers = covers
                }
            case .chapters where files.count == 1:
                var chapters = record.chapters ?? [:]
                chapters[group.id] = files.first
                record.chapters = chapters
            default:
                links[group.asin, default: []].append(.init(
                    kind: kind, files: files, added: nil, isExternal: !group.managed, expectedSizes: sizes,
                    recipe: group.recipe, outputID: group.outputID, settings: group.settings
                ))
            }
            updated[key] = record
        }
        for (asin, variants) in links where !variants.isEmpty {
            let key = recordKey(layout, account, asin)
            updated[key, default: Record()].bookVariants = variants
        }
        let data = try JSONEncoder().encode(updated)
        defaults.set(data, forKey: indexKey)
        guard defaults.data(forKey: indexKey) == data else { throw ArchiveError.cannotSaveOutput }
        records = updated
    }

    func partialGroups(root: URL, books: [String], account: String) throws -> [LiveLibrary.Group] {
        let folders = IncompleteDownloads.folders(in: root)
        guard !folders.isEmpty else { return [] }
        var groups: [LiveLibrary.Group] = []
        for id in Set(books) {
            let folder = IncompleteDownloads.folder(for: id, account: account, root: root)
            guard folders.contains(folder.lastPathComponent) else { continue }
            let audio = folder.appending(path: "audio")
            guard let relative = PortableArchive.relativePath(of: audio, in: root) else { continue }
            let directory = try PortableArchive.file(relative, in: root)
            guard FileManager.default.fileExists(atPath: directory.path) else { continue }
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                guard ["partial", "aax", "aaxc", "aa", "mp3", "m4a", "m4b"].contains(url.pathExtension.lowercased()),
                      let path = PortableArchive.relativePath(of: url, in: root), let size = Self.fileSize(url) else { continue }
                groups.append(.init(id: UUID().uuidString, asin: id, kind: .incomplete, paths: [path],
                                    sizes: [size], managed: true, complete: false, recipe: nil))
            }
        }
        return groups
    }

    func stageMove(_ groups: [LiveLibrary.Group], from old: URL, to new: URL) throws -> [VerifiedCopy] {
        guard !new.pathComponents.starts(with: old.pathComponents), !old.pathComponents.starts(with: new.pathComponents)
        else { throw LiveLibrary.Failure(tr("Choose folders that aren’t inside each other.")) }
        let protected = Set(groups.filter { !$0.managed }.flatMap(\.paths))
        var entries = [String: FileRevision]()
        var names = Set<String>()
        for group in groups where group.managed {
            for (path, size) in zip(group.paths, group.sizes) where entries[path] == nil {
                let source = try PortableArchive.file(path, in: old)
                let target = try PortableArchive.file(path, in: new)
                guard !protected.contains(path), let revision = FileRevision(source), revision.size == size,
                      names.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted,
                      !FileManager.default.fileExists(atPath: target.path) else {
                    throw LiveLibrary.Failure(tr("A file is missing, linked, changed or already exists at the destination. Check {0}.", path))
                }
                entries[path] = revision
            }
        }
        let capacity = try new.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = capacity.volumeAvailableCapacityForImportantUsage,
           entries.values.reduce(UInt64(0), { $0 + $1.size }) > free { throw LiveLibrary.Failure(tr("There isn’t enough space.")) }
        var copies: [VerifiedCopy] = []
        do {
            for (path, revision) in entries.sorted(by: { $0.key < $1.key }) {
                try Task.checkCancellation()
                copies.append(try VerifiedCopy.stage(PortableArchive.file(path, in: old), to: PortableArchive.file(path, in: new),
                                                      root: new, revision: revision))
            }
        } catch {
            for copy in copies where (try? PortableArchive.digest(copy.target)) == copy.checksum
                && FileRevision(copy.source) == copy.revision {
                try? FileManager.default.removeItem(at: copy.target)
            }
            throw error
        }
        return copies
    }
}
