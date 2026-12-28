import AppKit
import UniformTypeIdentifiers

extension WorkspaceModel {
    struct Location: Codable {
        let id: UUID
        let root: URL
        let portable: Bool
        var storage: URL { portable ? root : local }
        var pendingArchive: URL { local.appending(path: "Archive Transaction.json") }
        var local: URL { URL.applicationSupportDirectory.appending(path: "DownAudible/Libraries/\(id)") }
    }

    /// Kept in Application Support until the new index, local queues and location agree.
    private struct MoveRecovery: Codable {
        let old: Location
        let target: Location
        let nextRevision: UUID
        let document: LiveLibrary
        let index: Data?
        let transfers: TransferQueueSnapshot
        let uploads: [ShelfUpload]
        let destinations: [String]

        var file: URL { old.local.appending(path: "Move.json") }

        func save() throws {
            try FileManager.default.createDirectory(at: old.local, withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: file, options: .atomic)
        }
    }

    private func restoreMove(_ plan: MoveRecovery, live: Bool) async throws {
        let old = plan.old
        let original = defaults.string(forKey: "OriginalLibraryID") == old.id.uuidString
        let indexKey = original ? "ArchiveIndex" : "ArchiveIndex.\(old.id)"
        if plan.target.storage == old.storage {
            let saved = try LiveLibrary.read(old.storage, expecting: old.id)
            if saved.revision == plan.nextRevision {
                try plan.document.write(old.storage, replacing: saved.revision, mediaRoot: old.root)
            } else if saved.revision != plan.document.revision {
                throw LiveLibrary.Failure(tr("The library changed during recovery. Check the original drive."))
            }
        } else if let saved = try? LiveLibrary.read(plan.target.storage, expecting: old.id),
                  saved.revision == plan.nextRevision {
            let file = LiveLibrary.location(plan.target.storage)
            try FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent()
                .appending(path: "Interrupted-\(plan.nextRevision).sqlite"))
        }
        defaults.set(plan.index, forKey: indexKey)
        let queueFolder = original ? URL.applicationSupportDirectory.appending(path: "DownAudible") : old.local
        if live { await archive.selectIndex(original ? nil : old.id) }
        try await restoreQueues(plan.transfers, uploads: plan.uploads, folder: queueFolder, live: live)
        try FileManager.default.removeItem(at: plan.file)
    }

    var currentLocation: Location { Location(id: libraryID, root: outputDirectory, portable: keepLibraryTogether) }
    var libraryAvailable: Bool {
        guard !FileManager.default.fileExists(atPath: currentLocation.pendingArchive.path) else { return false }
        guard keepLibraryTogether else { return true }
        guard let header = try? CatalogueDatabase(LiveLibrary.location(outputDirectory)).header() else { return false }
        return header.libraryID == libraryID && header.revision == libraryDocument?.revision
    }

    func rememberLibrary() {
        let location = currentLocation
        save(location, as: "CurrentLibrary")
        if !location.portable { save(location, as: "LocalLibrary") }
        save(accounts, as: "Profiles.\(libraryID)")
        save(profileIDs, as: "ProfileMap.\(libraryID)")
        save(matchesByAccount, as: "Matches.\(libraryID)")
        defaults.set(activeAccountID?.uuidString, forKey: "SelectedProfile.\(libraryID)")
        defaults.set(libraryDocument?.revision.uuidString, forKey: "LastRevision.\(libraryID)")
    }

    func scheduleLibrarySave() {
        #if !HELP_SCREENSHOTS
        guard initialLoad, !changingLibrary, !maintenanceBusy, !readOnlyLibrary, didRestoreTransfers, !isFinishingForQuit else { return }
        librarySave?.cancel()
        librarySave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            guard let self else { return }
            do {
                try await self.flushLibrary()
            } catch {
                // File checks retry the save. Report a continuing failure only once.
                guard self.lastLibrarySaveError != error.localizedDescription else { return }
                self.lastLibrarySaveError = error.localizedDescription
                self.show(tr("Couldn’t save the library"), error: error)
            }
        }
        #endif
    }

    func snapshot() async throws -> LiveLibrary {
        var result = LiveLibrary(libraryID: libraryID, revision: libraryDocument?.revision ?? UUID())
        for account in accounts {
            let id = account.id
            let portableID = profileIDs[id] ?? id
            let books = catalogSnapshots[id]?.books ?? []
            var profile = LiveLibrary.Profile(id: portableID, name: account.name, marketplace: account.marketplace, books: books)
            profile.retired = catalogSnapshots[id]?.retired
            profile.edits = metadataEdits[id]
            profile.collections = smartCollections[id]
            profile.groups = await archive.libraryGroups(in: outputDirectory, account: archiveID(for: account))
            for book in books {
                let tags = libraryOrganization.tags(for: book.id, account: id)
                if !tags.isEmpty { profile.tags[book.id] = tags }
                if titlePreferences.contains(book.id, rule: .hidden, account: id) { profile.hidden.append(book.id) }
                if titlePreferences.contains(book.id, rule: .ignored, account: id) { profile.ignored.append(book.id) }
            }
            profile.pending = titlePreferences.pendingIDs(for: id).sorted()
            profile.excluded = matchesByAccount[id]?.excluded.sorted() ?? []
            profile.views = Dictionary(libraryOrganization.savedViews(for: id).map { ($0.name, LiveLibrary.View($0)) },
                                       uniquingKeysWith: { first, _ in first })
            result.profiles.append(profile)
        }
        return result
    }

    func flushLibrary() async throws {
        #if !HELP_SCREENSHOTS
        librarySave = nil
        guard !readOnlyLibrary else { return }
        let location = currentLocation
        guard !FileManager.default.fileExists(atPath: location.pendingArchive.path) else { throw BookFilesError.stale }
        let expected = libraryDocument?.revision
        var document = try await snapshot()
        guard libraryID == location.id, expected == libraryDocument?.revision else { return }
        if libraryDocument == document {
            lastLibrarySaveError = nil
            rememberLibrary()
            return
        }
        if libraryLease == nil { libraryLease = try LiveLibrary.Lease(location.storage, creating: expected == nil) }
        document.revision = UUID()
        try document.write(location.storage, replacing: expected, baseline: libraryDocument, mediaRoot: location.root)
        lastLibrarySaveError = nil
        libraryDocument = document
        rememberLibrary()
        #endif
    }

    func openInitialLibrary() async -> Bool {
        if let saved: Location = Self.load("CurrentLibrary", from: defaults) {
            let recovery = saved.local.appending(path: "Move.json")
            if FileManager.default.fileExists(atPath: recovery.path) {
                do {
                    let plan = try JSONDecoder().decode(MoveRecovery.self, from: Data(contentsOf: recovery))
                    guard plan.old.id == saved.id else { throw BookFilesError.stale }
                    if saved.root == plan.old.root && saved.portable == plan.old.portable {
                        let lock = try LiveLibrary.Lease(saved.storage)
                        defer { withExtendedLifetime(lock) {} }
                        try await restoreMove(plan, live: false)
                    } else { try FileManager.default.removeItem(at: recovery) }
                    notice = Notice(title: tr("Interrupted Library Move"),
                                    message: tr("Review both folders before removing any duplicate files. The last saved location is {0}.", saved.root.path))
                } catch {
                    let prompt = NSAlert(error: error)
                    prompt.informativeText = tr("Reconnect the library drive and reopen DownAudible to recover the interrupted move.")
                    prompt.runModal()
                    NSApp.terminate(nil)
                    return false
                }
            }
            if NSEvent.modifierFlags.contains(.shift), await chooseLibrary(starting: true) { return true }
            var target = saved
            while true {
                do {
                    try await loadLibrary(target, starting: true)
                    return true
                } catch {
                    let prompt = NSAlert()
                    prompt.messageText = tr("Can’t Open Library")
                    prompt.informativeText = "\(target.root.path)\n\(error.localizedDescription)"
                    for title in [tr("Retry"), tr("Locate…"), tr("Choose Library…"), tr("Quit")] { prompt.addButton(withTitle: title) }
                    switch prompt.runModal().rawValue {
                    case 1000: continue
                    case 1001:
                        if let path = Panels.openFolder() { target = Location(id: saved.id, root: path, portable: saved.portable) }
                    case 1002: if await chooseLibrary(starting: true) { return true }
                    default: NSApp.terminate(nil); return false
                    }
                }
            }
        }
        if let original = defaults.string(forKey: "OriginalLibraryID").flatMap(UUID.init(uuidString:)) {
            libraryID = original
        } else { defaults.set(libraryID.uuidString, forKey: "OriginalLibraryID") }
        if NSEvent.modifierFlags.contains(.shift) {
            catalogSnapshots = (try? await catalogStore.load()) ?? [:]
            do {
                try await flushLibrary()
                if await chooseLibrary(starting: true) { return true }
            } catch { show(tr("Couldn’t prepare the local library"), error: error) }
        }
        return true
    }

    @discardableResult
    func chooseLibrary(starting: Bool = false) async -> Bool {
        guard starting || (canRemoveAccounts && !changingLibrary && shelfTask == nil && !hasPendingQueueWrite) else {
            notice = Notice(title: tr("Library Busy"), message: tr("Wait for current transfers and uploads to finish."))
            return false
        }
        let prompt = NSAlert()
        prompt.messageText = tr("Choose Library")
        prompt.informativeText = tr("Choose the folder containing DownAudible Library, or create a library in a new folder.")
        for title in [tr("Open Library…"), tr("Create Library…"), tr("Cancel")] { prompt.addButton(withTitle: title) }
        let local: Location? = Self.load("LocalLibrary", from: defaults)
        if local != nil { prompt.addButton(withTitle: tr("Open Local Library")) }
        let answer = prompt.runModal().rawValue
        do {
            let chosen: Location
            if answer == 1003, let local { chosen = local }
            else {
                guard answer == 1000 || answer == 1001, let root = Panels.openFolder(allowCreation: answer == 1001) else { return false }
                if answer == 1001 {
                    let document = LiveLibrary()
                    let lock = try LiveLibrary.Lease(root, creating: true)
                    try withExtendedLifetime(lock) { try document.write(root, replacing: nil) }
                    chosen = Location(id: document.libraryID, root: root, portable: true)
                } else {
                    let document = try LiveLibrary.open(root, mediaRoot: root)
                    chosen = Location(id: document.libraryID, root: root, portable: true)
                }
            }
            if !starting {
                if chosen.id == libraryID && chosen.root == outputDirectory && libraryAvailable && !readOnlyLibrary { return true }
                if libraryAvailable { try await flushLibrary() }
            }
            try await loadLibrary(chosen, starting: starting)
            return true
        } catch { show(tr("Couldn’t open the library"), error: error); return false }
    }

    func loadLibrary(_ target: Location, starting: Bool) async throws {
        var lease: LiveLibrary.Lease?
        do { lease = try LiveLibrary.Lease(target.storage) }
        catch {
            guard LiveLibrary.exists(target.storage) else { throw error }
            let alert = NSAlert()
            alert.messageText = tr("Open Library Read Only?")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: tr("Open Read Only"))
            alert.addButton(withTitle: tr("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { throw error }
        }
        let recovering = FileManager.default.fileExists(atPath: target.pendingArchive.path)
        if lease != nil && recovering {
            // Finish the journal against its original revision before committing any path repair.
            let saved = try LiveLibrary.open(target.storage, mediaRoot: target.root, expecting: target.id)
            try await recoverArchive(target, saved: saved, live: false)
        }
        let document = try LiveLibrary.open(target.storage, mediaRoot: target.root, expecting: target.id, lease: lease)
        changingLibrary = true
        accountBusy = true
        defer { changingLibrary = false; accountBusy = false }
        librarySave?.cancel()
        librarySave = nil
        discovery?.cancel()
        backgroundLibraryTask?.cancel()
        fileCheckTask?.cancel()
        fileCheckTask = nil
        fileCheckRevision += 1
        outputWatcher = nil
        matchWatcher = nil
        clearLibrary()
        audioImport = nil
        localFiles = []
        catalogFailures = [:]
        lastBatch = nil
        transfers = []
        transferHistory = []
        transferHistorySelection = nil
        let original = defaults.string(forKey: "OriginalLibraryID") == target.id.uuidString
        let previous: Location? = Self.load("CurrentLibrary", from: defaults)
        let unchanged = !recovering && defaults.string(forKey: "LastRevision.\(target.id)") == document.revision.uuidString
            && previous?.id == target.id && previous?.root == target.root
        libraryID = target.id
        lastLibrarySaveError = nil
        libraryDocument = document
        libraryLease = lease
        readOnlyLibrary = lease == nil
        keepLibraryTogether = target.portable
        outputDirectory = target.root
        queue = original ? TransferQueueStore() : TransferQueueStore(path: target.local.appending(path: "Transfers.json"))
        shelfQueue = original ? ShelfUploadQueue() : ShelfUploadQueue(file: target.local.appending(path: "AudiobookshelfUploads.json"))
        catalogStore = original ? LibraryCatalogStore() : LibraryCatalogStore(file: target.local.appending(path: "LibraryCatalog.json"))
        await archive.selectIndex(original ? nil : target.id)
        let cached: [SavedAudibleAccount] = Self.load("Profiles.\(libraryID)", from: defaults) ?? []
        profileIDs = Self.load("ProfileMap.\(libraryID)", from: defaults) ?? [:]
        matchesByAccount = Self.load("Matches.\(libraryID)", from: defaults) ?? [:]
        let previousCatalogs = (try? await catalogStore.load()) ?? [:]
        metadataEdits = [:]
        smartCollections = [:]
        var restored: [SavedAudibleAccount] = []
        var catalogs: [UUID: LibraryCatalog] = [:]
        var organization = LibraryOrganization()
        var preferences = LibraryTitlePreferences()
        for profile in document.profiles {
            var account = cached.first { (profileIDs[$0.id] ?? $0.id) == profile.id && $0.marketplace == profile.marketplace }
                ?? SavedAudibleAccount(id: UUID(), name: profile.name, marketplace: profile.marketplace)
            account.name = profile.name
            let id = account.id
            profileIDs[id] = profile.id
            restored.append(account)
            if let old = previousCatalogs[id], old.books == profile.books { catalogs[id] = old }
            else { catalogs[id] = LibraryCatalog(books: profile.books, query: .init(apiOptions), previous: nil) }
            if let retired = profile.retired { catalogs[id]?.retired = retired }
            metadataEdits[id] = profile.edits
            smartCollections[id] = profile.collections
            let cachedPaths = unchanged
                ? await archive.libraryGroups(in: target.root, account: archiveID(for: account)).flatMap(\.paths)
                : []
            if !unchanged || Set(cachedPaths) != Set(profile.groups.flatMap(\.paths)) {
                try await archive.installGroups(profile.groups, account: archiveID(for: account), layout: layout)
            }
            matchesByAccount[id, default: LocalMatches()].excluded = Set(profile.excluded)
            for (asin, tags) in profile.tags { organization.changeTags(tags, for: [asin], account: id, adding: true) }
            for (name, view) in profile.views ?? [:] { organization.save(view.saved(name: name), for: id) }
            for (rule, ids) in [(LibraryTitlePreferences.Rule.hidden, profile.hidden), (.ignored, profile.ignored)] {
                let selected = Set(ids)
                preferences.set(rule, for: profile.books.filter { selected.contains($0.id) }.map(LibraryTitlePreferences.Title.init),
                                account: id, enabled: true)
            }
            let pending = Set(profile.pending)
            preferences.markNew(profile.books.filter { pending.contains($0.id) }, account: id)
        }
        libraryOrganization = organization
        titlePreferences = preferences
        accounts = restored
        catalogSnapshots = catalogs
        let selected = defaults.string(forKey: "SelectedProfile.\(libraryID)").flatMap(UUID.init(uuidString:))
        activeAccountID = restored.first(where: { $0.id == selected })?.id ?? restored.first?.id
        if !readOnlyLibrary { rememberLibrary() }
        if !starting {
            changingLibrary = false
            await restoreTransfers()
            await refreshShelfUploads()
            sendShelfUploads()
            if let account = activeAccount { try await activate(account) }
            watchFiles()
            startBackgroundLibraryRefresh()
        }
    }
}

