import SwiftUI

struct LibraryStatusView: View {
    let model: WorkspaceModel
    @State private var selection: Scope? = .all
    @State private var sortOrder = [KeyPathComparator(\Row.title, comparator: .localizedStandard)]

    #if HELP_SCREENSHOTS
    init(model: WorkspaceModel, unavailableOnly: Bool = false) {
        self.model = model
        _selection = State(initialValue: unavailableOnly ? .category(.unavailable) : .all)
    }
    #endif

    var body: some View {
        Group {
            if model.signedIn {
                library
            } else {
                ContentUnavailableView(
                    tr("Your Audible Library"), systemImage: "books.vertical",
                    description: Text(tr("Sign in from Library to see your audiobook status."))
                )
            }
        }
        .frame(minWidth: 768, minHeight: 400)
        .onChange(of: model.activeAccountID) { selection = .all }
    }

    private var library: some View {
        let transfers = model.activeLibraryAudioTransfers
        let rows = model.visibleLibraryBooks.map { book in
            Row(
                book: book, status: model.downloadStatus(for: book),
                transfer: transfers[book.id], missingFileCount: model.missingOutputFiles(for: book).count,
                isIgnored: model.hasTitleRule(.ignored, for: book.id)
            )
        }
        var groups = Dictionary(grouping: rows, by: \.category)
        groups[.toDownload]?.removeAll(where: \.isIgnored)
        let ignored = rows.filter(\.isIgnored)
        let scope = selection ?? .all
        let shown = switch scope {
        case .all: rows
        case .ignored: ignored
        case .category(let category): groups[category, default: []]
        }
        return HSplitView {
            List(selection: $selection) {
                Section(tr("Library")) {
                    categoryRow(.all, count: rows.count)
                    categoryRow(.category(.toDownload), count: groups[.toDownload]?.count ?? 0)
                    categoryRow(.ignored, count: ignored.count)
                }
                Section(tr("Already Have Audio")) {
                    categoryRow(.category(.downloaded), count: groups[.downloaded]?.count ?? 0)
                    categoryRow(.category(.matched), count: groups[.matched]?.count ?? 0)
                }
                Section(tr("Audible Availability")) {
                    categoryRow(.category(.unavailable), count: groups[.unavailable]?.count ?? 0)
                }
            }
            .listStyle(.sidebar)
            .accessibilityLabel(tr("Library status categories"))
            .frame(minWidth: 176, idealWidth: 192, maxWidth: 224)

            VStack(alignment: .leading, spacing: 0) {
                header(scope)
                Divider()
                booksTable(shown, showsTransfers: !transfers.isEmpty)
            }
            .frame(minWidth: 540)
        }
    }

