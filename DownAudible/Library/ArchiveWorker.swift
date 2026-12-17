import CryptoKit
import Foundation

actor ArchiveWorker {
    typealias Progress = @Sendable (String, Double?) async -> Void

    private struct Record: Codable {
        var originals: [StoredAudio] = []
        var converted: URL?
        var conversions: [String: [URL]]?
        var conversionSettings: [String: String]?
        var outputIDs: [String: String]?
        var history: [[URL]]?
        var fileSizes: [URL: Int]?
        var requestID: UUID?
        var aaxCleanup: AAXCleanup?
        var removedOriginals: Set<URL>?
        var cover: URL?
        var covers: [String: URL]?
        var pdf: URL?
        var chapters: [String: URL]?
        var annotations: URL?
        var bookVariants: [BookFileVariant]?
        var conversionDates: [URL: Date]?
        var excludedFromTrash: Set<URL>?

        var archivedAudioGroups: [[URL]] {
            let groups = [originals.map(\.url), converted.map { [$0] } ?? []]
                + (conversions.map { Array($0.values) } ?? []) + (history ?? [])
            return groups.filter { !$0.isEmpty }
        }

        var audioGroups: [[URL]] {
            archivedAudioGroups + (bookVariants ?? []).filter { $0.kind == .converted && $0.isExternal != true }.map(\.files)
        }

        var companions: [(BookFileKind, URL)] {
            let single: [(BookFileKind, URL?)] = [(.cover, cover), (.pdf, pdf), (.annotations, annotations)]
            return single.compactMap { kind, url in url.map { (kind, $0) } }
                + (covers ?? [:]).values.map { (.cover, $0) }
                + (chapters ?? [:]).values.map { (.chapters, $0) }
        }

        var knownFiles: Set<URL> {
            var files = Set(audioGroups.joined())
            if let fileSizes { files.formUnion(fileSizes.keys) }
            files.formUnion(companions.map { $0.1 })
            return files.subtracting(removedOriginals ?? [])
        }

        func contains(_ url: URL) -> Bool {
            guard removedOriginals?.contains(url) != true, let bytes = ArchiveWorker.fileSize(url) else { return false }
            return fileSizes?[url].map { $0 == bytes } ?? true
        }

        func outputs(for preferences: ConversionPreferences, key: String) -> [URL] {
            let urls = conversions?[key] ?? (preferences == ConversionPreferences() ? converted.map { [$0] } ?? [] : [])
            return urls.allSatisfy(contains) ? urls : []
        }

        mutating func addConversion(_ urls: [URL], key: String, output: ConversionPreferences? = nil) {
            if let output, let encoded = try? JSONEncoder().encode(output.outputRecipe) {
                if conversionSettings == nil { conversionSettings = [:] }
                conversionSettings?[key] = String(decoding: encoded, as: UTF8.self)
                if outputIDs == nil { outputIDs = [:] }
                outputIDs?[key] = output.outputID
            }
            let previous = conversions?[key] ?? []
            if !previous.isEmpty, previous != urls { history = (history ?? []) + [previous] }
            if conversions == nil { conversions = [:] }
            conversions?[key] = urls
        }

        mutating func retireBrokenCopies() {
            guard let history else { return }
            var kept: [[URL]] = []
            var broken: Set<URL> = []
            for group in history {
                if group.allSatisfy(contains) {
                    kept.append(group)
                } else {
                    broken.formUnion(group)
                }
            }
            self.history = kept
            let retired = broken.subtracting(audioGroups.joined())
            for url in retired { fileSizes?.removeValue(forKey: url) }
        }

        mutating func markOriginalsRemoved(_ urls: Set<URL>) -> Bool {
            var storedOriginals = Set(originals.map(\.url))
            storedOriginals.formUnion((history ?? []).joined())
            let removed = urls.intersection(storedOriginals)
            guard !removed.isEmpty else { return false }
            // A surviving part is still on disk, but the original multipart group is no longer complete.
            let intentionallyRemoved = (removedOriginals ?? []).union(removed)
            if originals.allSatisfy({ intentionallyRemoved.contains($0.url) }) { originals = [] }
            history?.removeAll { $0.allSatisfy(intentionallyRemoved.contains) }
            let labelled = intentionallyRemoved.intersection(audioGroups.joined())
            removedOriginals = labelled.isEmpty ? nil : labelled
            for url in removed { fileSizes?.removeValue(forKey: url) }
            return true
        }
    }

    private struct AAXCleanup: Codable {
        let recipe: String
        let sources: [AAXOriginal]
        // Older records did not identify the outputs. They cannot authorize a move to Trash.
        let outputs: [AAXOutput]?

        init(recipe: String, sources: [AAXOriginal], converted: [URL]) {
            self.recipe = recipe
            self.sources = sources
            let fingerprints = converted.compactMap(AAXOutput.init)
            outputs = fingerprints.count == converted.count ? fingerprints : nil
        }

        func verifies(_ converted: [URL]) -> Bool {
            guard let outputs, outputs.map(\.url) == converted else { return false }
            return outputs.allSatisfy(\.isCurrent) && outputs.allSatisfy { AAXOutput(url: $0.url) == $0 }
                && outputs.allSatisfy(\.isCurrent)
        }
    }

    private struct AAXOutput: Codable, Equatable {
        let url: URL
        private let digest: Data
        private let revision: FileRevision

        var isCurrent: Bool { FileRevision(url) == revision }

        init?(url: URL) {
            guard ["mp3", "m4a", "m4b"].contains(url.pathExtension.lowercased()), let before = FileRevision(url),
                  let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            var hash = SHA256()
            do {
                while !Task.isCancelled, let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
                    hash.update(data: data)
                }
            } catch {
                return nil
            }
            guard !Task.isCancelled, FileRevision(url) == before else { return nil }
            self.url = url
            digest = Data(hash.finalize())
            revision = before
        }
    }

    private struct AAXOriginal: Codable, Equatable {
        let url: URL
        private let resolvedPath: String
        private let inode: UInt64
        private let device: UInt64
        private let bytes: UInt64
        private let modified: Date

        init?(url: URL) {
            guard url.isFileURL, url.pathExtension.lowercased() == "aax",
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let inode = attributes[.systemFileNumber] as? NSNumber,
                  let device = attributes[.systemNumber] as? NSNumber,
                  let bytes = attributes[.size] as? NSNumber, bytes.uint64Value > 0,
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            self.url = url
            resolvedPath = url.resolvingSymlinksInPath().path
            self.inode = inode.uint64Value
            self.device = device.uint64Value
            self.bytes = bytes.uint64Value
            self.modified = modified
        }

        var isMissing: Bool {
            do {
                return try !url.checkResourceIsReachable()
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                return true
            } catch {
                return false
            }
        }

        func isInArchive(_ root: URL) -> Bool {
            let directory = root.resolvingSymlinksInPath().path
            return resolvedPath.hasPrefix(directory.hasSuffix("/") ? directory : directory + "/")
        }
    }

    private struct Source {
        let audio: StoredAudio
        let credentials: AudibleConversionCredentials?
        let originalURL: URL?
        let originalFilename: String?

        init(
            audio: StoredAudio, credentials: AudibleConversionCredentials? = nil,
            originalURL: URL? = nil, originalFilename: String? = nil
        ) {
            self.audio = audio
            self.credentials = credentials
            self.originalURL = originalURL
            self.originalFilename = originalFilename
        }
    }

    private enum WorkError: LocalizedError {
        case alreadyRunning
        case noExtras(String?)
        case editSourceChanged

        var errorDescription: String? {
            switch self {
            case .alreadyRunning: "This audiobook already has a transfer in progress."
            case .noExtras(let message): message ?? "Audible did not list the selected extras for this title."
            case .editSourceChanged: "An audio source has changed or moved. Open Edit Book again to review the current audio."
            }
        }
    }

    private var indexKey = "ArchiveIndex"
    private let defaults: UserDefaults
    private let media: MediaTools
    private let trashItem: @Sendable (URL) throws -> Void
    private var records: [String: Record] = [:]
    private var loaded = false
    private var activeRecords: Set<String> = []
    private var reservedFilenames: Set<String> = []
    private var conversionReservations: [UUID: [String]] = [:]

    init(
        media: MediaTools,
        defaultsSuite: String? = nil,
        trashItem: @escaping @Sendable (URL) throws -> Void = {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    ) {
        self.media = media
        defaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.trashItem = trashItem
    }

    #if HELP_SCREENSHOTS
    func seedHelpScreenshotAudio(_ files: [String: URL], account: String, layout: ArchiveLayout) {
        loaded = true
        records = Dictionary(uniqueKeysWithValues: files.map { identifier, file in
            (recordKey(layout, account, identifier), Record(converted: file))
        })
    }
    #endif

    enum FeedbackMilestone: Sendable {
        case downloading
        case downloaded
        case preparingConversion
        case converted
    }

    func download(
        _ book: AudibleBook,
        account: String,
        audible: AudibleClient,
        matches: [URL],
        layout: ArchiveLayout,
        options: DownloadOptions,
        existingFiles: ExistingFiles,
        conversion: ConversionPreferences = .init(),
        requestID: UUID? = nil,
        repairAudio: Bool = false,
        restartIncomplete: Bool = false,
        meter: DownloadMeter? = nil,
        didRestart: @escaping @Sendable () async -> Void = {},
        feedback: @escaping @Sendable (FeedbackMilestone) async -> Void = { _ in },
        progress: @escaping Progress
    ) async throws -> ExportReceipt {
        let title = ArchiveTitle(book)
        let key = recordKey(layout, account, book.id)
        let jobKey = IncompleteDownloads.folder(for: book.id, account: account, root: layout.root).path
        guard activeRecords.insert(jobKey).inserted else { throw WorkError.alreadyRunning }
        defer { activeRecords.remove(jobKey) }

        let previous = existingRecord(key)
        let restartsAudio = restartIncomplete && options.downloadAudio
            && IncompleteDownloads.containsAudio(for: book.id, account: account, root: layout.root)
        let sameAttempt = requestID != nil && requestID == previous.requestID
        let reuse = (sameAttempt || (existingFiles == .reuse && !repairAudio)) && !restartsAudio
        var record = reuse || !options.downloadAudio
            ? previous
            : Record(history: previous.archivedAudioGroups, fileSizes: previous.fileSizes, removedOriginals: previous.removedOriginals,
                     bookVariants: (previous.bookVariants ?? []) + previous.companions.map { .init(kind: $0.0, files: [$0.1], added: nil) },
                     conversionDates: previous.conversionDates,
                     excludedFromTrash: previous.excludedFromTrash)
        if repairAudio && !reuse {
            record = previous
            record.history = previous.archivedAudioGroups
            record.originals = []
            record.converted = nil
            record.conversions = nil
        }
        record.requestID = requestID
        if !options.downloadAudio && existingFiles == .saveNewCopy && !sameAttempt {
            if options.downloadCover {
                for name in Self.requestedCoverNames(audible) { record.covers?.removeValue(forKey: name) }
                if audible.options.coverSizes.isEmpty { record.cover = nil }
            }
            if options.downloadPDF { record.pdf = nil }
            if options.downloadChapters { record.chapters?.removeValue(forKey: audible.options.chapterStyle.rawValue) }
            if options.downloadAnnotations { record.annotations = nil }
        }
        if let issue = conversion.configurationError, options.makesConversion { throw WorkError.noExtras(issue) }
        let outputs = conversion.outputs
        let recipes = try outputs.map(Self.recipeKey)
        let recipe = recipes.joined(separator: "+")
        let cleansUpAAX = !repairAudio && outputs.contains(where: \.cleansUpAAX) && options.makesConversion && !options.keepOriginal
        if !sameAttempt || !cleansUpAAX { record.aaxCleanup = nil }
        var groups = options.makesConversion ? zip(outputs, recipes).map { record.outputs(for: $0, key: $1) } : []
        let needsConversion = groups.contains(where: \.isEmpty)
        var addedOriginal: [URL] = []
        var addedConverted: [URL] = []
        var usesAudioStaging = false
        var issues: [String] = []
        let staging = try makeStagingDirectory(in: layout.root)
        defer { try? FileManager.default.removeItem(at: staging) }

        var sources = record.originals.allSatisfy({ record.contains($0.url) })
            ? record.originals.map { Source(audio: $0) } : []
        if sources.isEmpty && (options.savesOriginal || needsConversion) {
            if matches.isEmpty {
                await feedback(.downloading)
                if !book.isDownloadable {
                    switch book.downloadUnavailableReason {
                    case .podcastSeries: throw AudibleError.podcastSeries
                    case .offlineRestricted: throw AudibleError.offlineRestricted
                    case .unpublished: throw AudibleError.notPublished
                    case nil: throw ArchiveError.unavailable
                    }
                }
                usesAudioStaging = true
                sources = try await downloadSources(
                    book, account: account, audible: audible, root: layout.root, restart: restartIncomplete,
                    meter: meter, didRestart: didRestart, progress: progress
                )
                if options.savesOriginal {
                    sources = try saveOriginals(sources, title: title, layout: layout)
                    record.originals = sources.map(\.audio)
                    addedOriginal = record.originals.map(\.url)
                    save(&record, for: key, written: addedOriginal)
                    do {
                        try IncompleteDownloads.clear(for: book.id, account: account, root: layout.root)
                    } catch {
                        issues.append(error.localizedDescription)
                    }
                    usesAudioStaging = false
                }
                await feedback(.downloaded)
            } else {
                guard matches.allSatisfy(Self.isFile) else { throw ArchiveError.missingLocalFiles }
                sources = matches.map { Source(audio: StoredAudio(url: $0, asin: nil)) }
                if options.savesOriginal && existingFiles == .saveNewCopy {
                    sources = try saveOriginals(sources, title: title, layout: layout, copy: true)
                    record.originals = sources.map(\.audio)
                    addedOriginal = record.originals.map(\.url)
                    save(&record, for: key, written: addedOriginal)
                }
            }
        }
        try Task.checkCancellation()

        let sourceURL = sources.first?.audio.url ?? previous.originals.map(\.url).first(where: Self.isFile)
            ?? matches.first(where: Self.isFile)
        let sourceFormat = sourceURL?.pathExtension.lowercased()
        let extrasFormat = if options.makesConversion && !options.savesOriginal {
            conversion.format.fileExtension
        } else {
            sourceFormat ?? "extras"
        }
        let artwork = try await getArtwork(
            book, audible: audible, staging: staging, title: title, layout: layout,
            format: extrasFormat, saveFiles: options.downloadCover, embed: needsConversion && outputs.contains(where: \.embedArtwork),
            record: &record, key: key, issues: &issues, feedback: feedback, progress: progress
        )

        if needsConversion {
            await feedback(.preparingConversion)
            await progress("Preparing conversion", nil)
            let needsChapters = outputs.contains { $0.embedChapters || $0.chapterMode == .separate }
            let chapters = needsChapters ? try await chapterMetadata(for: book, audible: audible) : []
            let metadata = Self.bookMetadata(book, chapters: chapters)
            func convertSources(_ sources: [Source], output: ConversionPreferences) async throws -> [URL] {
                var inputs: [MediaInput] = []
                for source in sources {
                    let audio = StoredAudio(url: source.originalURL ?? source.audio.url, asin: source.audio.asin)
                    let credentials = try await mediaCredentials(
                        for: book, audio: audio, audible: audible, provided: source.credentials
                    )
                    inputs.append(MediaInput(url: source.audio.url, credentials: credentials))
                }
                return try await convertAudio(
                    inputs, audible: audible, title: title, layout: layout, preferences: output,
                    metadata: metadata, artwork: output.embedArtwork ? artwork : nil, progress: progress
                )
            }

            let originalsToTrash: [AAXOriginal] = if cleansUpAAX {
                Self.archivedAAXSources(sources, in: record, root: layout.root)
            } else {
                []
            }
            var inputs = sources
            var fellBack = false
            for index in outputs.indices where groups[index].isEmpty {
                try Task.checkCancellation()
                let output = outputs[index]
                await progress("Converting \(conversion.label(at: index))", nil)
                do {
                    groups[index] = try await convertSources(inputs, output: output)
                } catch {
                    try Task.checkCancellation()
                    guard !fellBack, audible.options.format.allowsFallback, book.isDownloadable,
                          inputs.contains(where: { $0.audio.url.pathExtension.lowercased() == "aax" }),
                          (error as? AudibleError) == .activation || (error as? MediaError) == .activationRequired else {
                        throw error
                    }
                    await feedback(.downloading)
                    usesAudioStaging = true
                    inputs = try await downloadSources(
                        book, account: account, audible: audible, root: layout.root, format: .aaxcOnly,
                        meter: meter, progress: progress
                    )
                    fellBack = true
                    await feedback(.downloaded)
                    await feedback(.preparingConversion)
                    groups[index] = try await convertSources(inputs, output: output)
                }
                let files = groups[index]
                guard !files.isEmpty else { throw ArchiveError.noAudio }
                if output.chapterMode == .separate && files.count == 1 {
                    issues.append("One \(output.format.displayName) file was saved because there were no further chapter boundaries.")
                }
                addedConverted += files
                record.addConversion(files, key: recipes[index], output: output)
                if record.conversionDates == nil { record.conversionDates = [:] }
                for file in files { record.conversionDates?[file] = .now }
                if !fellBack, !originalsToTrash.isEmpty, !groups.contains(where: \.isEmpty) {
                    record.aaxCleanup = AAXCleanup(recipe: recipe, sources: originalsToTrash, converted: groups.flatMap { $0 })
                }
                save(&record, for: key, written: files)
                await feedback(.converted)
            }
            if usesAudioStaging {
                do {
                    try IncompleteDownloads.clear(for: book.id, account: account, root: layout.root)
                } catch {
                    issues.append(error.localizedDescription)
                }
            }
        }

        if options.downloadPDF && book.hasPDF && !(record.pdf.map(record.contains) ?? false) {
            let pdfOnly = !options.downloadAudio && !options.downloadCover && !options.downloadChapters && !options.downloadAnnotations
            await progress("Downloading PDF", nil)
            do {
                let extras = try await audible.downloadExtras(book, to: staging, pdf: true, cover: false)
                if let pdf = extras.pdf {
                    let destination = try saveExtra(pdf, title: title, layout: layout, format: extrasFormat)
                    record.pdf = destination
                    save(&record, for: key, written: [destination])
                    await feedback(.downloaded)
                } else {
                    let reason = extras.failed["PDF"] ?? .extraUnavailable
                    if pdfOnly { throw reason }
                    issues.append("Couldn’t download the PDF. \(reason.localizedDescription)")
                }
            } catch {
                try Task.checkCancellation()
                if pdfOnly { throw error }
                let action = error is ArchiveError ? "save" : "download"
                issues.append("Couldn’t \(action) the PDF. \(error.localizedDescription)")
            }
        }

        try await getJSONExtras(
            book, audible: audible, staging: staging, title: title, layout: layout, format: extrasFormat,
            options: options, record: &record, key: key, issues: &issues, feedback: feedback, progress: progress
        )

        let converted = groups.flatMap { $0 }
        let replacement = converted.isEmpty ? record.originals.map(\.url) : converted
        if repairAudio && !replacement.isEmpty && replacement.allSatisfy(record.contains) {
            // Complete copies and extra files stay indexed. Repair never deletes files from disk.
            record.retireBrokenCopies()
            save(&record, for: key, written: [])
        }
        let cleanup = try finishAAXCleanup(record: &record, key: key, recipe: recipe, converted: converted)
        issues.append(contentsOf: cleanup.issues)
        let originals = options.savesOriginal ? sources.map(\.audio.url) : []
        let note = issues.isEmpty ? nil : issues.joined(separator: " ")
        if !options.downloadAudio {
            guard let output = firstExtra(in: record, options: options, audible: audible) else {
                throw WorkError.noExtras(note)
            }
            return ExportReceipt(url: output, note: note)
        }
        guard let output = converted.first ?? originals.first else { throw ArchiveError.noAudio }
        return ExportReceipt(
            url: output, original: originals, converted: converted,
            addedOriginal: addedOriginal, addedConverted: addedConverted,
            removedAAX: cleanup.removed, note: note, outputGroups: groups
        )
    }

    private func downloadSources(
        _ book: AudibleBook, account: String, audible: AudibleClient, root: URL, restart: Bool = false,
        format: AudibleDownloadFormat? = nil, meter: DownloadMeter?,
        didRestart: @Sendable () async -> Void = {}, progress: @escaping Progress
    ) async throws -> [Source] {
        let permit: UUID? = if let meter {
            try await meter.pacer.begin(meter.settings, job: meter.job, plus: book.isAudiblePlus == true)
        } else {
            nil
        }
        do {
            try Task.checkCancellation()
            let directory = try IncompleteDownloads.audioFolder(for: book.id, account: account, root: root, restart: restart)
            if restart { await didRestart() }
            let status = format == .aaxcOnly ? "Downloading AAXC audio for conversion" : "Downloading audio"
            await progress(status, nil)
            let download = try await audible.download(book, to: directory, format: format) { fraction in
                await progress(status, fraction)
            }
            let bytes = download.parts.reduce(Int64(0)) { total, part in
                total + (part.downloadedBytes ?? Int64(Self.fileSize(part.audio) ?? 0))
            }
            try await meter?.pacer.complete(permit, bytes: bytes)
            let formats = Set(download.parts.map { $0.audio.pathExtension.uppercased() })
            let choices = Set(download.parts.compactMap(\.sourceChoice)).sorted()
            await progress(choices.isEmpty ? "Downloaded \(formats.sorted().joined(separator: ", ")) audio" :
                            "Auto selected " + choices.joined(separator: " "), 1)
            return download.parts.map {
                Source(
                    audio: StoredAudio(url: $0.audio, asin: $0.asin), credentials: $0.credentials,
                    originalFilename: $0.originalFilename
                )
            }
        } catch {
            await meter?.pacer.release(permit)
            throw error
        }
    }

    func convert(
        _ file: LocalAudioFile,
        audible: AudibleClient,
        layout: ArchiveLayout,
        activationBytes: String?,
        existingFiles: ExistingFiles,
        conversion: ConversionPreferences = .init(),
        requestID: UUID? = nil,
        feedback: @escaping @Sendable (FeedbackMilestone) async -> Void = { _ in },
        progress: @escaping Progress
    ) async throws -> ExportReceipt {
        if let error = conversion.configurationError { throw WorkError.noExtras(error) }
        if conversion.outputs.count > 1 {
            let attempt = requestID ?? UUID()
            let original = conversion.outputs.contains(where: \.cleansUpAAX) ? AAXOriginal(url: file.url) : nil
            var groups: [[URL]] = [], added: [URL] = []
            for var output in conversion.outputs {
                try Task.checkCancellation()
                output.moveAAXToTrash = false
                let result = try await convert(file, audible: audible, layout: layout, activationBytes: activationBytes,
                                               existingFiles: existingFiles, conversion: output, requestID: attempt,
                                               feedback: feedback, progress: progress)
                groups.append(result.converted)
                added += result.addedConverted
            }
            let files = groups.flatMap { $0 }
            guard let first = files.first else { throw ArchiveError.noAudio }
            var result = ExportReceipt(url: first, converted: files, addedConverted: added, outputGroups: groups)
            if let original, !added.isEmpty {
                let key = recordKey(layout, "Local file", file.url.standardizedFileURL.path)
                var record = existingRecord(key)
                let recipe = try conversion.outputs.map(Self.recipeKey).joined(separator: "+")
                record.aaxCleanup = AAXCleanup(recipe: recipe, sources: [original], converted: files)
                save(&record, for: key, written: [])
                let cleanup = try finishAAXCleanup(record: &record, key: key, recipe: recipe,
                                                   converted: files, forgetArchivedOriginals: true)
                result.removedAAX = cleanup.removed
                if !cleanup.issues.isEmpty { result.note = cleanup.issues.joined(separator: " ") }
            }
            return result
        }
        let key = recordKey(layout, "Local file", file.url.standardizedFileURL.path)
        guard activeRecords.insert(key).inserted else { throw WorkError.alreadyRunning }
        defer { activeRecords.remove(key) }

        let previous = existingRecord(key)
        let sameAttempt = requestID != nil && requestID == previous.requestID
        var record = existingFiles == .reuse || sameAttempt
            ? previous
            : Record(history: previous.audioGroups, fileSizes: previous.fileSizes, removedOriginals: previous.removedOriginals)
        record.requestID = requestID
        let recipe = try Self.recipeKey(conversion)
        let written = record.outputs(for: conversion, key: recipe)
        if sameAttempt, conversion.cleansUpAAX, record.aaxCleanup?.recipe == recipe, let first = written.first {
            let cleanup = try finishAAXCleanup(
                record: &record, key: key, recipe: recipe, converted: written, forgetArchivedOriginals: true
            )
            return ExportReceipt(
                url: first, converted: written, removedAAX: cleanup.removed,
                note: cleanup.issues.isEmpty ? nil : cleanup.issues.joined(separator: " ")
            )
        }
        let sourceDate = try? file.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let sourceDate, let first = written.first, written.allSatisfy({ output in
            guard let date = try? output.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
                return false
            }
            return date >= sourceDate
        }) {
            return ExportReceipt(url: first, converted: written)
        }

        await feedback(.preparingConversion)
        guard Self.isFile(file.url) else { throw MediaError.sourceMissing }
        let original = conversion.cleansUpAAX ? AAXOriginal(url: file.url) : nil
        let credentials = try await mediaCredentials(
            for: nil, audio: StoredAudio(url: file.url, asin: file.asin), audible: audible, activationBytes: activationBytes
        )
        let converted = try await convertAudio(
            [MediaInput(url: file.url, credentials: credentials)], audible: activationBytes == nil ? audible : nil,
            title: ArchiveTitle(file), layout: layout, preferences: conversion, progress: progress
        )
        guard let first = converted.first else { throw ArchiveError.noAudio }
        record.aaxCleanup = original.map { AAXCleanup(recipe: recipe, sources: [$0], converted: converted) }
        record.addConversion(converted, key: recipe, output: conversion)
        save(&record, for: key, written: converted)
        await feedback(.converted)
        let cleanup = try finishAAXCleanup(
            record: &record, key: key, recipe: recipe, converted: converted, forgetArchivedOriginals: true
        )
        return ExportReceipt(
            url: first, converted: converted, addedConverted: converted, removedAAX: cleanup.removed,
            note: cleanup.issues.isEmpty ? nil : cleanup.issues.joined(separator: " ")
        )
    }

    func prepareBookEdit(
        _ origin: BookEditOrigin, localAudio: [StoredAudio], account: String?, audible: AudibleClient,
        layout: ArchiveLayout, activationBytes: String?
    ) async throws -> PreparedBookEdit? {
        let audio: [StoredAudio]
        if localAudio.isEmpty, let book = origin.book, let account {
            let record = existingRecord(recordKey(layout, account, book.id))
            if !record.originals.isEmpty, record.originals.allSatisfy({ record.contains($0.url) }) {
                audio = record.originals
            } else {
                let completeFiles = record.audioGroups.lazy.filter { $0.count == 1 }.compactMap(\.first)
                    .filter { ["m4b", "m4a", "mp3"].contains($0.pathExtension.lowercased()) && record.contains($0) }
                let converted = completeFiles.first { $0.pathExtension.lowercased() == "m4b" } ?? completeFiles.first
                audio = converted.map { [StoredAudio(url: $0, asin: nil)] } ?? []
            }
        } else {
            audio = localAudio
        }
        guard !audio.isEmpty else { return nil }
        let sources = try audio.map { item in
            guard let revision = FileRevision(item.url) else { throw MediaError.sourceMissing }
            return BookEditSource(audio: item, revision: revision)
        }
        let inputs = try await editingInputs(sources, book: origin.book, audible: audible, activationBytes: activationBytes)
        // A different edition or a separately delivered part can have different chapter offsets.
        let chapters: [MediaChapter] = if localAudio.isEmpty, audio.count == 1,
                                          let book = origin.book, audio[0].asin == book.asin {
            try await chapterMetadata(for: book, audible: audible)
        } else {
            []
        }
        var metadata = Self.bookMetadata(origin.book, chapters: chapters)
        metadata.title = origin.title
        let sections = try await media.bookEditingLayout(
            inputs, metadata: metadata, refreshActivation: Self.editingActivation(audible, override: activationBytes)
        )
        return PreparedBookEdit(sources: sources, audibleChapters: chapters, layout: sections)
    }

    func repairBookEdit(
        _ prepared: PreparedBookEdit, origin: BookEditOrigin, audible: AudibleClient,
        activationBytes: String?, selection: ChapterRepairSelection
    ) async throws -> PreparedBookEdit {
        let inputs = try await editingInputs(
            prepared.sources, book: origin.book, audible: audible, activationBytes: activationBytes
        )
        let sections = try await media.bookEditingLayout(
            inputs, metadata: Self.bookMetadata(origin.book, chapters: []), chapterRepair: selection,
            refreshActivation: Self.editingActivation(audible, override: activationBytes)
        )
        return PreparedBookEdit(sources: prepared.sources, audibleChapters: [], layout: sections, chapterRepair: selection)
    }

    func previewBookSection(
        _ section: BookEditSection, at position: BookPreviewPosition, source: BookEditSource,
        book: AudibleBook?, audible: AudibleClient,
        activationBytes: String?, to destination: URL
    ) async throws {
        let inputs = try await editingInputs([source], book: book, audible: audible, activationBytes: activationBytes)
        try await media.previewBookSection(
            section, at: position, input: inputs[0], to: destination,
            refreshActivation: Self.editingActivation(audible, override: activationBytes)
        )
    }

    func convertEditedBook(
        _ work: BookEditWork, audible: AudibleClient, layout: ArchiveLayout, activationBytes: String?,
        conversion: ConversionPreferences, requestID: UUID,
        feedback: @escaping @Sendable (FeedbackMilestone) async -> Void, progress: @escaping Progress
    ) async throws -> ExportReceipt {
        // A shortened export should never count as a complete Library copy.
        let key = recordKey(layout, "Edited books", requestID.uuidString)
        guard activeRecords.insert(key).inserted else { throw WorkError.alreadyRunning }
        defer { activeRecords.remove(key) }
        var record = existingRecord(key)
        let recipe = try Self.recipeKey(conversion)
        let saved = record.outputs(for: conversion, key: recipe)
        if let first = saved.first { return ExportReceipt(url: first, converted: saved) }

        await feedback(.preparingConversion)
        let inputs = try await editingInputs(work.sources, book: work.origin.book, audible: audible, activationBytes: activationBytes)
        var metadata = Self.bookMetadata(work.origin.book, chapters: work.audibleChapters)
        metadata.title = work.origin.title
        let suffix = if !work.edit.excludedSections.isEmpty { " - Edited" }
            else if work.edit.chapterRepair != nil { " - Chapters Repaired" }
            else { "" }
        let converted = try await convertAudio(
            inputs, audible: activationBytes == nil ? audible : nil, title: work.origin.archiveTitle,
            layout: layout, preferences: conversion, metadata: metadata, bookEdit: work.edit,
            filenameSuffix: suffix, progress: progress
        )
        guard let first = converted.first else { throw ArchiveError.noAudio }
        record.addConversion(converted, key: recipe, output: conversion)
        save(&record, for: key, written: converted)
        await feedback(.converted)
        return ExportReceipt(url: first, converted: converted, addedConverted: converted)
    }

    private func editingInputs(
        _ sources: [BookEditSource], book: AudibleBook?, audible: AudibleClient, activationBytes: String?
    ) async throws -> [MediaInput] {
        var inputs: [MediaInput] = []
        for source in sources {
            try Task.checkCancellation()
            guard FileRevision(source.audio.url) == source.revision else { throw WorkError.editSourceChanged }
            let credentials = try await mediaCredentials(
                for: book, audio: source.audio, audible: audible, activationBytes: activationBytes
            )
            inputs.append(MediaInput(url: source.audio.url, credentials: credentials, expectedRevision: source.revision))
        }
        guard inputs.allSatisfy(\.sourceRevisionMatches) else { throw WorkError.editSourceChanged }
        return inputs
    }

    private static func editingActivation(
        _ audible: AudibleClient, override: String?
    ) -> (@Sendable () async throws -> String)? {
        guard override == nil else { return nil }
        return {
            do {
                return try await audible.activationBytes(refresh: true)
            } catch AudibleError.notSignedIn {
                throw MediaError.activationRequired
            }
        }
    }

    private static func bookMetadata(_ book: AudibleBook?, chapters: [MediaChapter]) -> MediaMetadata {
        guard let book else { return MediaMetadata(chapters: chapters) }
        return MediaMetadata(
            title: book.title, subtitle: book.subtitle, authors: book.authors, narrators: book.narrators,
            description: book.description, publisher: book.publisher, releaseDate: book.releaseDate,
            asin: book.asin, series: book.series, seriesSequence: book.seriesSequence,
            language: book.language, genres: book.genres ?? [], chapters: chapters
        )
    }

    private static func archivedAAXSources(_ sources: [Source], in record: Record, root: URL) -> [AAXOriginal] {
        let archived = Set(record.originals.map(\.url))
        return sources.compactMap { source in
            guard archived.contains(source.audio.url), let original = AAXOriginal(url: source.audio.url),
                  original.isInArchive(root) else { return nil }
            return original
        }
    }

    private func finishAAXCleanup(
        record: inout Record, key: String, recipe: String, converted: [URL], forgetArchivedOriginals: Bool = false
    ) throws -> (removed: Set<URL>, issues: [String]) {
        guard let cleanup = record.aaxCleanup, cleanup.recipe == recipe, !converted.isEmpty else { return ([], []) }
        try Task.checkCancellation()
        guard converted.allSatisfy(record.contains), cleanup.verifies(converted) else {
            try Task.checkCancellation()
            return ([], [
                "The MP3 export changed or could not be verified. The AAX files were kept. "
                    + "In Settings > Files, set If a file is already saved to Save another copy, then start a new conversion."
            ])
        }

        var removed: Set<URL> = []
        var changed = false
        var moveFailed = false
        var outputChanged = false
        for original in cleanup.sources {
            // Leave any remaining files in place if cancellation arrives during a multipart cleanup.
            guard !Task.isCancelled else { break }
            if original.isMissing {
                removed.insert(original.url)
                continue
            }
            guard AAXOriginal(url: original.url) == original else {
                changed = true
                continue
            }
            guard cleanup.outputs?.allSatisfy(\.isCurrent) == true else {
                outputChanged = true
                break
            }
            guard !Task.isCancelled else { break }
            do {
                try trashItem(original.url)
                removed.insert(original.url)
            } catch {
                moveFailed = true
            }
        }

        var changedRecords = record.markOriginalsRemoved(removed)
        if forgetArchivedOriginals && !removed.isEmpty {
            for otherKey in records.keys where otherKey != key {
                guard var other = records[otherKey], other.markOriginalsRemoved(removed) else { continue }
                records[otherKey] = other
                changedRecords = true
            }
        }
        if changedRecords { save(&record, for: key, written: []) }
        var issues: [String] = []
        if changed { issues.append("The MP3 export was saved. An AAX source changed during conversion and was kept.") }
        if outputChanged { issues.append("The MP3 export changed during cleanup. The remaining AAX files were kept.") }
        if moveFailed || Task.isCancelled {
            issues.append("The MP3 export was saved. Some AAX files are still in place. Check that their folder allows moving files to Trash, or move them in Finder.")
        }
        return (removed, issues)
    }

    private func convertAudio(
        _ inputs: [MediaInput], audible: AudibleClient?, title: ArchiveTitle, layout: ArchiveLayout,
        preferences: ConversionPreferences, metadata: MediaMetadata = .init(), artwork: URL? = nil,
        bookEdit: BookEdit? = nil, filenameSuffix: String = "",
        progress: @escaping Progress
    ) async throws -> [URL] {
        let conversionID = UUID()
        defer {
            let reservations = conversionReservations.removeValue(forKey: conversionID) ?? []
            reservedFilenames.subtract(reservations)
        }
        let format = preferences.format.fileExtension
        let converting = "Converting to \(format.uppercased())"
        let refreshActivation: (@Sendable () async throws -> String)?
        if let audible {
            refreshActivation = {
                await progress("Refreshing Audible activation bytes", nil)
                let activation: String
                do {
                    activation = try await audible.activationBytes(refresh: true)
                } catch AudibleError.notSignedIn {
                    throw MediaError.activationRequired
                }
                try Task.checkCancellation()
                await progress(converting, nil)
                return activation
            }
        } else {
            refreshActivation = nil
        }
        return try await media.convert(
            inputs, preferences: preferences, metadata: metadata, artwork: artwork,
            refreshActivation: refreshActivation, bookEdit: bookEdit
        ) { outputs in
            try await self.reserve(outputs, for: title, layout: layout, format: format, suffix: filenameSuffix, id: conversionID)
        } progress: { fraction in
            await progress(converting, fraction)
        }
    }

    private func reserve(
        _ outputs: [ConversionOutput], for title: ArchiveTitle, layout: ArchiveLayout, format: String,
        suffix: String, id: UUID
    ) throws -> [URL] {
        try outputs.map { output in
            let directory = try layout.directory(
                for: title, format: format, chapterNumber: output.chapterNumber, chapterTitle: output.chapterTitle
            )
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = try availableURL(
                in: directory, title: title, layout: layout, extension: format, suffix: suffix,
                chapterNumber: output.chapterNumber, chapterTitle: output.chapterTitle
            )
            let reservation = Self.reservationKey(url)
            reservedFilenames.insert(reservation)
            conversionReservations[id, default: []].append(reservation)
            return url
        }
    }

    private static func recipeKey(_ preferences: ConversionPreferences) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let digest = SHA256.hash(data: try encoder.encode(preferences.outputRecipe))
        return digest.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }

    func verifyArchive(
        books: [AudibleBook], account: String, layout: ArchiveLayout, matches: [String: [URL]],
        progress: @Sendable (Int, Int) async -> Void
    ) async throws -> [ArchiveVerificationIssue] {
        try Task.checkCancellation()
        guard (try? layout.root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isReadableFile(atPath: layout.root.path) else {
            throw ArchiveVerificationError.folderUnavailable
        }
        loadRecords()
        let directory = try MediaTools.workspace()
        defer { try? FileManager.default.removeItem(at: directory) }
        var verifier = try ArchiveAudioVerifier(media: media, directory: directory)
        let root = layout.root.standardizedFileURL.path
        let ids = Set(books.map(\.id))
        let linkedCopies = linkedBookCopies(for: ids, account: account)
        var recordsByBook: [String: [Record]] = [:]
        for (key, record) in records {
            guard let parts = Self.recordParts(key), parts.root == root, parts.account == account,
                  ids.contains(parts.asin) else { continue }
            recordsByBook[parts.asin, default: []].append(record)
        }
        let partials = partialFolders(for: ids, account: account, root: layout.root)
        var issues: [ArchiveVerificationIssue] = []
        await progress(0, books.count)
        for (index, book) in books.enumerated() {
            try Task.checkCancellation()
            let records = recordsByBook[book.id, default: []]
            var groups: [([URL], [URL: Int])] = []
            for record in records {
                let removed = record.removedOriginals ?? []
                for group in record.audioGroups where removed.isDisjoint(with: group) {
                    groups.append((group, record.fileSizes ?? [:]))
                }
            }
            if let matched = matches[book.id], !matched.isEmpty { groups.append((matched, [:])) }
            for copy in linkedCopies[book.id, default: []] { groups.append((copy.files, copy.expectedSizes ?? [:])) }
            var files: Set<URL> = []
            var kind: ArchiveVerificationIssue.Kind = partials[book.id] == nil ? .missing : .incomplete
            var hasCompleteCopy = false
            for (group, sizes) in groups {
                var problems: [ArchiveVerificationIssue.Kind] = []
                for file in group {
                    try Task.checkCancellation()
                    guard let problem = try await verifier.problem(for: file, expectedSize: sizes[file]) else { continue }
                    files.insert(file)
                    problems.append(problem)
                }
                if problems.isEmpty {
                    hasCompleteCopy = true
                    break
                }
                if problems.contains(.unreadable) {
                    kind = .unreadable
                } else if kind == .missing && (problems.count < group.count || problems.contains(.incomplete)) {
                    kind = .incomplete
                }
            }
            if !hasCompleteCopy, book.isDownloadable || !groups.isEmpty || partials[book.id] != nil {
                issues.append(ArchiveVerificationIssue(
                    book: book, kind: kind,
                    files: files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                ))
            }
            await progress(index + 1, books.count)
        }
        try Task.checkCancellation()
        return issues
    }

    func inventory(
        for ids: [String], account: String, layout: ArchiveLayout
    ) -> [String: ArchiveInventoryItem] {
        loadRecords()
        let root = layout.root.standardizedFileURL.path
        let ids = Set(ids)
        var inventory: [String: ArchiveInventoryItem] = [:]
        for (key, record) in records {
            guard let parts = Self.recordParts(key), parts.root == root, parts.account == account,
                  ids.contains(parts.asin) else { continue }
            var item = inventory[parts.asin, default: ArchiveInventoryItem()]
            item.hadAudio = item.hadAudio || !record.audioGroups.isEmpty
            item.hasPDF = item.hasPDF || record.pdf.map(record.contains) == true
            for group in record.audioGroups where group.allSatisfy(record.contains) {
                for path in group where !item.files.contains(path) { item.files.append(path) }
            }
            let originals = record.originals.map(\.url)
            if item.originals.isEmpty, originals.allSatisfy(record.contains) { item.originals = originals }
            item.missingFiles.append(contentsOf: record.knownFiles.filter { !record.contains($0) })
            inventory[parts.asin] = item
        }
        for id in partialFolders(for: ids, account: account, root: layout.root).keys {
            inventory[id, default: ArchiveInventoryItem()].hasPartial = true
        }
        return inventory
    }

    func shelfBook(
        _ book: AudibleBook, account: String, layout: ArchiveLayout, preferred: [URL] = [],
        matches: [URL] = [], output: ConversionPreferences? = nil, includePDF: Bool
    ) -> ShelfBook? {
        loadRecords()
        let currentKey = recordKey(layout, account, book.id)
        let root = layout.root.standardizedFileURL.path
        let related = records.keys.filter { key in
            guard let parts = Self.recordParts(key) else { return false }
            return key != currentKey && parts.root == root && parts.account == account && parts.asin == book.id
        }.sorted()
        let candidates = ([currentKey] + related).compactMap { records[$0] }
        let valid: ([URL]) -> Bool = { urls in
            !urls.isEmpty && urls.allSatisfy { ShelfBook.supports($0) && Self.isFile($0) }
        }
        var selected = candidates.first { record in preferred.contains(where: record.contains) }
        var audio = valid(preferred) ? preferred : []
        if let output, let key = try? Self.recipeKey(output) {
            guard let record = candidates.first(where: { valid($0.outputs(for: output, key: key)) }) else { return nil }
            selected = record
            audio = record.outputs(for: output, key: key)
        } else if !preferred.isEmpty && audio.isEmpty {
            return nil
        }
        if audio.isEmpty {
            for record in candidates {
                let converted = record.conversions?.keys.sorted().compactMap { record.conversions?[$0] } ?? []
                let variants = (record.bookVariants ?? []).filter { $0.kind == .converted }.map(\.files)
                let groups = converted + variants + [record.converted.map { [$0] } ?? [], record.originals.map(\.url)]
                    + (record.history ?? [])
                if let group = groups.first(where: { valid($0) && $0.allSatisfy(record.contains) }) {
                    selected = record
                    audio = group
                    break
                }
            }
        }
        if audio.isEmpty, valid(matches) { audio = matches }
        guard !audio.isEmpty else { return nil }
        let record = selected ?? candidates.first
        let covers = (record?.covers?.values.map { $0 } ?? []) + [record?.cover].compactMap { $0 }
        let cover = covers.filter { record?.contains($0) == true }.max {
            (Self.fileSize($0) ?? 0) < (Self.fileSize($1) ?? 0)
        }
        let pdf = includePDF ? record?.pdf.flatMap { record?.contains($0) == true ? $0 : nil } : nil
        return ShelfBook(asin: book.asin, title: book.title, authors: book.authors, series: book.series,
                         audio: audio, cover: cover, pdf: pdf)
    }

    func partialFolders(for ids: Set<String>, account: String, root: URL) -> [String: URL] {
        let incomplete = IncompleteDownloads.folders(in: root)
        guard !incomplete.isEmpty else { return [:] }
        var folders: [String: URL] = [:]
        for id in ids {
            let folder = IncompleteDownloads.folder(for: id, account: account, root: root)
            if incomplete.contains(folder.lastPathComponent), IncompleteDownloads.containsAudio(in: folder) {
                folders[id] = folder
            }
        }
        return folders
    }

    func validMatches(_ matches: [String: [URL]]) -> [String: [URL]] {
        matches.filter { !$0.value.isEmpty && $0.value.allSatisfy(Self.isFile) }
    }

    private func getArtwork(
        _ book: AudibleBook, audible: AudibleClient, staging: URL, title: ArchiveTitle,
        layout: ArchiveLayout, format: String, saveFiles: Bool, embed: Bool,
        record: inout Record, key: String, issues: inout [String],
        feedback: @Sendable (FeedbackMilestone) async -> Void, progress: Progress
    ) async throws -> URL? {
        guard saveFiles || embed else { return nil }
        var saved = record.covers?.filter { record.contains($0.value) } ?? [:]
        if saved["cover"] == nil, let old = record.cover, record.contains(old) { saved["cover"] = old }
        let largestFirst = saved.keys.sorted {
            Self.coverSize($0) > Self.coverSize($1)
        }
        let savedArtwork = largestFirst.compactMap { saved[$0] }.first
        let requested = Self.requestedCoverNames(audible)
        let missingCoverFiles = saveFiles && requested.contains { saved[$0] == nil }
        guard missingCoverFiles || (embed && savedArtwork == nil) else { return savedArtwork }

        await progress("Getting cover", nil)
        var artwork = savedArtwork
        do {
            let extras = try await audible.downloadExtras(book, to: staging, pdf: false, cover: true)
            artwork = extras.cover ?? artwork
            if saveFiles {
                for source in extras.covers {
                    try Task.checkCancellation()
                    let name = source.deletingPathExtension().lastPathComponent
                    guard saved[name] == nil else { continue }
                    let size = Self.coverSize(name)
                    let suffix = size > 0 ? " - Cover \(size)" : ""
                    let destination = try saveExtra(source, title: title, layout: layout, format: format, suffix: suffix)
                    saved[name] = destination
                    record.covers = saved
                    save(&record, for: key, written: [destination])
                    await feedback(.downloaded)
                    if artwork == source { artwork = destination }
                }
            }
            if let reason = extras.failed["cover"], saveFiles || artwork == nil {
                issues.append("Couldn’t download the requested cover art. \(reason.localizedDescription)")
            }
        } catch {
            try Task.checkCancellation()
            if saveFiles || artwork == nil {
                let action = error is ArchiveError ? "save" : "download"
                issues.append("Couldn’t \(action) the requested cover art. \(error.localizedDescription)")
            }
        }
        return artwork
    }

    private func firstExtra(in record: Record, options: DownloadOptions, audible: AudibleClient) -> URL? {
        var candidates: [URL?] = []
        if options.downloadPDF { candidates.append(record.pdf) }
        if options.downloadCover {
            let names = Self.requestedCoverNames(audible).sorted { Self.coverSize($0) > Self.coverSize($1) }
            candidates += names.map { name in
                record.covers?[name] ?? (name == "cover" ? record.cover : nil)
            }
        }
        if options.downloadChapters { candidates.append(record.chapters?[audible.options.chapterStyle.rawValue]) }
        if options.downloadAnnotations { candidates.append(record.annotations) }
        return candidates.compactMap { $0 }.first(where: record.contains)
    }

    private static func requestedCoverNames(_ audible: AudibleClient) -> [String] {
        audible.options.coverSizes.isEmpty ? ["cover"] : audible.options.coverSizes.map { "cover-\($0)" }
    }

    private static func coverSize(_ fileName: String) -> Int {
        guard fileName.hasPrefix("cover-") else { return 0 }
        return Int(fileName.dropFirst("cover-".count)) ?? 0
    }

    private func getJSONExtras(
        _ book: AudibleBook, audible: AudibleClient, staging: URL, title: ArchiveTitle,
        layout: ArchiveLayout, format: String, options: DownloadOptions,
        record: inout Record, key: String, issues: inout [String],
        feedback: @Sendable (FeedbackMilestone) async -> Void, progress: Progress
    ) async throws {
        let chapterStyle = audible.options.chapterStyle.rawValue
        let chapters = options.downloadChapters && !(record.chapters?[chapterStyle].map(record.contains) ?? false)
        let annotations = options.downloadAnnotations && !(record.annotations.map(record.contains) ?? false)
        guard chapters || annotations else { return }

        await progress("Downloading chapters and notes", nil)
        do {
            let extras = try await audible.downloadJSONExtras(book, to: staging, chapters: chapters, annotations: annotations)
            if chapters {
                do {
                    if let source = extras.chapters {
                        let destination = try saveExtra(
                            source, title: title, layout: layout, format: format, suffix: " - Chapters"
                        )
                        var saved = record.chapters ?? [:]
                        saved[chapterStyle] = destination
                        record.chapters = saved
                        save(&record, for: key, written: [destination])
                        await feedback(.downloaded)
                    } else if let reason = extras.failed["chapters"] {
                        issues.append("Couldn’t download the chapter list. \(reason.localizedDescription)")
                    }
                } catch {
                    try Task.checkCancellation()
                    issues.append("Couldn’t save the chapter list. \(error.localizedDescription)")
                }
            }
            if annotations {
                do {
                    if let source = extras.annotations {
                        let destination = try saveExtra(
                            source, title: title, layout: layout, format: format, suffix: " - Notes"
                        )
                        record.annotations = destination
                        save(&record, for: key, written: [destination])
                        await feedback(.downloaded)
                    } else if let reason = extras.failed["annotations"] {
                        issues.append("Couldn’t download the notes. \(reason.localizedDescription)")
                    }
                } catch {
                    try Task.checkCancellation()
                    issues.append("Couldn’t save the notes. \(error.localizedDescription)")
                }
            }
        } catch {
            try Task.checkCancellation()
            let files = chapters ? (annotations ? "the chapter list and notes" : "the chapter list") : "the notes"
            issues.append("Couldn’t download \(files). \(error.localizedDescription)")
        }
    }

    private func chapterMetadata(for book: AudibleBook, audible: AudibleClient) async throws -> [MediaChapter] {
        do {
            return try await audible.chapters(for: book).map {
                MediaChapter(
                    startMilliseconds: $0.startMilliseconds,
                    durationMilliseconds: $0.durationMilliseconds,
                    title: $0.title
                )
            }
        } catch {
            try Task.checkCancellation()
            return []
        }
    }

    private func mediaCredentials(
        for book: AudibleBook?,
        audio: StoredAudio,
        audible: AudibleClient,
        provided: AudibleConversionCredentials? = nil,
        activationBytes: String? = nil
    ) async throws -> MediaCredentials {
        let format = audio.url.pathExtension.lowercased()
        if format == "aax", let activationBytes {
            return MediaCredentials(activationBytes: activationBytes)
        }
        guard format == "aax" || format == "aaxc" else { return .init() }
        let credentials: AudibleConversionCredentials?
        if let provided, provided.activationBytes != nil || provided.contentKey != nil {
            credentials = provided
        } else {
            do {
                credentials = try await audible.conversionCredentials(for: book, audio: audio.url, partASIN: audio.asin)
            } catch {
                try Task.checkCancellation()
                if format == "aaxc" { throw error }
                credentials = nil
            }
        }
        return MediaCredentials(
            activationBytes: credentials?.activationBytes,
            audibleKey: credentials?.contentKey,
            audibleIV: credentials?.contentIV
        )
    }

    private func saveOriginals(
        _ sources: [Source],
        title: ArchiveTitle,
        layout: ArchiveLayout,
        copy: Bool = false
    ) throws -> [Source] {
        var saved: [Source] = []
        do {
            for (offset, source) in sources.enumerated() {
                try Task.checkCancellation()
                let part = sources.count > 1 ? offset + 1 : nil
                let format = source.audio.url.pathExtension.lowercased()
                let directory = try layout.directory(for: title, format: format, partNumber: part)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let destination = try availableURL(
                    in: directory, title: title, layout: layout, extension: format, partNumber: part,
                    originalFilename: source.originalFilename
                )
                if copy {
                    do {
                        try FileManager.default.copyItem(at: source.audio.url, to: destination)
                    } catch CocoaError.fileReadNoPermission {
                        throw ArchiveError.matchedFileUnreadable
                    } catch CocoaError.fileReadNoSuchFile {
                        throw ArchiveError.missingLocalFiles
                    }
                } else {
                    try FileManager.default.moveItem(at: source.audio.url, to: destination)
                }
                saved.append(Source(
                    audio: StoredAudio(url: destination, asin: source.audio.asin),
                    credentials: source.credentials, originalURL: copy ? source.audio.url : nil
                ))
            }
        } catch {
            for (original, written) in zip(sources, saved) {
                if copy {
                    try? FileManager.default.removeItem(at: written.audio.url)
                } else {
                    try? FileManager.default.moveItem(at: written.audio.url, to: original.audio.url)
                }
            }
            throw ArchiveError.storageFailure(error, otherwise: .cannotSaveOutput)
        }
        return saved
    }

    private func saveExtra(
        _ source: URL,
        title: ArchiveTitle,
        layout: ArchiveLayout,
        format: String,
        suffix: String = ""
    ) throws -> URL {
        try Task.checkCancellation()
        let directory = try makeOutputDirectory(layout, title, format: format)
        let destination = try availableURL(
            in: directory, title: title, layout: layout, extension: source.pathExtension, suffix: suffix
        )
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            throw ArchiveError.storageFailure(error, otherwise: .cannotSaveOutput)
        }
        return destination
    }

    private func makeOutputDirectory(_ layout: ArchiveLayout, _ title: ArchiveTitle, format: String) throws -> URL {
        let directory = try layout.directory(for: title, format: format)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ArchiveError.storageFailure(error, otherwise: .cannotSaveOutput)
        }
        return directory
    }

    private func makeStagingDirectory(in root: URL) throws -> URL {
        let url = root.appending(component: ".downaudible-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw ArchiveError.storageFailure(error, otherwise: .stagingUnavailable)
        }
        return url
    }

    private func availableURL(
        in directory: URL, title: ArchiveTitle, layout: ArchiveLayout, extension ext: String, suffix: String = "",
        chapterNumber: Int? = nil, chapterTitle: String? = nil, partNumber: Int? = nil, originalFilename: String? = nil
    ) throws -> URL {
        let original = ext == "aax" ? layout.originalAAXFilename(originalFilename) : nil
        let base = original.map { String($0.dropLast(4)) } ?? layout.filenameStem(
            for: title, format: ext, chapterNumber: chapterNumber, chapterTitle: chapterTitle, partNumber: partNumber
        )
        let extensionPart = original.map { String($0.suffix(4)) } ?? (ext.isEmpty ? "" : ".\(ext)")
        let asin = ArchiveLayout.filename(title.asin, maxBytes: 12)
        let maxLength = min(layout.filenameLength, 255)
        for number in 0...1_000 {
            var collision = switch number {
            case 0: ""
            case 1: " (\(asin))"
            default: " (\(asin)) \(number)"
            }
            if number > 0 && (title.asin == ArchiveTitle.unknownASIN ||
                              maxLength - (suffix + collision + extensionPart).utf8.count < 7) {
                collision = " (\(number + 1))"
            }
            let tail = suffix + collision + extensionPart
            let budget = maxLength - tail.utf8.count
            guard budget >= "Unknown".utf8.count else { throw ArchiveError.filenameExhausted }
            let name = (number == 0 ? original : nil) ?? (ArchiveLayout.filename(base, maxBytes: budget) + tail)
            let path = directory.appending(component: name)
            let info = try? path.resourceValues(forKeys: [.isSymbolicLinkKey])
            if !reservedFilenames.contains(Self.reservationKey(path)),
               !FileManager.default.fileExists(atPath: path.path), info?.isSymbolicLink != true {
                return path
            }
        }
        throw ArchiveError.filenameExhausted
    }

    private static func reservationKey(_ url: URL) -> String {
        url.standardizedFileURL.path.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func isFile(_ url: URL) -> Bool { fileSize(url) != nil }

    private static func fileSize(_ url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size > 0 else { return nil }
        return size
    }

    private func recordKey(_ layout: ArchiveLayout, _ account: String, _ identifier: String) -> String {
        let components = [layout.root.standardizedFileURL.path, layout.template, account, identifier]
        return components.map { "\($0.utf8.count):\($0)" }.joined()
    }

    private static func recordParts(_ key: String) -> (root: String, account: String, asin: String)? {
        var bytes = key.utf8[...]
        var parts: [String] = []
        for _ in 0..<4 {
            guard let separator = bytes.firstIndex(of: 58),
                  let length = Int(String(decoding: bytes[..<separator], as: UTF8.self)),
                  length >= 0 else { return nil }
            bytes = bytes[bytes.index(after: separator)...]
            guard let end = bytes.index(bytes.startIndex, offsetBy: length, limitedBy: bytes.endIndex) else { return nil }
            parts.append(String(decoding: bytes[..<end], as: UTF8.self))
            bytes = bytes[end...]
        }
        return (parts[0], parts[2], parts[3])
    }

    private func loadRecords() {
        guard !loaded else { return }
        loaded = true
        if let data = defaults.data(forKey: indexKey),
           let stored = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = stored
        }
    }

    private func existingRecord(_ key: String) -> Record {
        loadRecords()
        return records[key] ?? Record()
    }

    private func save(_ record: inout Record, for key: String, written: [URL]) {
        if let intentionallyRemoved = record.removedOriginals {
            let stillRemoved = intentionallyRemoved.intersection(record.audioGroups.joined()).subtracting(written)
            record.removedOriginals = stillRemoved.isEmpty ? nil : stillRemoved
        }
        var sizes = record.fileSizes ?? [:]
        for url in written { sizes[url] = Self.fileSize(url) }
        for url in record.knownFiles where sizes[url] == nil { sizes[url] = Self.fileSize(url) }
        record.fileSizes = sizes
        records[key] = record
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: indexKey)
        }
    }
}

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

    private func linkedBookCopies(for ids: Set<String>, account: String) -> [String: [BookFileVariant]] {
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

extension ArchiveWorker {
    func trackedFiles() -> Set<URL> {
        loadRecords()
        return Set(records.values.flatMap { record in
            Array(record.knownFiles) + (record.bookVariants ?? []).flatMap(\.files)
        })
    }

    /// Only suggest a move when the complete, ordered copy disappeared and its file identities still agree.
    private func missingCopies(account: String, books: Set<String>) -> [[FileRevision]: Set<String>] {
        let cacheKey = "\(indexKey).FileIdentities.\(account)"
        let previous = defaults.data(forKey: cacheKey).flatMap {
            try? JSONDecoder().decode([URL: FileRevision].self, from: $0)
        } ?? [:]
        var current: [URL: FileRevision] = [:]
        var missing: [[FileRevision]: Set<String>] = [:]
        for (key, record) in records {
            guard let parts = Self.recordParts(key), parts.account == account, books.contains(parts.asin) else { continue }
            let linked = (record.bookVariants ?? []).filter { $0.kind == .linked }.map(\.files)
            for files in record.audioGroups + linked where !files.isEmpty {
                let revisions = files.map(FileRevision.init)
                for (url, revision) in zip(files, revisions) { current[url] = revision ?? previous[url] }
                if revisions.allSatisfy({ $0 == nil }) {
                    let prior = files.compactMap { previous[$0] }
                    if prior.count == files.count { missing[prior, default: []].insert(parts.asin) }
                }
            }
        }
        if current != previous, let data = try? JSONEncoder().encode(current) { defaults.set(data, forKey: cacheKey) }
        return missing
    }

    func discover(in folder: URL, account: String, books: [AudibleBook], existing: Set<String>, excluded: Set<URL>,
                  dismissed: [URL: FileRevision], automatic: Bool) async throws -> [AudioImport.Choice] {
        let known = trackedFiles().union(excluded)
        let missing = missingCopies(account: account, books: Set(books.map(\.id)))
        let paths = try MediaTools.audioFiles(at: folder).filter { !known.contains($0) }
        let changed = paths.filter { dismissed[$0] != FileRevision($0) }
        guard !changed.isEmpty else { return [] }
        let parents = Set(changed.map { $0.deletingLastPathComponent() })
        let candidates = paths.filter { parents.contains($0.deletingLastPathComponent()) }
        let before = candidates.map(FileRevision.init)
        if automatic { try await Task.sleep(for: .seconds(2)) }
        let files = try await media.scan(files: candidates)
        guard candidates.map(FileRevision.init) == before else { return [] }
        let stillUnknown = trackedFiles().union(excluded)
        let choices = try AudioImport.matches(files.filter { !stillUnknown.contains($0.url) }, books: books, existing: existing)
        return choices.map { choice in
            guard !choice.incomplete, let ids = missing[choice.revisions], ids.count == 1, let id = ids.first,
                  choice.files.allSatisfy({ $0.asin == nil || $0.asin?.uppercased() == id.uppercased() }) else { return choice }
            return AudioImport.Choice(files: choice.files, revisions: choice.revisions, reason: "Previously saved at another location",
                                      incomplete: false, asin: id, selected: false)
        }
    }

    func importAudio(_ choice: AudioImport.Choice, book: AudibleBook, account: String,
                     layout: ArchiveLayout, action: AudioImport.Action) throws -> [VerifiedCopy] {
        guard activeRecords.isEmpty, !choice.incomplete, choice.files.map({ FileRevision($0.url) }) == choice.revisions else {
            throw BookFilesError.stale
        }
        let title = ArchiveTitle(book)
        var copies: [VerifiedCopy] = []
        var paths: [URL] = []
        for (i, file) in choice.files.enumerated() {
            try Task.checkCancellation()
            if action == .link {
                paths.append(file.url)
                continue
            }
            let directory = try layout.directory(for: title, format: file.format)
            let multi = choice.files.count > 1
            let chapter = multi && PortableArchive.playableAudio.contains(file.format)
            let target = try availableURL(in: directory, title: title, layout: layout, extension: file.format,
                chapterNumber: chapter ? i + 1 : nil, chapterTitle: chapter ? file.title : nil,
                partNumber: multi && !chapter ? i + 1 : nil, originalFilename: file.url.lastPathComponent)
            if file.url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL {
                paths.append(file.url)
            } else {
                copies.append(try VerifiedCopy.stage(file.url, to: target, root: layout.root, revision: choice.revisions[i]))
                paths.append(target)
            }
        }
        if action == .link {
            recordBookVariant(paths, for: book.id, account: account, layout: layout, kind: .linked)
        } else {
            let key = recordKey(layout, account, book.id)
            var record = existingRecord(key)
            if record.originals.isEmpty && ["aa", "aax", "aaxc"].contains(choice.files[0].format) {
                record.originals = paths.map { StoredAudio(url: $0, asin: book.asin) }
            } else {
                record.history = (record.history ?? []) + [paths]
            }
            let unmanaged = Set(paths).subtracting(copies.map(\.target))
            record.excludedFromTrash = (record.excludedFromTrash ?? []).union(unmanaged)
            save(&record, for: key, written: paths)
        }
        guard let saved = defaults.data(forKey: indexKey),
              let indexed = try JSONDecoder().decode([String: Record].self, from: saved)[recordKey(layout, account, book.id)],
              copies.allSatisfy({ indexed.contains($0.target) && indexed.knownFiles.contains($0.target) }) else {
            throw ArchiveError.cannotSaveOutput
        }
        return copies
    }
}

extension ArchiveWorker {
    func retire(_ copies: [VerifiedCopy]) throws {
        for copy in copies { try copy.retire() }
    }
}

extension ArchiveWorker {
    func libraryGroups(in root: URL, account: String) -> [LiveLibrary.Group] {
        loadRecords()
        var result: [LiveLibrary.Group] = []
        var seen = Set<String>()
        for (key, record) in records.sorted(by: { $0.key < $1.key }) {
            guard let parts = Self.recordParts(key), parts.root == root.path, parts.account == account else { continue }
            func add(_ kind: BookFileKind, _ files: [URL], managed: Bool = true, recipe: String? = nil) {
                let paths = files.compactMap { PortableArchive.relativePath(of: $0, in: root) }
                guard paths.count == files.count, !files.isEmpty else { return }
                let identity = ([parts.asin, kind.rawValue] + paths).joined(separator: "\u{0}")
                guard seen.insert(identity).inserted else { return }
                let id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
                let sizes = files.map { record.fileSizes?[$0] ?? Self.fileSize($0) ?? 0 }
                let owned = managed && kind != .linked && files.allSatisfy { record.excludedFromTrash?.contains($0) != true }
                result.append(.init(id: id, asin: parts.asin, kind: kind, paths: paths, sizes: sizes, managed: owned,
                                    complete: kind != .incomplete && kind != .edited, recipe: recipe,
                                    outputID: recipe.flatMap { record.outputIDs?[$0] },
                                    settings: recipe.flatMap { record.conversionSettings?[$0] }))
            }
            add(.original, record.originals.map(\.url))
            for (recipe, files) in (record.conversions ?? [:]).sorted(by: { $0.key < $1.key }) {
                add(.converted, files, recipe: recipe)
            }
            if let converted = record.converted { add(.converted, [converted]) }
            for files in record.history ?? [] { add(.converted, files) }
            for variant in record.bookVariants ?? [] { add(variant.kind, variant.files, managed: variant.isExternal != true) }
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
            switch kind {
            case .original where record.originals.isEmpty:
                record.originals = files.map { StoredAudio(url: $0, asin: group.asin) }
            case .original, .converted:
                if let recipe = group.recipe {
                    record.addConversion(files, key: recipe)
                    if record.outputIDs == nil { record.outputIDs = [:] }
                    if record.conversionSettings == nil { record.conversionSettings = [:] }
                    record.outputIDs?[recipe] = group.outputID
                    record.conversionSettings?[recipe] = group.settings
                }
                else { record.history = (record.history ?? []) + [files] }
            case .pdf: record.pdf = files.first
            case .annotations: record.annotations = files.first
            case .cover:
                if record.cover == nil { record.cover = files.first }
                else { var covers = record.covers ?? [:]; covers[group.id] = files.first; record.covers = covers }
            case .chapters:
                var chapters = record.chapters ?? [:]
                chapters[group.id] = files.first
                record.chapters = chapters
            case .linked, .incomplete, .edited:
                links[group.asin, default: []].append(.init(kind: kind, files: files, added: nil,
                                                             isExternal: !group.managed, expectedSizes: sizes))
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
        else { throw LiveLibrary.Failure("Choose folders that aren’t inside each other.") }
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
                    throw LiveLibrary.Failure("A file is missing, linked, changed or already exists at the destination. Check \(path).")
                }
                entries[path] = revision
            }
        }
        let capacity = try new.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = capacity.volumeAvailableCapacityForImportantUsage,
           entries.values.reduce(UInt64(0), { $0 + $1.size }) > free { throw LiveLibrary.Failure("There isn’t enough space.") }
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
