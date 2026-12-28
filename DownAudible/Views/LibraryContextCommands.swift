import AppKit
import SwiftUI

struct RescanFilesButton: View {
    let model: WorkspaceModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(tr("Re-scan Files for Changes")) {
            openWindow(id: "workspace")
            Task { await model.reviewAudio(in: model.outputDirectory) }
        }
        .disabled(!model.canReviewAudio)
        .appHelp(tr("Check saved files and review unrecognised audiobooks in the Save to folder for the selected account."))
    }
}

struct LibraryWorkspaceActions {
    let find: () -> Void
    let signIn: () -> Void
    let importAccount: () -> Void
    let editTags: ([AudibleBook]) -> Void
    let showChanges: () -> Void
    let showAllAccounts: () -> Void
    let visibleBooks: [AudibleBook]
}

extension FocusedValues {
    @Entry var libraryWorkspaceActions: LibraryWorkspaceActions?
}

struct LibraryContextCommands: View {
    @FocusedValue(\.libraryWorkspaceActions) private var actions
    let model: WorkspaceModel

    var body: some View {
        if let actions {
            let selection = actions.visibleBooks.filter { model.selectedBooks.contains($0.id) }
            Button(tr("Find in Library"), action: actions.find)
                .keyboardShortcut("f")
                .disabled(!model.signedIn)
                .appHelp(tr("Focus the search field for finding books in this library."))
            Button(tr("Library Changes…"), action: actions.showChanges)
                .disabled(model.currentCatalog == nil && !model.hasPendingDownloads)
            Button(tr("Refresh All Accounts")) { Task { await model.refreshAllAccounts() } }
                .disabled(!model.canSwitchAccounts)

            Menu(tr("Selected Books")) {
                LibraryBookActions(model: model, books: selection, inMenuBar: true, editTags: actions.editTags)
            }
            .disabled(selection.isEmpty)
            .appHelp(tr("Show actions for the currently selected audiobooks."))

            Menu(tr("Audible Accounts")) {
                Button(tr("All Accounts…"), action: actions.showAllAccounts)
                    .disabled(model.accounts.isEmpty)
                Button(model.signedIn ? tr("Add Account…") : tr("Sign In…"), action: actions.signIn)
                    .keyboardShortcut("a", modifiers: [.control, .shift])
                    .disabled(!model.canSwitchAccounts)
                    .appHelp(tr("Start connecting an Audible account."))
                Button(tr("Import Account…"), action: actions.importAccount)
                    .keyboardShortcut("i", modifiers: [.control, .shift])
                    .disabled(!model.canSwitchAccounts)
                    .appHelp(tr("Connect an account using a saved Audible CLI or OpenAudible sign-in."))
                Button(tr("Sign Out"), action: model.signOut)
                    .keyboardShortcut("q", modifiers: [.control, .shift])
                    .disabled(!model.signedIn || !model.canRemoveAccounts)
                    .appHelp(tr("Clear the saved sign-in for this account."))
            }
            .appHelp(tr("Connect another Audible account or manage the current sign-in."))
        }
    }
}

struct LibraryVisibleExportCommands: View {
    @FocusedValue(\.libraryWorkspaceActions) private var context
    let model: WorkspaceModel

    var body: some View {
        if let context {
            LibraryVisibleExportMenu(model: model, books: context.visibleBooks)
        }
    }
}

struct LibraryVisibleExportMenu: View {
    let model: WorkspaceModel
    let books: [AudibleBook]

    var body: some View {
        Menu(tr("Export Visible Results")) {
            ForEach(LibraryExportFormat.allCases) { format in
                Button("\(format.rawValue.uppercased())…") {
                    Task { await model.exportLibrary(format, visibleBooks: books) }
                }
                .appHelp(tr("Save the audiobooks shown in the table as {0}.", format.rawValue.uppercased()))
            }
            Button(tr("Goodreads CSV…")) { model.goodreadsExport = GoodreadsExport(books) }
                .appHelp(tr("Review the visible titles and save a CSV for Goodreads."))
        }
        .disabled(books.isEmpty || model.isRefreshing)
        .appHelp(tr("Export the titles shown in the library table in their current order."))
    }
}

struct LibraryFolderActions: View {
    let model: WorkspaceModel
    var inMenuBar = false

