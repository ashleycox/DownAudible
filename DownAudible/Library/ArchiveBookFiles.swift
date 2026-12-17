import CryptoKit
import Foundation

extension ArchiveWorker {
    func bookFileCopies(for book: AudibleBook.ID, account: String, matched: [URL]) -> [BookFileCopy] {
        loadRecords()
        var output: [BookFileCopy] = []
        var seen: Set<[URL]> = []
        let linkedPaths = Set(matched.map(\.standardizedFileURL))

        func append(_ kind: BookFileKind, _ audio: [StoredAudio], root: URL? = nil,
                    record: Record? = nil, added: Date? = nil, isMatched: Bool = false, isExternal: Bool = false,
                    expectedSizes: [URL: Int]? = nil, managed: Bool = false) {
            let items = audio.filter { record?.removedOriginals?.contains($0.url) != true }
            let paths = items.map { $0.url.standardizedFileURL }
            guard !paths.isEmpty, seen.insert(paths).inserted else { return }
            let members = items.map {
                BookFileMember(audio: $0, expectedBytes: expectedSizes?[$0.url] ?? record?.fileSizes?[$0.url],
                               revision: FileRevision($0.url))
            }
            let canTrash = root.map { root in
                (managed || record?.requestID != nil) && kind != .linked && !isExternal && paths.allSatisfy { file in
                    !linkedPaths.contains(file) && record?.excludedFromTrash?.contains(file) != true
                        && Self.trashablePath(file, in: root)
                }
            } ?? false
            output.append(BookFileCopy(kind: kind, members: members, archiveRoot: root, added: added,
                                       canTrash: canTrash, isMatched: isMatched, isExternal: isExternal || kind == .linked))
        }

        func audio(_ paths: [URL]) -> [StoredAudio] { paths.map { StoredAudio(url: $0, asin: nil) } }
        let entries = records.keys.sorted().compactMap { key -> (URL, Record)? in
            guard let parts = Self.recordParts(key), parts.account == account, parts.asin == book,
                  let record = records[key] else { return nil }
            return (URL(filePath: parts.root, directoryHint: .isDirectory), record)
        }
        for (root, record) in entries {
            append(.original, record.originals, root: root, record: record)
            let groups = (record.conversions ?? [:]).values.map { $0 } + [record.converted.map { [$0] } ?? []]
            for group in groups {
                let date = group.compactMap { record.conversionDates?[$0] }.max()
                append(.converted, audio(group), root: root, record: record, added: date)
            }
            for (kind, file) in record.companions { append(kind, audio([file]), root: root, record: record) }
            for variant in record.bookVariants ?? [] where variant.kind != .linked && variant.isExternal != true {
                append(variant.kind, audio(variant.files), root: root, record: record, added: variant.added,
                       expectedSizes: variant.expectedSizes,
                       managed: variant.kind == .converted || variant.kind == .edited || variant.kind == .incomplete)
            }
            for group in record.history ?? [] {
                let converted = group.allSatisfy { PortableArchive.playableAudio.contains($0.pathExtension.lowercased()) }
                let date = group.compactMap { record.conversionDates?[$0] }.max()
                append(converted ? .converted : .original, audio(group), root: root, record: record, added: date)
            }
        }
        append(.linked, audio(matched), isMatched: true)
        for (_, record) in entries {
            for variant in record.bookVariants ?? [] where variant.kind == .linked || variant.isExternal == true {
                append(variant.kind, audio(variant.files), added: variant.added, isExternal: true, expectedSizes: variant.expectedSizes)
            }
        }
        return output.sorted { lhs, rhs in
            let kinds = BookFileKind.allCases
            if lhs.kind != rhs.kind { return kinds.firstIndex(of: lhs.kind)! < kinds.firstIndex(of: rhs.kind)! }
            if lhs.added != rhs.added { return (lhs.added ?? .distantPast) > (rhs.added ?? .distantPast) }
            return lhs.location.localizedStandardCompare(rhs.location) == .orderedAscending
        }
    }

    func linkedBookCopies(for ids: Set<String>, account: String) -> [String: [BookFileVariant]] {
        loadRecords()
        var output: [String: [BookFileVariant]] = [:]
        for key in records.keys.sorted() {
            guard let parts = Self.recordParts(key), parts.account == account, ids.contains(parts.asin),
                  let variants = records[key]?.bookVariants else { continue }
            output[parts.asin, default: []] += variants.filter {
                $0.kind.isAudio && $0.kind != .edited && $0.kind != .incomplete && ($0.kind == .linked || $0.isExternal == true)
            }
        }
        return output
    }

