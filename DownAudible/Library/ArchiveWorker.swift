import CryptoKit
import Foundation

actor ArchiveWorker {
    typealias Progress = @Sendable (String, Double?) async -> Void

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

    enum WorkError: LocalizedError {
        case alreadyRunning
        case noExtras(String?)
        case editSourceChanged

        var errorDescription: String? {
            switch self {
            case .alreadyRunning: tr("This audiobook already has a transfer in progress.")
            case .noExtras(let message): message ?? tr("Audible did not list the selected extras for this title.")
            case .editSourceChanged: tr("An audio source has changed or moved. Open Edit Book again to review the current audio.")
            }
        }
    }

    var indexKey = "ArchiveIndex"
    let defaults: UserDefaults
    private let media: MediaTools
    let trashItem: @Sendable (URL) throws -> Void
    var records: [String: Record] = [:]
    var loaded = false
    var activeRecords: Set<String> = []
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
        localCover: Data? = nil,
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
        let savedArtwork = try await getArtwork(
            book, audible: audible, staging: staging, title: title, layout: layout,
            format: extrasFormat, saveFiles: options.downloadCover, embed: localCover == nil && needsConversion && outputs.contains(where: \.embedArtwork),
            record: &record, key: key, issues: &issues, feedback: feedback, progress: progress
        )

        let artwork: URL?
        if needsConversion, let localCover {
            let file = staging.appending(path: "Local Cover.jpg")
            try localCover.write(to: file, options: .withoutOverwriting)
            artwork = file
        } else { artwork = savedArtwork }
        if needsConversion {
            await feedback(.preparingConversion)
            await progress(tr("Preparing conversion"), nil)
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
                await progress(tr("Converting {0}", conversion.label(at: index)), nil)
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
                    issues.append(tr("One {0} file was saved because there were no further chapter boundaries.", output.format.displayName))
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
            await progress(tr("Downloading PDF"), nil)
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
                    issues.append(tr("Couldn’t download the PDF. {0}", reason.localizedDescription))
                }
            } catch {
                try Task.checkCancellation()
                if pdfOnly { throw error }
                let action = error is ArchiveError ? "save" : "download"
                issues.append(tr("Couldn’t {0} the PDF. {1}", action, error.localizedDescription))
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
            let status = format == .aaxcOnly ? tr("Downloading AAXC audio for conversion") : tr("Downloading audio")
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
            await progress(choices.isEmpty ? tr("Downloaded {0} audio", formats.sorted().joined(separator: ", ")) :
                            tr("Auto selected ") + choices.joined(separator: " "), 1)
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

    private func localRecordKey(_ layout: ArchiveLayout, source: URL) -> String {
        // Changing either local output option must not reuse a copy made under the old rules.
        let beside = layout.naming.saveBesideSource
        let destination = beside ? layout.moved(to: source.deletingLastPathComponent()) : layout
        var identifier = source.standardizedFileURL.path
        if beside { identifier = "beside:" + identifier }
        if layout.naming.keepSourceFilename { identifier = "source-name:" + identifier }
        return recordKey(destination, "Local file", identifier)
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
                let key = localRecordKey(layout, source: file.url)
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
        let key = localRecordKey(layout, source: file.url)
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
            title: ArchiveTitle(file), layout: layout, preferences: conversion, localSource: file.url, progress: progress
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
            filenameSuffix: suffix, localSource: work.origin.book == nil ? inputs.first?.url : nil, progress: progress
        )
        guard let first = converted.first else { throw ArchiveError.noAudio }
        record.addConversion(converted, key: recipe, output: conversion)
        save(&record, for: key, written: converted)
        await feedback(.converted)
        return ExportReceipt(url: first, converted: converted, addedConverted: converted)
    }

    func editingInputs(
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
                tr("The MP3 export changed or could not be verified. The AAX files were kept. ")
                    + tr("In Settings > Files, set If a file is already saved to Save another copy, then start a new conversion.")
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
        if changed { issues.append(tr("The MP3 export was saved. An AAX source changed during conversion and was kept.")) }
        if outputChanged { issues.append(tr("The MP3 export changed during cleanup. The remaining AAX files were kept.")) }
        if moveFailed || Task.isCancelled {
            issues.append(tr("The MP3 export was saved. Some AAX files are still in place. Check that their folder allows moving files to Trash, or move them in Finder."))
        }
        return (removed, issues)
    }

    func convertAudio(
        _ inputs: [MediaInput], audible: AudibleClient?, title: ArchiveTitle, layout: ArchiveLayout,
        preferences: ConversionPreferences, metadata: MediaMetadata = .init(), artwork: URL? = nil,
        bookEdit: BookEdit? = nil, filenameSuffix: String = "", localSource: URL? = nil,
        progress: @escaping Progress
    ) async throws -> [URL] {
        let conversionID = UUID()
        defer {
            let reservations = conversionReservations.removeValue(forKey: conversionID) ?? []
            reservedFilenames.subtract(reservations)
        }
        let format = preferences.format.fileExtension
        let converting = tr("Converting to {0}", format.uppercased())
        let refreshActivation: (@Sendable () async throws -> String)?
        if let audible {
            refreshActivation = {
                await progress(tr("Refreshing Audible activation bytes"), nil)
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
            try await self.reserve(outputs, for: title, layout: layout, format: format, suffix: filenameSuffix,
                                   localSource: localSource, id: conversionID)
        } progress: { fraction in
            await progress(converting, fraction)
        }
    }

    private func reserve(
        _ outputs: [ConversionOutput], for title: ArchiveTitle, layout: ArchiveLayout, format: String,
        suffix: String, localSource: URL?, id: UUID
    ) throws -> [URL] {
        let stem = layout.naming.keepSourceFilename ? localSource?.deletingPathExtension().lastPathComponent : nil
        return try outputs.map { output in
            let directory: URL
            if layout.naming.saveBesideSource, let localSource {
                directory = localSource.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
            } else {
                directory = try layout.directory(
                    for: title, format: format, chapterNumber: output.chapterNumber, chapterTitle: output.chapterTitle
                )
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            var ending = suffix
            if stem != nil, let number = output.chapterNumber { ending += " - " + ArchiveLayout.number(number) }
            let url = try availableURL(
                in: directory, title: title, layout: layout, extension: format, suffix: ending, sourceStem: stem,
                chapterNumber: output.chapterNumber, chapterTitle: output.chapterTitle
            )
            let reservation = Self.reservationKey(url)
            reservedFilenames.insert(reservation)
            conversionReservations[id, default: []].append(reservation)
            return url
        }
    }

    static func recipeKey(_ preferences: ConversionPreferences) throws -> String {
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

        await progress(tr("Getting cover"), nil)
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
                issues.append(tr("Couldn’t download the requested cover art. {0}", reason.localizedDescription))
            }
        } catch {
            try Task.checkCancellation()
            if saveFiles || artwork == nil {
                issues.append(error is ArchiveError
                    ? tr("Couldn’t save the requested cover art. {0}", error.localizedDescription)
                    : tr("Couldn’t download the requested cover art. {0}", error.localizedDescription))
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

        await progress(tr("Downloading chapters and notes"), nil)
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
                        issues.append(tr("Couldn’t download the chapter list. {0}", reason.localizedDescription))
                    }
                } catch {
                    try Task.checkCancellation()
                    issues.append(tr("Couldn’t save the chapter list. {0}", error.localizedDescription))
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
                        issues.append(tr("Couldn’t download the notes. {0}", reason.localizedDescription))
                    }
                } catch {
                    try Task.checkCancellation()
                    issues.append(tr("Couldn’t save the notes. {0}", error.localizedDescription))
                }
            }
        } catch {
            try Task.checkCancellation()
            let files = chapters ? (annotations ? tr("the chapter list and notes") : tr("the chapter list")) : tr("the notes")
            issues.append(tr("Couldn’t download {0}. {1}", files, error.localizedDescription))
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
        sourceStem: String? = nil, chapterNumber: Int? = nil, chapterTitle: String? = nil,
        partNumber: Int? = nil, originalFilename: String? = nil
    ) throws -> URL {
        let original = ext == "aax" ? layout.originalAAXFilename(originalFilename) : nil
        let base = sourceStem ?? original.map { String($0.dropLast(4)) } ?? layout.filenameStem(
            for: title, format: ext, chapterNumber: chapterNumber, chapterTitle: chapterTitle, partNumber: partNumber
        )
        let extensionPart = original.map { String($0.suffix(4)) } ?? (ext.isEmpty ? "" : ".\(ext)")
        for number in 0...1_000 {
            let name = try layout.candidateName(base: base, title: title, suffix: suffix, extensionPart: extensionPart,
                                                original: original, number: number)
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

    static func isFile(_ url: URL) -> Bool { fileSize(url) != nil }

    static func fileSize(_ url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size > 0 else { return nil }
        return size
    }

    func recordKey(_ layout: ArchiveLayout, _ account: String, _ identifier: String) -> String {
        let components = [layout.root.standardizedFileURL.path, layout.template, account, identifier]
        return components.map { "\($0.utf8.count):\($0)" }.joined()
    }

    static func recordParts(_ key: String) -> (root: String, account: String, asin: String)? {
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

    func loadRecords() {
        guard !loaded else { return }
        loaded = true
        if let data = defaults.data(forKey: indexKey),
           let stored = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = stored
        }
    }

    func existingRecord(_ key: String) -> Record {
        loadRecords()
        return records[key] ?? Record()
    }

    func save(_ record: inout Record, for key: String, written: [URL]) {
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
            return AudioImport.Choice(files: choice.files, revisions: choice.revisions, reason: tr("Previously saved at another location"),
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
