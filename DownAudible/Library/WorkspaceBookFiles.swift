import Foundation

extension WorkspaceModel {
    func manageBookFiles(_ book: AudibleBook) {
        guard let account = activeAccount else { return }
        bookFilesRequest = BookFilesRequest(book: book, account: account)
    }

    func bookFileCopies(_ request: BookFilesRequest) async -> [BookFileCopy] {
        #if HELP_SCREENSHOTS
        if let helpScreenshotBookFileCopies { return helpScreenshotBookFileCopies }
        #endif
        return await archive.bookFileCopies(for: request.book.id, account: archiveID(for: request.account),
                                            matched: localAudio(for: request.book))
    }

    func canManageBookFiles(_ request: BookFilesRequest) -> Bool {
        activeAccountID == request.account.id && !isTransferring && !isFinishingForQuit && !readOnlyLibrary && !changingLibrary && !maintenanceBusy
    }

    func linkBookFileCopy(_ paths: [URL], request: BookFilesRequest) async throws {
        guard canManageBookFiles(request) else { throw ArchiveVerificationError.archiveChanged }
        try await archive.linkBookFiles(paths, for: request.book.id, account: archiveID(for: request.account),
                                       layout: layout, matched: localAudio(for: request.book))
        await recheckFiles()
    }

    func locateBookFileCopy(_ copy: BookFileCopy, paths: [URL], request: BookFilesRequest) async throws {
        guard canManageBookFiles(request) else { throw ArchiveVerificationError.archiveChanged }
        let updated = try await archive.replaceBookFiles(copy, with: paths, book: request.book.id,
                                                         account: archiveID(for: request.account), layout: layout,
                                                         matched: localAudio(for: request.book))
        if copy.isMatched, activeAccountID == request.account.id {
            localMatches.manual[request.book.id] = updated
            localMatches.excluded.remove(request.book.id)
            persistMatches()
        }
        await recheckFiles()
    }

    func unlinkBookFileCopy(_ copy: BookFileCopy, request: BookFilesRequest) async throws {
        guard copy.isExternal, canManageBookFiles(request) else { throw ArchiveVerificationError.archiveChanged }
        if copy.isMatched {
            guard localAudio(for: request.book) == copy.files else { throw BookFilesError.stale }
            removeMatch(request.book)
        } else {
            await archive.forgetBookFiles(copy, book: request.book.id, account: archiveID(for: request.account))
        }
        await recheckFiles()
    }

    func removeMissingBookFileEntries(_ copy: BookFileCopy, request: BookFilesRequest) async throws {
        guard canManageBookFiles(request) else { throw ArchiveVerificationError.archiveChanged }
        try await archive.removeMissingBookFileEntries(copy, book: request.book.id, account: archiveID(for: request.account),
                                                       layout: layout, matched: localAudio(for: request.book))
        if copy.isMatched, activeAccountID == request.account.id { removeMatch(request.book) }
        await recheckFiles()
    }

    func trashBookFileCopy(_ copy: BookFileCopy, request: BookFilesRequest, warnedLastCopy: Bool) async throws {
        guard canManageBookFiles(request) else { throw ArchiveVerificationError.archiveChanged }
        do {
            try await archive.trashBookFiles(copy, book: request.book.id, account: archiveID(for: request.account),
                                            matched: localAudio(for: request.book), warnedLastCopy: warnedLastCopy)
        } catch {
            await recheckFiles()
            throw error
        }
        await recheckFiles()
    }

    func bookFileEditorRequest(_ copy: BookFileCopy, request: BookFilesRequest) -> BookEditRequest? {
        guard canOpenBookEditor, canManageBookFiles(request), copy.kind.isAudio, copy.isComplete else { return nil }
        return BookEditRequest(origin: .library(request.book), localAudio: copy.members.map(\.audio),
                               account: request.account, apiOptions: apiOptions, destination: layout)
    }

    func queueBookFileConversion(_ copy: BookFileCopy, request: BookFilesRequest, format: ConversionFormat,
                                 chapters: ConversionChapterMode, useConfigured: Bool = false) throws {
        guard canManageBookFiles(request), didRestoreTransfers, copy.kind.isAudio, copy.isComplete else {
            throw BookFilesError.unavailable
        }
        guard layout.isValid else { throw ArchiveError.invalidTemplate }
        let inputs = try copy.members.map { member -> BookEditSource in
            guard let revision = FileRevision(member.url), revision == member.revision else { throw BookFilesError.stale }
            return BookEditSource(audio: member.audio, revision: revision)
        }
        var settings = useConfigured ? conversionPreferences : conversionPreferences.outputs[0]
        settings.format = format
        settings.chapterMode = chapters
        settings.moveAAXToTrash = false
        if settings.hasIncompatibleBitrate { settings.bitrate = .automatic }
        let work = BookFileConversion(book: request.book, inputs: inputs, isExcerpt: copy.kind == .edited)
        let batch = TransferBatch(work: [.bookFileConversion(work)], account: request.account, apiOptions: apiOptions,
                                  layout: layout, options: DownloadOptions(), conversion: settings,
                                  appleBooks: appleBooksDestination, preferences: transferPreferences, jobLimit: 1)
        run(batch)
    }

    func bookFileDevicePlan(_ book: AudibleBook, copy: BookFileCopy, destination: URL) async throws -> PortableArchivePlan {
        guard !isTransferring else { throw ArchiveVerificationError.transfersRunning }
        return try await archive.bookFileDevicePlan(book: book, copy: copy, destination: PortableArchive.normalizedRoot(destination))
    }

    func bookFileRepairPlan(_ copy: BookFileCopy, backup: URL) async throws -> PortableArchivePlan {
        guard !isTransferring else { throw ArchiveVerificationError.transfersRunning }
        return try await archive.bookFileRepairPlan(copy: copy, from: PortableArchive.normalizedRoot(backup))
    }
}