    var body: some View {
        let folder = model.localMatches.directory
        let busy = !model.canReviewAudio
        Button(tr("Import Audiobooks from Folder…")) {
            if let folder = Panels.openFolder() { Task { await model.reviewAudio(in: folder) } }
        }
        .keyboardShortcut(shortcut("f"))
        .disabled(busy)
        .appHelp(tr("Review matches and link, copy or move audio into this library."))
        RescanFilesButton(model: model)
            .keyboardShortcut(inMenuBar ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)

        if folder != nil {
            Button(tr("Show Matched Folder in Finder")) {
                if let folder { NSWorkspace.shared.open(folder) }
            }
            .keyboardShortcut(shortcut("o"))
            .disabled(folder == nil)
            .appHelp(tr("Open the matched audio folder in Finder."))
            Button(tr("Stop Matching This Folder"), action: model.unlinkFolder)
                .keyboardShortcut(shortcut("u"))
                .disabled(busy || folder == nil)
                .appHelp(tr("Disconnect the matched folder and keep its files on disk."))
        }
    }

    private func shortcut(_ key: KeyEquivalent) -> KeyboardShortcut? {
        inMenuBar ? KeyboardShortcut(key, modifiers: [.control, .shift]) : nil
    }
}

struct LibraryBookActions: View {
    let model: WorkspaceModel
    let books: [AudibleBook]
    var inMenuBar = false
    var editTags: (([AudibleBook]) -> Void)?
    var showsTitleRules = true

