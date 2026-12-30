import AppKit

extension WorkspaceModel {
    func archiveCurrentTransfers() {
        guard let lastBatch, !transfers.isEmpty else { return }
        let entry = TransferHistoryBatch(date: lastBatch.startedAt ?? .now, batch: lastBatch, transfers: transfers)
        transferHistory.insert(entry, at: 0)
        if transferHistory.count > TransferQueueSnapshot.historyLimit { transferHistory.removeLast() }
    }

    func run(_ batch: TransferBatch, indices: [Int]? = nil, restartIncomplete: Bool = false) {
        guard !maintenanceBusy, !changingLibrary, !readOnlyLibrary, libraryAvailable else {
            notice = Notice(title: tr("Library Unavailable"), message: tr("Use File > Choose Library to open a writable library."))
            return
        }
        let selected = indices ?? Array(batch.work.indices)
        guard didRestoreTransfers, !isTransferring, !isFinishingForQuit, !selected.isEmpty else { return }
        guard batch.layout.isValid else {
            show(tr("Check the folder and filename templates"), error: ArchiveError.invalidTemplate)
            return
        }
        isTransferring = true
        batchEncounteredError = false
        feedbackProgress.removeAll(keepingCapacity: true)
        if indices == nil {
            archiveCurrentTransfers()
            transfers = batch.work.map { work in
                Transfer(title: work.title, restartPending: restartIncomplete)
            }
        } else {
            for index in selected {
                transfers[index].status = .waiting
                transfers[index].didRetryAudible = nil
            }
        }
        var startedBatch = batch
        startedBatch.startedAt = .now
        lastBatch = startedBatch
        scheduledTransferIndices = selected
        let canAddDownloads = batch.options.downloadAudio && batch.work.first?.isDownload == true
            && batch.requirements == nil && batch.repairsArchive != true && batch.forcesRemoteAudio != true
            && batch.downloadGroups(transfers, indices: selected).count == 1
        acceptingDownloadRunID = canAddDownloads ? UUID() : nil
        transferHistorySelection = nil
        if batch.automated != true { page = .transfers }

        activeTransfer = Task { [self] in
            let partials = await partialFolders(for: batch, transfers: transfers, indices: selected)
            for index in selected {
                transfers[index].partialFolder = partials[index]
            }
            await persistQueue()
            await withTaskGroup(of: Int.self) { group in
                var next = 0
                var running = 0
                var deferred: Set<Int> = []
                let limit = max(1, min(12, batch.jobLimit))
                while true {
                    let canStart = !Task.isCancelled && (!batchEncounteredError || batch.preferences.continueAfterError)
                    if canStart, batch.automated == true {
                        let pending = Array(scheduledTransferIndices.dropFirst(next)) + deferred
                        for index in pending where !automation.permits(batch.work[index], in: batch) {
                            transfers[index].status = .stopped
                            transfers[index].paceResumeAt = nil
                            transfers[index].audibleRetry = nil
                            deferred.remove(index)
                        }
                        while next < scheduledTransferIndices.count && transfers[scheduledTransferIndices[next]].isFinished {
                            next += 1
                        }
                    }
                    if canStart, batch.automated == true, next < scheduledTransferIndices.count || !deferred.isEmpty,
                       let reason = automation.pauseReason(at: batch.layout.root) {
                        automationSummary = reason
                        if running == 0 {
                            await waitForPacing(until: .now.addingTimeInterval(20))
                            continue
                        }
                    }
                    if !canStart { acceptingDownloadRunID = nil }
                    while canStart, running < limit {
                        if batch.automated == true, automation.pauseReason(at: batch.layout.root) != nil { break }
                        let index: Int
                        if next < scheduledTransferIndices.count {
                            index = scheduledTransferIndices[next]
                            next += 1
                        } else if let ready = deferred.filter({ (transfers[$0].nextAttempt ?? .distantPast) <= .now }).min() {
                            index = ready
                            deferred.remove(ready)
                        } else {
                            break
                        }
                        guard !transfers[index].isFinished, let updatedBatch = lastBatch else { continue }
                        group.addTask {
                            await self.execute(updatedBatch, at: index)
                            return index
                        }
                        running += 1
                    }
                    if running > 0, let completed = await group.next() {
                        running -= 1
                        if !transfers[completed].isFinished, transfers[completed].nextAttempt != nil { deferred.insert(completed) }
                    } else if canStart, let nextCheck = deferred.compactMap({ transfers[$0].nextAttempt }).min() {
                        await waitForPacing(until: nextCheck)
                    } else {
                        break
                    }
                }
                acceptingDownloadRunID = nil
                let stopped = !Task.isCancelled && batchEncounteredError && !batch.preferences.continueAfterError
                for index in scheduledTransferIndices where !transfers[index].isFinished {
                    if isFinishingForQuit, transfers[index].nextAttempt != nil { continue }
                    transfers[index].status = stopped ? .stopped : .cancelled
                    transfers[index].paceResumeAt = nil
                    transfers[index].audibleRetry = nil
                }
            }
            await recheckFiles()
            await persistQueue()
            if !Task.isCancelled {
                announceTransferResults(indices: scheduledTransferIndices)
            }
            if batch.automated == true {
                let successes = scheduledTransferIndices.filter { transfers[$0].isFinished && !transfers[$0].canRetry }.count
                automationSummary = tr("Automatic backup finished. {0} of {1} succeeded.", successes, scheduledTransferIndices.count)
            }
            scheduledTransferIndices.removeAll()
            isTransferring = false
            activeTransfer = nil
        }
    }

