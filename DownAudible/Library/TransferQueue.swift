import Foundation

enum TransferWork: Codable, Sendable {
    case library(AudibleBook, matches: [URL])
    case local(LocalAudioFile)
    case editedBook(BookEditWork)
    case bookFileConversion(BookFileConversion)

    var title: String {
        switch self {
        case .library(let book, _): book.title
        case .local(let file): file.title
        case .editedBook(let work): work.origin.title
        case .bookFileConversion(let work): work.book.title
        }
    }

    var bookID: AudibleBook.ID? {
        if case .library(let book, _) = self { return book.id }
        return nil
    }

    var isDownload: Bool { bookID != nil }

    var acceptsEnteredActivation: Bool {
        switch self {
        case .library: false
        case .local(let file): file.format == "aax"
        case .editedBook(let work):
            work.origin.book == nil && work.sources.contains { $0.audio.url.pathExtension.lowercased() == "aax" }
        case .bookFileConversion: false
        }
    }
}

enum BookEditOrigin: Codable, Sendable {
    case library(AudibleBook)
    case local(ArchiveTitle)

    var book: AudibleBook? {
        if case .library(let book) = self { return book }
        return nil
    }

    var title: String { archiveTitle.title }

    var archiveTitle: ArchiveTitle {
        switch self {
        case .library(let book): ArchiveTitle(book)
        case .local(let title): title
        }
    }
}

struct BookEditSource: Codable, Sendable {
    let audio: StoredAudio
    let revision: FileRevision
}

struct PreparedBookEdit: Sendable {
    let sources: [BookEditSource]
    let audibleChapters: [MediaChapter]
    let layout: BookEditingLayout
    var chapterRepair: ChapterRepairSelection? = nil
}

struct BookEditWork: Codable, Sendable {
    let origin: BookEditOrigin
    let sources: [BookEditSource]
    let audibleChapters: [MediaChapter]
    let edit: BookEdit
}

struct TransferBatch: Codable, Sendable {
    var work: [TransferWork]
    let account: SavedAudibleAccount?
    let apiOptions: AudibleAPIOptions
    var layout: ArchiveLayout
    let options: DownloadOptions
    let conversion: ConversionPreferences
    let appleBooks: AppleBooksDestination
    let preferences: TransferPreferences
    let jobLimit: Int
    struct Requirement: Codable, Sendable {
        var options: DownloadOptions
        var conversion: ConversionPreferences
        var newTitle: Bool?
    }
    var requirements: [String: Requirement]?
    var automated: Bool?
    var repairsArchive: Bool? = nil
    var forcesRemoteAudio: Bool? = nil
    var startedAt: Date? = nil
    var localBookOwners: [URL: BookFileOwner]? = nil

    // An activation code entered in Convert Files is only held for this session.
    var activation: String? = nil

    enum CodingKeys: CodingKey {
        case work, account, apiOptions, layout, options, conversion, appleBooks, preferences, jobLimit
        case repairsArchive, forcesRemoteAudio, startedAt, localBookOwners
    }
}

struct TransferHistoryBatch: Codable, Identifiable, Sendable {
    var id = UUID()
    var date = Date()
    var batch: TransferBatch
    var transfers: [Transfer]
}

struct TransferQueueSnapshot: Codable, Sendable {
    static let historyLimit = 10

    var batch: TransferBatch?
    var transfers: [Transfer]
    let history: [TransferHistoryBatch]

    init(batch: TransferBatch?, transfers: [Transfer], history: [TransferHistoryBatch] = []) {
        self.batch = batch
        self.transfers = transfers
        self.history = Array(history.prefix(Self.historyLimit))
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        batch = try values.decodeIfPresent(TransferBatch.self, forKey: .batch)
        transfers = try values.decode([Transfer].self, forKey: .transfers)
        history = Array((try values.decodeIfPresent([TransferHistoryBatch].self, forKey: .history) ?? [])
            .prefix(Self.historyLimit))
    }
}