    var body: some View {
        if books.count == 1, let book = books.first {
            Button(tr("Check This Title…")) { model.requestTitleCheck(book) }
                .disabled(!model.signedIn)
                .appHelp(tr("Check the audio formats and availability Audible reports for this title."))
            Button(tr("View Annotations…"), systemImage: "bookmark") { model.requestAnnotations(book) }
                .disabled(!model.signedIn)
                .appHelp(tr("Browse, search, and export the bookmarks and notes Audible supplies for this book."))
            Button(tr("Edit Book…"), systemImage: "scissors") { model.editBook(book) }
                .disabled(!model.canOpenBookEditor)
                .appHelp(tr("Preview parts or chapters and choose which sections to include in a new M4B."))
            Button(tr("Manage Book Files…"), systemImage: "folder") { model.manageBookFiles(book) }
                .disabled(model.activeAccount == nil)
                .appHelp(tr("View and manage the original, converted, linked, and companion files for this book."))
            matchActions(book)
        }
        if model.shelfSettings.destination != nil, !books.isEmpty {
            Button(tr("Upload to Audiobookshelf…")) { Task { await model.queueShelfBooks(books) } }
                .appHelp(tr("Send saved playable audio for the selected titles to your Audiobookshelf server."))
        }
        if !books.isEmpty {
            Button(tr("Copy to Device or Drive…")) {
                if let destination = Panels.openFolder() {
                    model.portableArchiveRequest = .init(action: .player(books, destination))
                }
            }
            .disabled(model.isTransferring)
            .appHelp(tr("Preview copies of complete playable audiobooks for a device, drive, or folder."))
        }
        if let editTags, !books.isEmpty {
            Button(tr("Tags…"), systemImage: "tag") { editTags(books) }
                .appHelp(tr("Add or remove personal tags for the selected books."))
        }
        if showsTitleRules { LibraryTitleRuleActions(model: model, books: books) }
        if !books.isEmpty {
            Button(tr("Export Selected to Goodreads…")) { model.goodreadsExport = GoodreadsExport(books) }
                .appHelp(tr("Review the selected titles and save a CSV for Goodreads."))
        }
        let files = Array(Set(books.flatMap { model.availableLocalAudio(for: $0) + model.exportedFiles[$0.id, default: []] }))
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        if inMenuBar || !files.isEmpty {
            let cueFiles = files.filter(CueSheet.supports)
            if books.count == 1, cueFiles.count == 1, let url = cueFiles.first {
                Button(tr("Export CUE Sheet…")) { Task { await model.exportCue(for: url) } }
                    .appHelp(tr("Save a chapter sheet beside this audiobook file."))
            }
            Button(tr("Show Audio in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(files) }
                .keyboardShortcut(shortcut("s"))
                .disabled(files.isEmpty)
                .appHelp(tr("Reveal the available audio files for the selected audiobooks."))
            let supported = files.filter { AppleBooks.supports($0) }
            if inMenuBar || !supported.isEmpty {
                appleBooksActions(supported, originals: Set(books.flatMap { model.originalFiles(for: $0) }))
                    .disabled(supported.isEmpty)
            }
        }
        Divider()
        if inMenuBar || books.count == 1 {
            Button(tr("Copy Title")) {
                if let book = books.first { copy(book.title) }
            }
            .keyboardShortcut(shortcut("t"))
            .disabled(books.count != 1)
            .appHelp(tr("Copy the selected audiobook’s title to the clipboard."))
        }
        Button(books.count > 1 ? tr("Copy ASINs") : tr("Copy ASIN")) {
            copy(books.map(\.asin).joined(separator: "\n"))
        }
        .keyboardShortcut(shortcut("c"))
        .disabled(books.isEmpty)
        .appHelp(tr("Copy the selected books’ Audible product identifiers."))
    }

    private func appleBooksActions(_ urls: [URL], originals: Set<URL>) -> some View {
        let original = urls.filter { originals.contains($0) }
        let m4b = urls.filter { !originals.contains($0) && $0.pathExtension.lowercased() == "m4b" }
        let other = urls.filter { !originals.contains($0) && $0.pathExtension.lowercased() != "m4b" }
        return Menu(tr("Add to Apple Books")) {
            booksButton(tr("Original Files"), urls: original, key: "1")
            booksButton(tr("M4B Files"), urls: m4b, key: "2")
            booksButton(tr("Other Audio"), urls: other, key: "3")
        }
        .appHelp(tr("Send saved audio for the selected books to Apple Books."))
    }

    @ViewBuilder
    private func booksButton(_ title: String, urls: [URL], key: KeyEquivalent) -> some View {
        if inMenuBar || !urls.isEmpty {
            Button(title) { Task { await model.addToAppleBooks(urls) } }
                .keyboardShortcut(shortcut(key))
                .disabled(urls.isEmpty)
                .appHelp(tr("Send this type of saved audio to Apple Books."))
        }
    }

    @ViewBuilder
    private func matchActions(_ book: AudibleBook) -> some View {
        let hasMatch = !model.localAudio(for: book).isEmpty
        Button(hasMatch ? tr("Change Matched Files…") : tr("Match to Audio Files…")) {
            let urls = Panels.openAudio(allowFolders: false)
            if !urls.isEmpty { model.match(book, to: urls) }
        }
        .keyboardShortcut(shortcut("m"))
        .disabled(model.isScanning)
        .appHelp(tr("Choose an audio file or several parts to associate with this book."))
        if inMenuBar || hasMatch {
            Button(tr("Remove File Match")) { model.removeMatch(book) }
                .keyboardShortcut(shortcut(.delete))
                .disabled(model.isScanning || !hasMatch)
                .appHelp(tr("Remove this book’s file association and leave the audio on disk."))
        }
    }

    private func shortcut(_ key: KeyEquivalent) -> KeyboardShortcut? {
        inMenuBar ? KeyboardShortcut(key, modifiers: [.control, .shift]) : nil
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct LibraryTitleRuleActions: View {
    let model: WorkspaceModel
    let books: [AudibleBook]

    var body: some View {
        let hidden = books.filter { model.hasTitleRule(.hidden, for: $0.id) }
        let visible = books.filter { !model.hasTitleRule(.hidden, for: $0.id) }
        if !visible.isEmpty {
            Button(LibraryTitlePreferences.Rule.hidden.enableLabel(for: visible.count), systemImage: "eye.slash") {
                model.setTitleRule(.hidden, for: visible, enabled: true)
            }
            .appHelp(tr("Hide these titles from the ordinary library view."))
        }
        if !hidden.isEmpty {
            Button(LibraryTitlePreferences.Rule.hidden.undoLabel(for: hidden.count), systemImage: "eye") {
                model.setTitleRule(.hidden, for: hidden, enabled: false)
            }
            .appHelp(tr("Show these titles in the ordinary library view again."))
        }
        if !books.isEmpty {
            let included = books.count { !model.hasTitleRule(.ignored, for: $0.id) }
            let count = included == 0 ? books.count : included
            let label = LibraryTitlePreferences.Rule.ignored.enableLabel(for: count, multipleSelection: books.count > 1)
            Toggle(label, isOn: Binding(
                get: { books.allSatisfy { model.hasTitleRule(.ignored, for: $0.id) } },
                set: { model.setTitleRule(.ignored, for: books, enabled: $0) }
            ))
            .appHelp(tr("Skip these titles for new audio downloads. Untick to include them again."))
        }
    }
}