    private func waitForPacing(until date: Date) async {
        let delay = Task<Void, Never> {
            try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
        }
        pacingWait = delay
        await withTaskCancellationHandler {
            await delay.value
        } onCancel: {
            delay.cancel()
        }
        pacingWait = nil
    }

    private func announceTransferResults(indices: [Int]) {
        var jobsByEvent: [TransferFeedbackEvent: [TransferNotificationJob]] = [:]
        var finishedWork = false
        for index in indices {
            let transfer = transfers[index]
            switch transfer.status {
            case .done, .failed: finishedWork = true
            default: continue
            }
            let events = feedbackProgress[transfer.id]?.outcomes(for: transfer.status) ?? []
            let job = TransferNotificationJob(id: transfer.id, title: transfer.title)
            for event in events { jobsByEvent[event, default: []].append(job) }
        }
        guard finishedWork else { return }
        let events = TransferFeedbackEvent.allCases.filter { $0 == .queueFinished || jobsByEvent[$0] != nil }
        let sounds = events.compactMap { event -> QueueCompletionSound? in
            let settings = transferFeedback[event]
            return settings.delivery.playsSound ? settings.sound : nil
        }
        completionSoundPlayer.enqueue(sounds)
        let notifications = events.compactMap { event -> (TransferFeedbackEvent, [TransferNotificationJob])? in
            guard !event.soundOnly, transferFeedback[event].delivery.postsNotification,
                  let jobs = jobsByEvent[event] else { return nil }
            return (event, jobs)
        }
        if !notifications.isEmpty {
            Task {
                for (event, jobs) in notifications {
                    await TransferNotifications.shared.post(event, jobs: jobs)
                }
            }
        }
    }

    private func recordTransferFeedback(_ milestone: ArchiveWorker.FeedbackMilestone, id: UUID) {
        feedbackProgress[id]?.record(milestone)
    }

    private func execute(_ batch: TransferBatch, at index: Int) async {
        guard !transfers[index].isFinished else { return }
        guard !Task.isCancelled else {
            transfers[index].status = .cancelled
            return
        }
        let id = transfers[index].id
        var jobBatch = batch
        jobBatch.layout = batch.layout(for: transfers[index])
        let job = Task { await process(jobBatch, at: index) }
        activeJobs[id] = job
        defer { activeJobs.removeValue(forKey: id) }
        await withTaskCancellationHandler {
            await job.value
        } onCancel: {
            job.cancel()
        }
    }