    func checkLinkedBookCopies(for ids: Set<String>, account: String) -> (available: [String: [URL]], missing: [String: [URL]]) {
        var available: [String: [URL]] = [:]
        var missing: [String: [URL]] = [:]
        for (id, copies) in linkedBookCopies(for: ids, account: account) {
            for copy in copies {
                let failures = copy.files.filter { file in
                    guard let size = Self.fileSize(file) else { return true }
                    return copy.expectedSizes?[file].map { $0 != size } ?? false
                }
                if failures.isEmpty, available[id] == nil { available[id] = copy.files }
                if !failures.isEmpty { missing[id, default: []] += failures }
            }
        }
        return (available, missing)
    }

    private static func trashablePath(_ path: URL, in archive: URL) -> Bool {
        let root = PortableArchive.normalizedRoot(archive)
        let normalized = path.standardizedFileURL
        guard FileRevision(normalized) != nil,
              let relative = PortableArchive.relativePath(of: normalized, in: archive.standardizedFileURL),
              let checked = try? PortableArchive.file(relative, in: root) else { return false }
        return checked == normalized.resolvingSymlinksInPath()
    }

    func recordBookVariant(_ files: [URL], for book: AudibleBook.ID, account: String, layout: ArchiveLayout,
                           kind: BookFileKind, external: Bool = false) {
        let paths = files.map(\.standardizedFileURL)
        guard !paths.isEmpty, Set(paths).count == paths.count, paths.allSatisfy(Self.isFile) else { return }
        let key = recordKey(layout, account, book)
        var record = existingRecord(key)
        if (record.bookVariants ?? []).contains(where: { $0.kind == kind && $0.files == paths }) { return }
        let exceptional = external || kind == .linked
        let sizes: [URL: Int]? = exceptional ? Dictionary(uniqueKeysWithValues: paths.compactMap { path in
            Self.fileSize(path).map { (path, $0) }
        }) : nil
        record.bookVariants = (record.bookVariants ?? []) + [
            .init(kind: kind, files: paths, added: .now, isExternal: external ? true : nil, expectedSizes: sizes)
        ]
        save(&record, for: key, written: kind == .linked || external ? [] : paths)
    }

    func linkBookFiles(_ files: [URL], for book: AudibleBook.ID, account: String, layout: ArchiveLayout,
                       matched: [URL]) throws {
        let paths = files.map(\.standardizedFileURL)
        guard !paths.isEmpty, Set(paths).count == paths.count,
              paths.allSatisfy({ Self.isFile($0) && Self.bookFileAudioExtensions.contains($0.pathExtension.lowercased()) }) else {
            throw BookFilesError.unavailable
        }
        guard !bookFileCopies(for: book, account: account, matched: matched).contains(where: {
            Set($0.files.map(\.standardizedFileURL)) == Set(paths)
        }) else { throw BookFilesError.alreadyLinked }
        recordBookVariant(paths, for: book, account: account, layout: layout, kind: .linked)
    }

    private static let bookFileAudioExtensions = PortableArchive.playableAudio.union(["aa", "aax", "aaxc"])

    func replaceBookFiles(_ copy: BookFileCopy, with paths: [URL], book: AudibleBook.ID, account: String,
                          layout: ArchiveLayout, matched: [URL]) throws -> [URL] {
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        guard let current = bookFileCopies(for: book, account: account, matched: matched).first(where: { $0.id == copy.id }),
              current.members.map(\.revision) == copy.members.map(\.revision) else { throw BookFilesError.stale }
        let missing = current.members.filter { !$0.isAvailable }
        guard !missing.isEmpty, paths.count == missing.count else { throw BookFilesError.wrongCount }
        var replacements: [URL: URL] = [:]
        for member in missing {
            let new = paths.count == 1 ? paths.first : paths.first { $0.lastPathComponent == member.url.lastPathComponent }
            guard let new, member.url.pathExtension.caseInsensitiveCompare(new.pathExtension) == .orderedSame,
                  let bytes = Self.fileSize(new), member.expectedBytes == nil || member.expectedBytes == bytes else {
                throw BookFilesError.unavailable
            }
            replacements[member.url] = new.standardizedFileURL
        }
        guard Set(replacements.values).count == missing.count else { throw BookFilesError.wrongCount }
        let updated = copy.files.map { replacements[$0] ?? $0 }
        guard Set(updated).count == updated.count else { throw BookFilesError.wrongCount }
        if !copy.isMatched {
            forgetBookFiles(current, book: book, account: account)
            recordBookVariant(updated, for: book, account: account, layout: layout, kind: copy.kind, external: true)
        }
        return updated
    }

