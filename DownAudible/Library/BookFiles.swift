import Foundation

enum BookFileKind: String, Codable, CaseIterable, Hashable, Sendable {
    case original, converted, edited, linked, incomplete, pdf, cover, chapters, annotations

    var title: String {
        switch self {
        case .original: tr("Audible Original")
        case .converted: tr("Converted Audio")
        case .edited: tr("Edited Audio")
        case .linked: tr("Linked Audio")
        case .incomplete: tr("Incomplete Audio")
        case .pdf: tr("Companion PDF")
        case .cover: tr("Cover Art")
        case .chapters: tr("Chapter Data")
        case .annotations: tr("Annotations")
        }
    }

    var isAudio: Bool {
        switch self {
        case .original, .converted, .edited, .linked, .incomplete: true
        case .pdf, .cover, .chapters, .annotations: false
        }
    }
}

struct BookFileVariant: Codable, Sendable {
    let kind: BookFileKind
    let files: [URL]
    let added: Date?
    var isExternal: Bool? = nil
    var expectedSizes: [URL: Int]? = nil
    var recipe: String?
    var outputID: String?
    var settings: String?
}

struct BookFileMember: Sendable {
    let audio: StoredAudio
    let expectedBytes: Int?
    let revision: FileRevision?
    let isMissing: Bool

    init(audio: StoredAudio, expectedBytes: Int?, revision: FileRevision?) {
        self.audio = audio
        self.expectedBytes = expectedBytes
        self.revision = revision
        isMissing = revision == nil && !FileManager.default.fileExists(atPath: audio.url.path)
    }

    var url: URL { audio.url }
    var isAvailable: Bool {
        guard let revision else { return false }
        return expectedBytes == nil || expectedBytes == Int(exactly: revision.size)
    }
}

struct BookFileCopy: Identifiable, Sendable {
    let kind: BookFileKind
    let members: [BookFileMember]
    let archiveRoot: URL?
    let added: Date?
    let canTrash: Bool
    var isMatched = false
    var isExternal = false

    var id: String {
        kind.rawValue + members.map { "\($0.url.path.utf8.count):\($0.url.path)" }.joined()
    }

    var files: [URL] { members.map(\.url) }
    var availableFiles: [URL] { members.filter(\.isAvailable).map(\.url) }
    var missingFiles: [URL] { members.filter(\.isMissing).map(\.url) }
    var isComplete: Bool { kind != .incomplete && !members.isEmpty && members.allSatisfy(\.isAvailable) }
    var hasUnavailableFiles: Bool { members.contains { !$0.isAvailable } }
    var isPlayable: Bool {
        kind.isAudio && isComplete && files.allSatisfy { PortableArchive.playableAudio.contains($0.pathExtension.lowercased()) }
    }
    var isCompleteAudio: Bool { kind.isAudio && kind != .edited && isComplete }
    var format: String { Set(files.map { $0.pathExtension.uppercased() }).sorted().joined(separator: ", ") }
    var bytes: Int64 {
        members.reduce(Int64.zero) { total, member in
            total + (member.revision.map { Int64(clamping: $0.size) } ?? Int64(member.expectedBytes ?? 0))
        }
    }
    var location: String { files.first?.deletingLastPathComponent().path ?? "" }
    var status: String {
        if hasUnavailableFiles { return tr("Missing or changed") }
        return kind == .incomplete ? tr("Incomplete") : tr("Available")
    }
}

struct BookFilesRequest: Identifiable, Sendable {
    let id = UUID()
    let book: AudibleBook
    let account: SavedAudibleAccount
}

struct BookFileOwner: Codable, Sendable {
    let book: AudibleBook
    let isExcerpt: Bool
}

struct BookFileConversion: Codable, Sendable {
    let book: AudibleBook
    let inputs: [BookEditSource]
    let isExcerpt: Bool
}

enum BookFilesError: LocalizedError {
    case unavailable, alreadyLinked, unsafe, stale, wrongCount, lastCompleteCopy

    var errorDescription: String? {
        switch self {
        case .unavailable: tr("Choose an available copy to continue.")
        case .alreadyLinked: tr("These files already appear under this book.")
        case .unsafe: tr("DownAudible can move only files it saved for this book to Trash.")
        case .stale: tr("The files changed after you reviewed them. Check the list and try again.")
        case .wrongCount: tr("Choose every part of the replacement copy together.")
        case .lastCompleteCopy: tr("This is now the last complete audio copy. Review the selection before moving it to Trash.")
        }
    }
}