    private func categoryRow(_ scope: Scope, count: Int) -> some View {
        HStack(spacing: 8) {
            Label(scope.title, systemImage: scope.icon)
            Spacer(minLength: 4)
            Text(count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .appHelp(scope.explanation)
        .tag(scope)
    }

    private func header(_ scope: Scope) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(scope.title, systemImage: scope.icon)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if let account = model.activeAccount {
                    Label(account.name, systemImage: "person.crop.circle")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .appHelp(account.name)
                }
            }
            Text(scope.explanation)
                .foregroundStyle(.secondary)
            if let activity {
                ProgressView(activity)
                    .controlSize(.small)
                    .appHelp(tr("DownAudible is checking the state of the library or its saved files."))
            }
        }
        .padding(16)
    }

    private var activity: String? {
        if model.isRefreshing { return tr("Refreshing library…") }
        if model.isScanning { return tr("Matching audio files…") }
        if model.isCheckingFiles { return tr("Checking saved files…") }
        return nil
    }

    private func booksTable(_ rows: [Row], showsTransfers: Bool) -> some View {
        Table(rows.sorted(using: sortOrder), sortOrder: $sortOrder) {
            TableColumn(tr("Title"), value: \.title) { row in
                Text(row.title).appHelp(row.title)
            }
            .width(min: 116, ideal: 184)
            TableColumn(tr("Author"), value: \.author) { row in
                Text(row.author).appHelp(row.author)
            }
            .width(min: 64, ideal: 104)
            TableColumn(tr("Local Audio"), value: \.localAudio) { row in
                Label(row.localAudio, systemImage: row.audioIcon)
                    .lineLimit(1)
                    .appHelp(row.audioDetails.isEmpty ? row.localAudio : row.audioDetails)
                    .accessibilityValue(row.audioDetails)
            }
            .width(min: 140, ideal: 152)
            TableColumn(tr("Audible Download"), value: \.availability) { row in
                Text(row.availability)
                    .appHelp(row.availabilityDetails)
                    .accessibilityValue(row.availabilityDetails)
            }
            .width(min: 112, ideal: 126)
            if showsTransfers {
                TableColumn(tr("Transfer")) { row in
                    Text(row.transferStage).appHelp(row.transferStage)
                }
                .width(min: 84, ideal: 96)
            }
        }
        .overlay {
            if rows.isEmpty && activity == nil {
                ContentUnavailableView(tr("No Audiobooks in This Category"), systemImage: "books.vertical")
            }
        }
    }

    private enum Scope: Hashable {
        case all, ignored
        case category(LibraryAudioCategory)

        var title: String {
            switch self {
            case .all: tr("All Audiobooks")
            case .ignored: tr("Ignored")
            case .category(.toDownload): tr("To Download")
            case .category(.downloaded): tr("Downloaded")
            case .category(.matched): tr("Matched")
            case .category(.unavailable): tr("Unavailable")
            }
        }

        var icon: String {
            switch self {
            case .all: "books.vertical"
            case .ignored: "minus.circle"
            case .category(.toDownload): LibraryDownloadStatus.notDownloaded.systemImage
            case .category(.downloaded): LibraryDownloadStatus.downloaded.systemImage
            case .category(.matched): LibraryDownloadStatus.matched.systemImage
            case .category(.unavailable): LibraryDownloadStatus.unavailable.systemImage
            }
        }

        var explanation: String {
            switch self {
            case .all: tr("Compare your saved audio with the titles available to download from Audible.")
            case .ignored: tr("DownAudible skips new audio downloads for these titles. Use the Ignored Titles filter in the Library to include them again.")
            case .category(.toDownload): tr("Visible titles eligible for Download Missing. Queued and active titles stay here until a local copy is available.")
            case .category(.downloaded): tr("At least one complete audio copy is saved in your archive.")
            case .category(.matched): tr("Audio is available from a file or folder you matched to the library.")
            case .category(.unavailable): tr("These titles need a local copy and Audible marks their downloads as unavailable.")
            }
        }
    }

    private struct Row: Identifiable {
        let book: AudibleBook
        let status: LibraryDownloadStatus
        let transfer: Transfer.Status?
        let missingFileCount: Int
        let isIgnored: Bool

        var id: AudibleBook.ID { book.id }
        var title: String { book.title }
        var author: String { book.authors.formatted(.list(type: .and)) }
        var category: LibraryAudioCategory {
            LibraryAudioCategory(status: status, isDownloadable: book.isDownloadable)
        }
        var localAudio: String { status == .unavailable ? tr("No local audio") : status.displayName }
        var audioIcon: String { missingFileCount == 0 ? status.systemImage : "exclamationmark.triangle" }
        var audioDetails: String {
            if missingFileCount == 0 { return "" }
            return missingFileCount == 1 ? tr("1 saved file missing") : tr("{0} saved files missing", missingFileCount.formatted())
        }

        var availability: String {
            if isIgnored { return tr("Ignored") }
            if book.isDownloadable { return tr("Available") }
            return switch book.downloadUnavailableReason {
            case .podcastSeries: tr("Podcast series")
            case .offlineRestricted: tr("Offline restricted")
            case .unpublished: tr("Unpublished")
            case nil: tr("Unavailable")
            }
        }

        var availabilityDetails: String {
            if isIgnored { return tr("New audio downloads are ignored for this title.") }
            if book.isDownloadable { return tr("Audible offers this title for download.") }
            return switch book.downloadUnavailableReason {
            case .podcastSeries: tr("Audible offers individual podcast episodes for download when available.")
            case .offlineRestricted: tr("Audible marks this title as unavailable for offline use.")
            case .unpublished: tr("Audible has yet to publish this title.")
            case nil: tr("Audible marks this title as unavailable to download.")
            }
        }

        var transferStage: String {
            switch transfer {
            case .waiting: tr("Queued")
            case .active: tr("In progress")
            default: ""
            }
        }
    }
}