extension WorkspaceModel {
    func setLibraryStorage(_ enabled: Bool) async {
        guard enabled != keepLibraryTogether else { return }
        await changeDestination(outputDirectory, portable: enabled)
    }

    @discardableResult
    func changeDestination(_ directory: URL, portable: Bool? = nil) async -> Bool {
        let destination = PortableArchive.normalizedRoot(directory)
        let old = currentLocation
        let target = Location(id: libraryID, root: destination, portable: portable ?? old.portable)
        let relocating = destination.path != old.root.path
        guard relocating || target.portable != old.portable else { return true }
        guard !changingLibrary, !isTransferring, !isRefreshing, !isScanning, !accountBusy, !readOnlyLibrary, !hasPendingQueueWrite,
              shelfTask == nil, libraryAvailable else {
            notice = Notice(title: tr("Library Busy or Unavailable"), message: tr("Check the library location and wait for active jobs to finish."))
            return false
        }
        if (relocating || target.portable) && LiveLibrary.exists(destination) {
            let prompt = NSAlert()
            prompt.messageText = tr("Open the library in this folder?")
            prompt.informativeText = tr("This folder already has a DownAudible library. The libraries will stay separate.")
            prompt.addButton(withTitle: tr("Open Library"))
            prompt.addButton(withTitle: tr("Cancel"))
            if prompt.runModal() == .alertFirstButtonReturn {
                do {
                    let document = try LiveLibrary.open(destination, mediaRoot: destination)
                    try await flushLibrary()
                    try await loadLibrary(.init(id: document.libraryID, root: destination, portable: true), starting: false)
                } catch { show(tr("Couldn’t open the library"), error: error) }
            }
            return false
        }
        changingLibrary = true
        accountBusy = true
        discovery?.cancel()
        librarySave?.cancel()
        var recovery: MoveRecovery?
        defer {
            changingLibrary = false
            accountBusy = false
            watchFiles()
        }
        do {
            try await flushLibrary()
            guard var document = libraryDocument else { return false }
            var groups = document.profiles.flatMap(\.groups)
            if relocating {
                for account in accounts {
                    let books = catalogSnapshots[account.id]?.books.map(\.id) ?? []
                    groups += try await archive.partialGroups(root: old.root, books: books, account: archiveID(for: account))
                }
            }
            let managed = groups.filter(\.managed)
            let files = Set(managed.flatMap(\.paths))
            var move = false
            if relocating && (!files.isEmpty || old.portable) {
                let bytes = managed.flatMap(\.sizes).reduce(Int64(0)) { $0 + Int64($1) }
                let prompt = NSAlert()
                prompt.messageText = tr("Move Library Files?")
                prompt.informativeText = tr(
                    "{0} managed files ({1}) to {2}.\n{3} linked or unowned groups stay in place. Using the new folder for new files only leaves existing books dependent on the old drive.\n{4}",
                    files.count, ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file), destination.path,
                    groups.count - managed.count, target.portable ? tr("The catalogue moves to the new folder.")
                        : tr("The catalogue stays on this Mac.")
                )
                for title in [tr("Move Files"), tr("Use for New Files Only"), tr("Cancel")] { prompt.addButton(withTitle: title) }
                switch prompt.runModal() {
                case .alertFirstButtonReturn: move = true
                case .alertSecondButtonReturn: break
                default: return false
                }
            }
            let sameStore = target.storage.path == old.storage.path
            let lease = try sameStore ? libraryLease : LiveLibrary.Lease(target.storage, creating: true)
            var copies: [VerifiedCopy] = []
            if relocating {
                if move { copies = try await archive.stageMove(groups, from: old.root, to: destination) }
                for index in document.profiles.indices {
                    document.profiles[index].groups.removeAll { !move || !$0.managed }
                }
            }
            let remap = Dictionary(uniqueKeysWithValues: copies.map { ($0.source.standardizedFileURL, $0.target) })
            var batch = lastBatch
            var pending = transfers
            var history = transferHistory
            if move {
                try batch?.relocate(from: old.root, to: destination, files: remap, transfers: &pending)
                for index in history.indices {
                    var entry = history[index]
                    try entry.batch.relocate(from: old.root, to: destination, files: remap, transfers: &entry.transfers)
                    history[index] = entry
                }
            }
            let previous = document.revision
            document.revision = UUID()
            let original = defaults.string(forKey: "OriginalLibraryID") == libraryID.uuidString
            let plan = MoveRecovery(old: old, target: target, nextRevision: document.revision,
                document: libraryDocument ?? document,
                index: defaults.data(forKey: original ? "ArchiveIndex" : "ArchiveIndex.\(libraryID)"),
                transfers: TransferQueueSnapshot(batch: lastBatch, transfers: transfers, history: transferHistory),
                uploads: try await shelfQueue.list(), destinations: copies.map(\.target.path))
            try plan.save()
            recovery = plan
            try document.write(target.storage, replacing: sameStore ? previous : nil, mediaRoot: destination)
            let newLayout = ArchiveLayout(root: destination, template: folderTemplate, filenameStyle: filenameStyle,
                                          filenameLength: filenameLength, naming: outputNaming)
            if relocating {
                for (account, profile) in zip(accounts, document.profiles) {
                    try await archive.installGroups(profile.groups, account: archiveID(for: account), layout: newLayout,
                                                    previousRoot: old.root, keepPrevious: !move)
                }
            }
            if move {
                try await shelfQueue.relocate(remap)
                await refreshShelfUploads()
                lastBatch = batch
                transfers = pending
                transferHistory = history
                try await saveQueue()
            }
            libraryDocument = document
            libraryLease = lease
            keepLibraryTogether = target.portable
            outputDirectory = destination
            rememberLibrary()
            recovery = nil
            try FileManager.default.removeItem(at: plan.file)
            if !sameStore {
                if old.portable == false { defaults.removeObject(forKey: "LocalLibrary") }
                let current = try LiveLibrary.read(old.storage, expecting: old.id)
                if current.revision == previous {
                    let recovery = LiveLibrary.location(old.storage).deletingLastPathComponent().appending(path: "Retired-\(previous).sqlite")
                    try FileManager.default.moveItem(at: LiveLibrary.location(old.storage), to: recovery)
                }
            }
            if !copies.isEmpty { try await archive.retire(copies) }
            return true
        } catch {
            if let recovery {
                do { try await restoreMove(recovery, live: true) }
                catch {
                    readOnlyLibrary = true
                    show(tr("Reconnect the drive and reopen DownAudible to finish recovery"), error: error)
                    return false
                }
            }
            show(tr("Check the library location and remaining files"), error: error)
            return false
        }
    }
}