    func removeMissingBookFileEntries(_ copy: BookFileCopy, book: AudibleBook.ID, account: String,
                                      layout: ArchiveLayout, matched: [URL]) throws {
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        guard let current = bookFileCopies(for: book, account: account, matched: matched).first(where: { $0.id == copy.id }),
              !copy.missingFiles.isEmpty, current.missingFiles == copy.missingFiles,
              current.members.map(\.revision) == copy.members.map(\.revision) else { throw BookFilesError.stale }
        let remaining = current.members.filter { !$0.isMissing }
        forgetBookFiles(current, book: book, account: account)
        guard copy.kind.isAudio, !remaining.isEmpty else { return }

        let root = current.archiveRoot ?? layout.root
        let destination = ArchiveLayout(root: root, template: layout.template, filenameStyle: layout.filenameStyle,
                                        filenameLength: layout.filenameLength, naming: layout.naming)
        let key = recordKey(destination, account, book)
        var record = existingRecord(key)
        let sizes = Dictionary(uniqueKeysWithValues: remaining.compactMap { member in
            member.expectedBytes.map { (member.url, $0) }
        })
        let isExternal = current.isExternal || !remaining.allSatisfy { member in
            Self.trashablePath(member.url, in: root)
        }
        let files = remaining.map(\.url)
        record.bookVariants = (record.bookVariants ?? []) + [
            .init(kind: .incomplete, files: files, added: current.added, isExternal: isExternal ? true : nil,
                  expectedSizes: sizes.isEmpty ? nil : sizes)
        ]
        save(&record, for: key, written: [])
    }

    func forgetBookFiles(_ copy: BookFileCopy, book: AudibleBook.ID, account: String) {
        loadRecords()
        for key in records.keys.sorted() {
            guard let parts = Self.recordParts(key), parts.asin == book, parts.account == account,
                  var record = records[key] else { continue }
            if copy.isExternal {
                record.bookVariants?.removeAll { ($0.kind == .linked || $0.isExternal == true) && $0.files == copy.files }
            } else {
                let group = copy.files
                if record.originals.map(\.url) == group { record.originals = [] }
                if record.converted.map({ [$0] }) == group { record.converted = nil }
                record.conversions = record.conversions?.filter { $0.value != group }
                record.history?.removeAll { $0 == group }
                record.bookVariants?.removeAll { $0.kind == copy.kind && $0.files == group }
                if group == record.pdf.map({ [$0] }) { record.pdf = nil }
                if group == record.cover.map({ [$0] }) { record.cover = nil }
                if group == record.annotations.map({ [$0] }) { record.annotations = nil }
                record.covers = record.covers?.filter { !group.contains($0.value) }
                record.chapters = record.chapters?.filter { !group.contains($0.value) }
                let stillReferenced = record.audioGroups.joined() + record.companions.map { $0.1 }
                    + (record.bookVariants ?? []).filter { $0.kind != .linked }.flatMap(\.files)
                for file in group where !stillReferenced.contains(file) {
                    record.fileSizes?.removeValue(forKey: file)
                    record.conversionDates?.removeValue(forKey: file)
                    record.excludedFromTrash?.remove(file)
                }
            }
            save(&record, for: key, written: [])
        }
    }