actor TransferQueueStore {
    private enum QueueError: LocalizedError {
        case readFailed, incomplete, writeFailed, noSpace

        var errorDescription: String? {
            switch self {
            case .readFailed: tr("DownAudible couldn’t read its saved download queue. Check that you can access the Library/Application Support/DownAudible folder in your home folder.")
            case .incomplete: tr("The saved download queue is incomplete or damaged. Start a new download from Library or add your local audio again in Convert Files.")
            case .writeFailed: tr("DownAudible couldn’t save its download queue. Check that you can write to the Library/Application Support/DownAudible folder in your home folder.")
            case .noSpace: tr("Your Mac ran out of space while saving the download queue. Free up space so DownAudible can resume transfers after it closes.")
            }
        }
    }

    #if HELP_SCREENSHOTS
    static var helpScreenshotSaveError: any Error { QueueError.noSpace }
    #endif

    private let path: URL
    private var lastRevision = 0

    init(path: URL = URL.applicationSupportDirectory
        .appending(component: "DownAudible", directoryHint: .isDirectory)
        .appending(component: "Transfers.json")) {
        self.path = path
    }

    func load() throws -> TransferQueueSnapshot? {
        let data: Data
        do {
            data = try Data(contentsOf: path)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw QueueError.readFailed
        }
        guard let snapshot = try? JSONDecoder().decode(TransferQueueSnapshot.self, from: data),
              (snapshot.batch?.work.count ?? 0) == snapshot.transfers.count,
              snapshot.history.allSatisfy({ $0.batch.work.count == $0.transfers.count }) else {
            throw QueueError.incomplete
        }
        return snapshot
    }

    func save(_ snapshot: TransferQueueSnapshot, revision: Int) throws {
        guard revision > lastRevision else { return }
        do {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: path, options: .atomic)
        } catch CocoaError.fileWriteOutOfSpace {
            throw QueueError.noSpace
        } catch {
            throw QueueError.writeFailed
        }
        lastRevision = revision
    }
}

extension TransferBatch {
    func resolvedWork(at index: Int, in catalogs: [UUID: LibraryCatalog]) -> TransferWork {
        let queued = work[index]
        guard case .library(var book, let matches) = queued, book.downloadUnavailableReason == .unpublished,
              let account, let current = catalogs[account.id]?.books.first(where: { $0.id == book.id }) else {
            return queued
        }
        // A saved preorder can be released between attempts. Keep the queued metadata and file matches.
        book.isDownloadable = current.isDownloadable
        book.downloadUnavailableReason = current.downloadUnavailableReason
        return .library(book, matches: matches)
    }

    func layout(for transfer: Transfer) -> ArchiveLayout {
        guard let destination = transfer.downloadDestination else { return layout }
        return layout.moved(to: destination)
    }

    func downloadGroups(_ transfers: [Transfer], indices: [Int]) -> [URL: [Int]] {
        Dictionary(grouping: indices.filter { work[$0].isDownload }) { index in
            transfers[index].downloadDestination ?? layout.root
        }
    }

    func prepareRetry(_ transfers: inout [Transfer], indices: [Int], redirect: Set<Int>, to destination: URL,
                      restart: Bool) {
        for index in indices where work[index].isDownload {
            if redirect.contains(index) {
                transfers[index].downloadDestination = destination
                transfers[index].partialFolder = nil
                // A restart requested for the old folder must never erase audio at the new destination.
                transfers[index].restartPending = false
            } else {
                transfers[index].restartPending = restart
            }
        }
    }

    mutating func relocate(from old: URL, to new: URL, files: [URL: URL], transfers: inout [Transfer]) throws {
        func mapped(_ file: URL) -> URL { files[file.standardizedFileURL] ?? file }
        func input(_ source: BookEditSource) throws -> BookEditSource {
            let url = mapped(source.audio.url)
            if url == source.audio.url { return source }
            guard source.revision == FileRevision(source.audio.url), let revision = FileRevision(url) else {
                throw BookFilesError.stale
            }
            return BookEditSource(audio: StoredAudio(url: url, asin: source.audio.asin), revision: revision)
        }
        if layout.root.standardizedFileURL.path == old.path {
            layout = layout.moved(to: new)
        }
        work = try work.map { item in
            switch item {
            case let .library(book, matches): return .library(book, matches: matches.map(mapped))
            case let .local(file):
                var moved = file
                moved.url = mapped(file.url)
                return .local(moved)
            case let .bookFileConversion(job):
                return .bookFileConversion(.init(book: job.book, inputs: try job.inputs.map(input), isExcerpt: job.isExcerpt))
            case let .editedBook(job):
                return .editedBook(.init(origin: job.origin, sources: try job.sources.map(input),
                                         audibleChapters: job.audibleChapters, edit: job.edit))
            }
        }
        if let owners = localBookOwners {
            localBookOwners = Dictionary(owners.map { (mapped($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        }
        for index in transfers.indices {
            if transfers[index].downloadDestination?.standardizedFileURL.path == old.path {
                transfers[index].downloadDestination = new
            }
            transfers[index].files = transfers[index].files.map(mapped)
            if case let .done(url, note) = transfers[index].status { transfers[index].status = .done(mapped(url), note: note) }
            if let partial = transfers[index].partialFolder, let path = PortableArchive.relativePath(of: partial, in: old) {
                transfers[index].partialFolder = try PortableArchive.file(path, in: new)
            }
        }
    }
}