    private func process(_ batch: TransferBatch, at index: Int) async {
        if Task.isCancelled {
            transfers[index].status = .cancelled
            return
        }
        transfers[index].status = .active(tr("Preparing"), nil)
        transfers[index].paceResumeAt = nil
        transfers[index].audibleRetry = nil
        let downloadAccount: UUID? = if case .library = batch.work[index] { batch.account?.id } else { nil }
        if let downloadAccount, let delay = audibleRetryDelays[downloadAccount], delay.until > .now {
            transfers[index].status = .waiting
            transfers[index].audibleRetry = delay
            return
        }
        let id = transfers[index].id
        feedbackProgress[id] = TransferFeedbackProgress(isDownload: batch.work[index].isDownload)
        let feedback: @Sendable (ArchiveWorker.FeedbackMilestone) async -> Void = { [weak self] milestone in
            await self?.recordTransferFeedback(milestone, id: id)
        }
        let progress: ArchiveWorker.Progress = { [weak self] name, fraction in
            await self?.updateProgress(at: index, id: id, description: name, fraction: fraction)
        }
        let client = client(for: batch.account, with: batch.apiOptions)
        do {
            let receipt: ExportReceipt
            switch batch.resolvedWork(at: index, in: catalogSnapshots) {
            case .library(let book, let matches):
                guard let account = batch.account else { throw AudibleError.notSignedIn }
                let requirement = batch.requirements?[book.id]
                let options = requirement?.options ?? batch.options
                let conversion = requirement?.conversion ?? batch.conversion
                let restart = transfers[index].restartPending == true
                receipt = try await archive.download(
                    book, account: archiveID(for: account), audible: client,
                    matches: restart ? [] : matches, layout: batch.layout, options: options,
                    existingFiles: batch.preferences.existingFiles, conversion: conversion,
                    localCover: metadataEdits[account.id]?[book.id]?["artwork"].flatMap { Data(base64Encoded: $0) },
                    requestID: id, repairAudio: batch.repairsArchive == true, restartIncomplete: restart,
                    meter: DownloadMeter(pacer: downloadPacer, settings: downloadPacing, job: id),
                    didRestart: { [weak self] in
                        await self?.acknowledgeRestart(at: index, id: id)
                    }, feedback: feedback, progress: progress
                )
                transfers[index].restartPending = false
                if options.downloadAudio, !receipt.audioFiles.isEmpty,
                   titlePreferences.pendingIDs(for: account.id).contains(book.id) {
                    titlePreferences.clearPending([book.id], account: account.id)
                }
                if options.downloadAudio, activeAccountID == account.id, layout == batch.layout {
                    scheduleFileCheck()
                }
                if shelfSettings.autoUpload, let destination = shelfSettings.destination {
                    let preferred = conversion.outputs.firstIndex { $0.outputID == batch.conversion.uploadID }
                        .flatMap { receipt.groups.indices.contains($0) ? receipt.groups[$0] : nil }
                        ?? (receipt.converted.isEmpty ? receipt.addedOriginal : [])
                    if requirement == nil && preferred.isEmpty && !receipt.converted.isEmpty {
                        showShelfChoiceWarning()
                    }
                    let added = receipt.addedConverted.isEmpty ? receipt.addedOriginal : receipt.addedConverted
                    if !preferred.isEmpty, added.contains(where: ShelfBook.supports), let item = await archive.shelfBook(
                        book, account: archiveID(for: account), layout: batch.layout, preferred: preferred,
                        includePDF: shelfSettings.includePDFs
                    ) {
                        do {
                            try await shelfQueue.add([item], to: destination)
                            await refreshShelfUploads()
                            sendShelfUploads()
                        } catch {
                            show(tr("Couldn’t queue the Audiobookshelf upload"), error: error)
                        }
                    }
                }
            case .local(let file):
                receipt = try await archive.convert(
                    file, audible: client, layout: batch.layout, activationBytes: batch.activation,
                    existingFiles: batch.preferences.existingFiles, conversion: batch.conversion,
                    requestID: id, feedback: feedback, progress: progress
                )
                if let owner = batch.localBookOwners?[file.url.standardizedFileURL], let account = batch.account {
                    for group in receipt.groups {
                        await archive.recordBookVariant(group, for: owner.book.id, account: archiveID(for: account),
                                                        layout: batch.layout, kind: owner.isExcerpt ? .edited : .converted,
                                                        external: batch.layout.naming.saveBesideSource)
                    }
                    if activeAccountID == account.id { scheduleFileCheck() }
                }
            case .editedBook(let work):
                receipt = try await archive.convertEditedBook(
                    work, audible: client, layout: batch.layout, activationBytes: batch.activation,
                    conversion: batch.conversion, requestID: id, feedback: feedback, progress: progress
                )
                if let book = work.origin.book, let account = batch.account {
                    await archive.recordBookVariant(receipt.converted, for: book.id, account: archiveID(for: account),
                                                    layout: batch.layout, kind: .edited)
                }
            case .bookFileConversion(let work):
                guard let account = batch.account else { throw AudibleError.notSignedIn }
                receipt = try await archive.convertBookFile(
                    work, account: archiveID(for: account), audible: client, layout: batch.layout,
                    conversion: batch.conversion, requestID: id, feedback: feedback, progress: progress
                )
                if activeAccountID == account.id { scheduleFileCheck() }
            }

            if !receipt.removedAAX.isEmpty {
                localFiles.removeAll { receipt.removedAAX.contains($0.url) }
                selectedFiles.subtract(receipt.removedAAX)
            }
            transfers[index].files = receipt.audioFiles.isEmpty ? [receipt.url] : receipt.audioFiles
            let note = await sendToAppleBooks(receipt, destination: batch.appleBooks, at: index)
            transfers[index].status = .done(receipt.url, note: note)
            let feedback = transferFeedback[.bookFinished]
            if !Task.isCancelled, feedback.delivery.playsSound {
                completionSoundPlayer.enqueue([feedback.sound])
            }
        } catch let deferred as DownloadPacer.Deferred {
            transfers[index].status = Task.isCancelled ? .cancelled : .waiting
            if !Task.isCancelled { transfers[index].paceResumeAt = deferred.until }
        } catch {
            if Task.isCancelled {
                transfers[index].status = .cancelled
            } else if let downloadAccount, let delay = AudibleRetryDelay(error: error) {
                let retry = rememberAudibleDelay(delay, for: downloadAccount)
                if transfers[index].didRetryAudible != true {
                    transfers[index].status = .waiting
                    transfers[index].didRetryAudible = true
                    transfers[index].audibleRetry = retry
                } else {
                    batchEncounteredError = true
                    let next = retry.until.formatted(date: .abbreviated, time: .shortened)
                    transfers[index].status = .failed(tr("{0} Try again after {1}.", error.localizedDescription, next))
                }
            } else {
                batchEncounteredError = true
                transfers[index].status = .failed(error.localizedDescription)
            }
        }

        if case .library(let book, _) = batch.work[index], let account = batch.account, batch.options.downloadAudio {
            let accountID = archiveID(for: account)
            transfers[index].partialFolder = IncompleteDownloads.containsAudio(for: book.id, account: accountID, root: batch.layout.root)
                ? IncompleteDownloads.folder(for: book.id, account: accountID, root: batch.layout.root)
                : nil
            if activeAccountID == account.id { scheduleFileCheck() }
        }
        scheduleQueueSave()
        do {
            try await transferLog.record(transfers[index], preferences: batch.preferences)
        } catch {
            show(tr("Couldn’t write the transfer log"), error: error)
        }
    }

