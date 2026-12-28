import AppKit
import SwiftUI

struct PortableArchiveRequest: Identifiable, Sendable {
    enum Action: Sendable {
        case export(checksums: Bool)
        case open(URL)
        case repair(URL)
        case player([AudibleBook], URL)
        case bookDevice(AudibleBook, BookFileCopy, URL)
        case bookRepair(BookFileCopy, URL)

        var title: String {
            switch self {
            case .export: tr("Export Archive Index")
            case .open: tr("Open Archive")
            case .repair, .bookRepair: tr("Repair from Backup")
            case .player, .bookDevice: tr("Copy to Device or Drive")
            }
        }
    }

    let id = UUID()
    let action: Action
}

struct PortableArchiveCommands: View {
    let model: WorkspaceModel

    var body: some View {
        Button(tr("Export Archive Index…"), action: export)
            .disabled(model.activeAccount == nil || model.isTransferring)
            .appHelp(tr("Save a portable index of complete archive copies and companion files."))
        Button(tr("Open Archive…")) {
            if let folder = Panels.openFolder() {
                model.portableArchiveRequest = .init(action: .open(folder))
            }
        }
        .appHelp(tr("Browse a saved archive and use it with this Library."))
        Button(tr("Repair from Backup…")) {
            if let folder = Panels.openFolder() {
                model.portableArchiveRequest = .init(action: .repair(folder))
            }
        }
        .disabled(model.isTransferring)
        .appHelp(tr("Preview missing or changed archive files that can be restored from a backup."))
    }

    private func export() {
        let prompt = NSAlert()
        prompt.messageText = tr("Export Archive Index")
        prompt.informativeText = tr("Update the index in the current archive for the selected account. Including checksums reads each file being added or updated.")
        prompt.addButton(withTitle: tr("Include Checksums"))
        prompt.addButton(withTitle: tr("Skip Checksums"))
        prompt.addButton(withTitle: tr("Cancel"))
        switch prompt.runModal() {
        case .alertFirstButtonReturn:
            model.portableArchiveRequest = .init(action: .export(checksums: true))
        case .alertSecondButtonReturn:
            model.portableArchiveRequest = .init(action: .export(checksums: false))
        default:
            break
        }
    }
}

struct PortableArchiveView: View {
    private enum Result {
        case archive(URL, [PortableArchiveBook])
        case copy(PortableArchivePlan)
        case message(String)
        case loading(String)
    }

