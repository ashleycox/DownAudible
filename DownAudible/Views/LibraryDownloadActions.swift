import SwiftUI

struct LibraryDownloadCommands: View {
    @FocusedValue(\.libraryWorkspaceActions) private var libraryContext
    let model: WorkspaceModel
    let activateLibrary: () -> Void

    var body: some View {
        Menu(tr("Download")) {
            LibraryDownloadActions(model: model, visibleBooks: libraryContext?.visibleBooks, activateLibrary: activateLibrary)
            if let libraryContext, !model.canAddToDownloadQueue {
                Divider()
                LibraryRestartAction(model: model, books: libraryContext.visibleBooks.filter {
                    model.selectedBooks.contains($0.id)
                }, inMenuBar: true)
            }
        }
        .appHelp(tr("Choose which books to download and what to save."))
    }
}

struct LibraryDownloadActions: View {
    let model: WorkspaceModel
    var visibleBooks: [AudibleBook]?
    var activateLibrary: (() -> Void)?

    var body: some View {
        let selection = visibleBooks?.filter { model.selectedBooks.contains($0.id) } ?? model.selectedAudiobooks
        if model.canAddToDownloadQueue {
            Button(tr("Add Selected to Queue…")) { reviewQueueAdditions(selection) }
                .keyboardShortcut(shortcut("d"))
                .appHelp(tr("Add the selected audiobooks using the running batch’s destination and options."))
                .disabled(model.downloadQueueAdditions(from: selection).isEmpty)
            if let visibleBooks {
                Button(tr("Add Visible Results to Queue…")) { reviewQueueAdditions(visibleBooks) }
                    .appHelp(tr("Add the visible audiobooks using the running batch’s destination and options."))
                    .disabled(model.downloadQueueAdditions(from: visibleBooks).isEmpty)
            }
        } else {
            downloadActions(selection: selection)
        }
    }

    @ViewBuilder
    private func downloadActions(selection: [AudibleBook]) -> some View {
        Button(tr("Download Selected")) {
            activateLibrary?()
            model.requestSelectedDownloads(selection)
        }
            .keyboardShortcut(shortcut("d"))
            .appHelp(tr("Download the selected audiobooks with the saved download options."))
            .disabled(!model.canRequestDownloads || eligibleWithSavedOptions(selection).isEmpty)
        Button(tr("Download Selected As…")) { reviewOptions(for: selection) }
            .keyboardShortcut(shortcut("d", modifiers: [.command, .option]))
            .appHelp(tr("Choose what to save for the selected audiobooks before downloading."))
            .disabled(!model.canRequestDownloads || selection.isEmpty)
        if let visibleBooks {
            Button(tr("Download Visible Results…")) {
                activateLibrary?()
                model.reviewBulkDownload(visibleBooks, scope: .visibleResults)
            }
            .disabled(!model.canRequestDownloads || eligibleWithSavedOptions(visibleBooks).isEmpty)
            .appHelp(tr("Review how many titles are visible and download only those titles using the saved options."))
        }
        Divider()
        Button(tr("Download Missing")) { requestMissing() }
            .keyboardShortcut(shortcut("d", modifiers: [.command, .shift]))
            .appHelp(tr("Queue eligible titles across the library whose audio is missing, incomplete, or unsaved."))
            .disabled(!model.canDownloadMissing)
        Button(tr("Download Missing As…")) { requestMissing(customizing: true) }
            .keyboardShortcut(shortcut("d", modifiers: [.command, .option, .shift]))
            .appHelp(tr("Review the destination and file options before downloading missing audio."))
            .disabled(!model.canDownloadMissing)
        Button(tr("Download Missing PDFs…")) {
            activateLibrary?()
            Task { await model.downloadMissingPDFs() }
        }
        .disabled(!model.canRequestDownloads || !model.books.contains(where: \.hasPDF))
        .appHelp(tr("Check the archive for missing companion PDFs and download them without replacing audio."))
        Divider()
        Button(tr("Download Entire Library")) {
            activateLibrary?()
            model.reviewBulkDownload(model.books, scope: .entireLibrary)
        }
            .keyboardShortcut(shortcut("l", modifiers: [.command, .shift]))
            .appHelp(tr("Queue eligible titles in the loaded library with the saved options."))
            .disabled(!model.canRequestDownloads || eligibleWithSavedOptions(model.books).isEmpty)
        Button(tr("Download Entire Library As…")) { reviewOptions(for: model.books) }
            .keyboardShortcut(shortcut("l", modifiers: [.command, .option, .shift]))
            .appHelp(tr("Review the destination and file options for the whole loaded library."))
            .disabled(!model.canRequestDownloads || model.books.isEmpty)
    }

    private func shortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> KeyboardShortcut? {
        activateLibrary == nil ? nil : KeyboardShortcut(key, modifiers: modifiers)
    }

    private func eligibleWithSavedOptions(_ books: [AudibleBook]) -> [AudibleBook] {
        model.eligibleDownloads(books, includesAudio: model.downloadOptions.downloadAudio)
    }

    private func reviewOptions(for books: [AudibleBook]) {
        activateLibrary?()
        model.requestDownloads(books, customizing: true)
    }

    private func reviewQueueAdditions(_ books: [AudibleBook]) {
        activateLibrary?()
        model.reviewAddingToDownloadQueue(books)
    }

    private func requestMissing(customizing: Bool = false) {
        activateLibrary?()
        model.requestMissingDownloads(customizing: customizing)
    }
}

struct LibraryRestartAction: View {
    let model: WorkspaceModel
    let books: [AudibleBook]
    var inMenuBar = false

    var body: some View {
        let incomplete = books.filter { model.hasIncompleteDownload(for: $0) }
        if inMenuBar || !incomplete.isEmpty {
            Button(tr("Restart Incomplete Downloads…")) { model.restartDownloads(incomplete) }
                .keyboardShortcut(inMenuBar ? KeyboardShortcut("d", modifiers: [.command, .control, .shift]) : nil)
                .appHelp(tr("Start these downloads over from byte zero."))
                .disabled(!model.canRequestDownloads || model.eligibleDownloads(incomplete, includesAudio: true).isEmpty)
        }
    }
}