    private func acknowledgeRestart(at index: Int, id: UUID) async {
        guard transfers.indices.contains(index), transfers[index].id == id else { return }
        transfers[index].restartPending = false
        await persistQueue()
    }

    private func sendToAppleBooks(
        _ receipt: ExportReceipt, destination: AppleBooksDestination, at index: Int
    ) async -> String? {
        let retry = transfers[index].booksImportPending == true
        let candidates: [URL] = switch destination {
        case .off: []
        case .original: (retry ? receipt.original : receipt.addedOriginal).filter { AppleBooks.supports($0) }
        case .m4b: receipt.groups.first { group in
            group.first?.pathExtension.lowercased() == "m4b" && (retry || group.allSatisfy(receipt.addedConverted.contains))
        } ?? []
        }
        guard !candidates.isEmpty else { return receipt.note }
        transfers[index].booksImportPending = true
        await persistQueue()
        do {
            try Task.checkCancellation()
            try await AppleBooks.open(candidates, activate: false)
            transfers[index].booksImportPending = nil
            return receipt.note
        } catch {
            let detail = Task.isCancelled ? tr("Books import was cancelled.") : error.localizedDescription
            let message = tr("The files were saved. {0}", detail)
            return [receipt.note, message].compactMap { $0 }.joined(separator: " ")
        }
    }