    func trashBookFiles(_ copy: BookFileCopy, book: AudibleBook.ID, account: String, matched: [URL], warnedLastCopy: Bool) throws {
        guard activeRecords.isEmpty else { throw ArchiveVerificationError.transfersRunning }
        let copies = bookFileCopies(for: book, account: account, matched: matched)
        guard let current = copies.first(where: { $0.id == copy.id }), current.canTrash,
              let root = current.archiveRoot else { throw BookFilesError.unsafe }
        guard current.members.map(\.revision) == copy.members.map(\.revision), !current.hasUnavailableFiles else {
            throw BookFilesError.stale
        }
        if current.isCompleteAudio && copies.filter(\.isCompleteAudio).count == 1 && !warnedLastCopy {
            throw BookFilesError.lastCompleteCopy
        }
        let files = Set(current.files)
        let protectsAnotherCopy = copies.contains { $0.id != current.id && !files.isDisjoint(with: $0.files) }
        let protectsAnotherBook = records.contains { key, record in
            guard let parts = Self.recordParts(key),
                  !["Local file", "Edited books", "Book File Conversion"].contains(parts.account),
                  parts.account != account || parts.asin != book else { return false }
            return !files.isDisjoint(with: record.knownFiles) ||
                (record.bookVariants ?? []).contains { !files.isDisjoint(with: $0.files) }
        }
        guard !protectsAnotherCopy, !protectsAnotherBook else { throw BookFilesError.unsafe }
        for member in current.members {
            guard FileRevision(member.url) == member.revision, Self.trashablePath(member.url, in: root) else {
                throw BookFilesError.stale
            }
            try trashItem(member.url)
        }
        forgetBookFiles(current, book: book, account: account)
    }

    func convertBookFile(_ work: BookFileConversion, account: String, audible: AudibleClient, layout: ArchiveLayout,
                         conversion: ConversionPreferences, requestID: UUID,
                         feedback: @escaping @Sendable (FeedbackMilestone) async -> Void, progress: @escaping Progress) async throws -> ExportReceipt {
        if let error = conversion.configurationError { throw WorkError.noExtras(error) }
        if conversion.outputs.count > 1 {
            var groups: [[URL]] = []
            for output in conversion.outputs {
                let result = try await convertBookFile(work, account: account, audible: audible, layout: layout,
                                                       conversion: output, requestID: requestID, feedback: feedback, progress: progress)
                groups.append(result.converted)
            }
            let files = groups.flatMap { $0 }
            guard let first = files.first else { throw ArchiveError.noAudio }
            return ExportReceipt(url: first, converted: files, addedConverted: files, outputGroups: groups)
        }
        let key = recordKey(layout, "Book File Conversion", requestID.uuidString)
        guard activeRecords.insert(key).inserted else { throw WorkError.alreadyRunning }
        defer { activeRecords.remove(key) }
        var record = existingRecord(key)
        let recipe = try Self.recipeKey(conversion)
        var outputs = record.outputs(for: conversion, key: recipe)
        if outputs.isEmpty {
            let inputs = try await editingInputs(work.inputs, book: work.book, audible: audible, activationBytes: nil)
            await feedback(.preparingConversion)
            outputs = try await convertAudio(inputs, audible: audible, title: ArchiveTitle(work.book), layout: layout,
                                             preferences: conversion, progress: progress)
            record.addConversion(outputs, key: recipe, output: conversion)
            save(&record, for: key, written: outputs)
            await feedback(.converted)
        }
        guard let first = outputs.first else { throw ArchiveError.noAudio }
        recordBookVariant(outputs, for: work.book.id, account: account, layout: layout,
                          kind: work.isExcerpt ? .edited : .converted)
        return ExportReceipt(url: first, converted: outputs, addedConverted: outputs)
    }

    func bookFileOwners(for sources: Set<URL>, account: String, matches: [String: [URL]]) -> [URL: (String, Bool)] {
        loadRecords()
        var candidates: [URL: [String: Bool]] = [:]
        func associate(_ id: String, sets: [[URL]], isExcerpt: Bool = false) {
            for group in sets {
                let excerpt = isExcerpt || group.count > 1
                for url in group.map(\.standardizedFileURL) where sources.contains(url) {
                    let previous = candidates[url, default: [:]][id] ?? true
                    candidates[url, default: [:]][id] = previous && excerpt
                }
            }
        }
        for (key, record) in records {
            guard let parts = Self.recordParts(key), parts.account == account else { continue }
            associate(parts.asin, sets: record.audioGroups)
            for variant in record.bookVariants ?? [] where variant.kind.isAudio
                && (variant.kind == .edited || variant.kind == .linked || variant.kind == .incomplete || variant.isExternal == true) {
                associate(parts.asin, sets: [variant.files], isExcerpt: variant.kind == .edited || variant.kind == .incomplete)
            }
        }
        for (book, urls) in matches { associate(book, sets: [urls]) }
        return candidates.compactMapValues { owners in
            guard owners.count == 1, let owner = owners.first else { return nil }
            return (owner.key, owner.value)
        }
    }
}
