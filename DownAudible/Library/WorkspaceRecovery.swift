import Foundation

extension WorkspaceModel {
    struct ArchiveTransaction: Codable {
        let before: UUID
        let after: UUID
        let root: URL
        let queue: TransferQueueSnapshot?
        let uploads: [ShelfUpload]?
        let undo: Data?

        func journal(in target: Location) -> URL {
            target.local.appending(path: "Media-\(after).jsonl")
        }
    }

    func withArchiveTransaction(_ document: LiveLibrary, queues: Bool = false,
                                changes: (ArchiveTransaction) async throws -> Void) async throws {
        let location = currentLocation
        let undo = location.local.appending(path: "Reorganisation.json")
        let manager = FileManager.default
        guard !manager.fileExists(atPath: location.pendingArchive.path) else { throw BookFilesError.stale }
        let plan = ArchiveTransaction(
            before: document.revision, after: UUID(), root: location.root,
            queue: queues ? .init(batch: lastBatch, transfers: transfers, history: transferHistory) : nil,
            uploads: queues ? try await shelfQueue.list() : nil,
            undo: queues && manager.fileExists(atPath: undo.path) ? try Data(contentsOf: undo) : nil
        )
        try manager.createDirectory(at: location.local, withIntermediateDirectories: true)
        try JSONEncoder().encode(plan).write(to: location.pendingArchive, options: .atomic)
        do {
            try await changes(plan)
            guard libraryDocument?.revision == plan.after else { throw BookFilesError.stale }
        } catch {
            let saved = try LiveLibrary.read(location.storage, expecting: location.id)
            try await recoverArchive(location, saved: saved, live: true)
            throw error
        }
        try await recoverArchive(location, saved: libraryDocument ?? document, live: true)
    }

    func recoverArchive(_ target: Location, saved: LiveLibrary, live: Bool) async throws {
        let manager = FileManager.default
        guard manager.fileExists(atPath: target.pendingArchive.path) else { return }
        let plan = try JSONDecoder().decode(ArchiveTransaction.self, from: Data(contentsOf: target.pendingArchive))
        let committed = saved.revision == plan.after
        guard target.root == plan.root, committed || saved.revision == plan.before else {
            throw LiveLibrary.Failure(tr("The library changed during maintenance. Check the original drive."))
        }
        if !committed {
            if let queue = plan.queue, let uploads = plan.uploads {
                let original = defaults.string(forKey: "OriginalLibraryID") == target.id.uuidString
                let folder = original ? URL.applicationSupportDirectory.appending(path: "DownAudible") : target.local
                let undo = target.local.appending(path: "Reorganisation.json")
                if let data = plan.undo { try data.write(to: undo, options: .atomic) }
                else if manager.fileExists(atPath: undo.path) { try manager.removeItem(at: undo) }
                try await restoreQueues(queue, uploads: uploads, folder: folder, live: live)
            }
            if live { try await installArchive(saved) }
        }
        let journal = plan.journal(in: target)
        var remaining: URL?
        if manager.fileExists(atPath: journal.path) {
            let request = ArchiveRequest(action: "recover", root: target.root.path,
                                         journal: journal.path, committed: committed)
            let report = try await inspectArchive(request)
            let items = report.items ?? []
            let verified = try items.map { item -> (URL, FileRevision, URL, FileRevision) in
                let source = try PortableArchive.file(item.path, in: target.root)
                guard let path = item.destination ?? item.keep else { throw BookFilesError.stale }
                let targetFile = try PortableArchive.file(path, in: target.root)
                guard let revision = FileRevision(source), revision.size == item.size,
                      let retained = FileRevision(targetFile), retained.size == item.size else { throw BookFilesError.stale }
                return (source, revision, targetFile, retained)
            }
            if !items.isEmpty {
                let checks = items.map {
                    ArchiveChange(path: $0.path, size: $0.size, destination: $0.destination ?? $0.keep,
                                  stamp: $0.stamp, targetStamp: $0.targetStamp)
                }
                _ = try await inspectArchive(.init(action: "verify", root: target.root.path, changes: checks))
            }
            for (source, revision, retained, expected) in verified {
                guard FileRevision(source) == revision, FileRevision(retained) == expected else { throw BookFilesError.stale }
                do { try manager.trashItem(at: source, resultingItemURL: nil) }
                catch { remaining = source }
            }
            if let conflict = report.conflicts?.first {
                let file = target.local.appending(path: "Archive conflict-\(plan.after).json")
                try manager.moveItem(at: target.pendingArchive, to: file)
                throw LiveLibrary.Failure(tr("Files preserved for review. {0}", conflict))
            }
        }
        try manager.removeItem(at: target.pendingArchive)
        if manager.fileExists(atPath: journal.path) { try manager.removeItem(at: journal) }
        if let remaining {
            throw LiveLibrary.Failure(tr("Catalogue saved. Couldn’t move {0} to the Trash.", remaining.lastPathComponent))
        }
    }

    func restoreQueues(_ snapshot: TransferQueueSnapshot, uploads: [ShelfUpload], folder: URL, live: Bool) async throws {
        try JSONEncoder().encode(snapshot).write(to: folder.appending(path: "Transfers.json"), options: .atomic)
        let file = folder.appending(path: "AudiobookshelfUploads.json")
        try JSONEncoder().encode(uploads).write(to: file, options: .atomic)
        if live {
            lastBatch = snapshot.batch
            transfers = snapshot.transfers
            transferHistory = snapshot.history
            shelfQueue = ShelfUploadQueue(file: file)
            await refreshShelfUploads()
        }
    }

    func installArchive(_ document: LiveLibrary) async throws {
        for account in accounts {
            if let profile = document.profiles.first(where: { $0.id == (profileIDs[account.id] ?? account.id) }) {
                try await archive.installGroups(profile.groups, account: archiveID(for: account), layout: layout)
            }
        }
    }
}