    func restoreTransfers() async {
        do {
            guard let snapshot = try await queue.load() else { return }
            transferHistory = snapshot.history
            guard let batch = snapshot.batch else { return }
            let partials = await partialFolders(for: batch, transfers: snapshot.transfers, indices: Array(batch.work.indices))
            lastBatch = batch
            transfers = snapshot.transfers.enumerated().map { index, saved in
                var transfer = saved
                if !saved.isFinished {
                    transfer.status = .interrupted
                    transfer.paceResumeAt = nil
                }
                transfer.partialFolder = partials[index]
                if case .done(_, let note) = saved.status, note?.hasSuffix(Self.legacyBooksImportError) == true {
                    transfer.booksImportPending = true
                }
                return transfer
            }
        } catch {
            show(tr("Couldn’t restore the transfer queue"), error: error)
        }
    }

    private func partialFolders(for batch: TransferBatch, transfers: [Transfer], indices: [Int]) async -> [Int: URL] {
        guard batch.options.downloadAudio, let account = batch.account else { return [:] }
        var result: [Int: URL] = [:]
        for (root, group) in batch.downloadGroups(transfers, indices: indices) {
            let ids = Set(group.compactMap { batch.work[$0].bookID })
            let folders = await archive.partialFolders(for: ids, account: archiveID(for: account), root: root)
            for index in group {
                result[index] = batch.work[index].bookID.flatMap { folders[$0] }
            }
        }
        return result
    }

    func scheduleQueueSave() {
        guard queueSaveTask == nil else { return }
        queueSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(400))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.queueSaveTask = nil
            await self.persistQueue()
        }
    }

    func persistQueue() async {
        do {
            try await saveQueue()
        } catch {
            if queueSaveFailed && !isFinishingForQuit { show(tr("Couldn’t save the transfer queue"), error: error) }
        }
    }

    func saveQueue() async throws {
        queueRevision += 1
        let revision = queueRevision
        pendingQueueWrites += 1
        defer { pendingQueueWrites -= 1 }
        let snapshot = TransferQueueSnapshot(batch: lastBatch, transfers: transfers, history: transferHistory)
        do {
            try await queue.save(snapshot, revision: revision)
            if revision > completedQueueRevision {
                completedQueueRevision = revision
                queueSaveFailed = false
            }
        } catch {
            if revision > completedQueueRevision {
                completedQueueRevision = revision
                queueSaveFailed = true
            }
            throw error
        }
    }

    private func updateProgress(at index: Int, id: UUID, description: String, fraction: Double?) {
        guard transfers.indices.contains(index), transfers[index].id == id,
              case .active = transfers[index].status else { return }
        transfers[index].status = .active(description, fraction)
        progressSpeaker.announce(transfers[index].title, phase: description, fraction: fraction, every: automation.spoken)
    }
}