    let model: WorkspaceModel
    let request: PortableArchiveRequest
    @Environment(\.dismiss) private var dismiss
    @State private var result = Result.loading(tr("Preparing archive files…"))
    @State private var selected: PortableArchiveBook.ID?
    @State private var pending: Result?
    @State private var confirmingAttachment = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(request.action.title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(20)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 360, idealHeight: 480)
        .task { await prepare() }
        .task(id: pending != nil) {
            if let pending { await apply(pending) }
        }
        .confirmationDialog(tr("Use This Archive With the Library?"), isPresented: $confirmingAttachment, titleVisibility: .visible) {
            Button(tr("Use Archive")) {
                pending = result
                result = .loading(tr("Opening the archive for this account…"))
            }
        } message: {
            Text(tr("Use this folder for downloads and link titles with verified files from the selected account’s marketplace."))
        }
    }

    @ViewBuilder private var content: some View {
        switch result {
        case .loading(let message):
            Spacer()
            ProgressView(message)
            Spacer()
            footer(tr("Cancel"))
        case .message(let message):
            Text(message).textSelection(.enabled)
            Spacer()
            footer(tr("Close"))
        case .archive(let root, let books):
            Text(books.count == 1 ? tr("1 indexed audiobook") : tr("{0} indexed audiobooks", books.count))
                .foregroundStyle(.secondary)
            List(books, selection: $selected) { book in
                VStack(alignment: .leading, spacing: 4) {
                    Text(book.title)
                    Text(book.authors.joined(separator: ", "))
                        .foregroundStyle(.secondary)
                }
                .tag(book.id)
            }
            .accessibilityLabel(tr("Archived audiobooks"))
            if let book = books.first(where: { $0.id == selected }) {
                ScrollView {
                    Text(book.files.map { member in
                        let url = try? PortableArchive.file(member.path, in: root)
                        let present = url.flatMap { PortableArchive.revision($0) }?.bytes == member.bytes
                        return member.path + (present ? "" : tr(" (missing or changed)"))
                    }.joined(separator: "\n"))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 112)
                .accessibilityLabel(tr("Indexed files"))
            }
            HStack {
                Button(tr("Open Audio")) {
                    if let book = books.first(where: { $0.id == selected }) { openAudio(book, in: root) }
                }
                .disabled(selected == nil)
                Spacer()
                Button(tr("Use With Library…")) { confirmingAttachment = true }
                    .disabled(model.activeAccount == nil || model.isTransferring)
                Button(tr("Close"), action: close).keyboardShortcut(.cancelAction)
            }
        case .copy(let plan):
            if plan.copies.isEmpty && plan.skipped.isEmpty {
                Text(tr("The destination already has these files."))
                Spacer()
            } else {
                Text(tr("{0} to copy. {1} skipped.", fileCount(plan.copies.count), plan.skipped.count))
                List {
                    ForEach(plan.copies, id: \.target) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.target)
                            Text(item.priorChecksum == nil ? tr("Copy") : tr("Preserve damaged file and restore"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(Array(plan.skipped.enumerated()), id: \.offset) { _, reason in
                        Text(tr("Skipped · {0}", reason)).foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel(tr("Archive operation details"))
            }
            HStack {
                Spacer()
                Button(plan.copies.isEmpty ? tr("Close") : tr("Cancel"), action: close)
                    .keyboardShortcut(.cancelAction)
                if !plan.copies.isEmpty {
                    Button(copyActionTitle) {
                        pending = result
                        result = .loading(tr("Copying verified files…"))
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    private var copyActionTitle: String {
        switch request.action {
        case .repair, .bookRepair: tr("Restore Files")
        default: tr("Copy Files")
        }
    }

    private func fileCount(_ count: Int) -> String { count == 1 ? tr("1 file") : tr("{0} files", count) }

    private func bookCount(_ count: Int) -> String { count == 1 ? tr("1 book") : tr("{0} books", count) }

    private func footer(_ label: String) -> some View {
        HStack {
            Spacer()
            Button(label, action: close).keyboardShortcut(.cancelAction)
        }
    }

    private func close() { dismiss() }

    private func prepare() async {
        do {
            switch request.action {
            case .export(let checksums):
                let count = try await model.exportPortableArchive(checksums: checksums)
                result = .message(tr("Indexed {0}. Saved {1} in the archive.", bookCount(count), PortableArchive.indexName))
            case .open(let folder):
                let root = PortableArchive.normalizedRoot(folder)
                let books = try await model.readPortableArchive(in: root)
                result = .archive(root, books)
                selected = books.first?.id
            case .repair(let backup):
                result = .copy(try await model.portableBackupPlan(from: backup))
            case .player(let books, let destination):
                result = .copy(try await model.portablePlayerPlan(books, to: destination))
            case .bookDevice(let book, let copy, let destination):
                result = .copy(try await model.bookFileDevicePlan(book, copy: copy, destination: destination))
            case .bookRepair(let copy, let backup):
                result = .copy(try await model.bookFileRepairPlan(copy, backup: backup))
            }
        } catch is CancellationError {
            return
        } catch {
            result = .message(error.localizedDescription)
        }
    }

    private func apply(_ prepared: Result) async {
        do {
            switch prepared {
            case .archive(let root, let books):
                let count = try await model.attachPortableArchive(books, in: root)
                result = .message(tr("Opened the archive and linked {0} to the current account.", bookCount(count)))
            case .copy(let plan):
                let count = try await model.performPortableCopy(plan)
                result = .message(tr("Copied {0}.", fileCount(count)))
            default:
                return
            }
        } catch is CancellationError {
            return
        } catch {
            result = .message(error.localizedDescription)
        }
        pending = nil
    }

    private func openAudio(_ book: PortableArchiveBook, in root: URL) {
        for group in book.audio {
            let urls = group.files.compactMap { try? PortableArchive.file($0.path, in: root) }
            guard urls.count == group.files.count,
                  zip(urls, group.files).allSatisfy({ url, member in
                      PortableArchive.playableAudio.contains(url.pathExtension.lowercased()) &&
                          PortableArchive.revision(url)?.bytes == member.bytes
                  }), let first = urls.first else { continue }
            NSWorkspace.shared.open(first)
            return
        }
        let alert = NSAlert()
        alert.messageText = tr("This title has no complete playable copy.")
        alert.runModal()
    }
}
