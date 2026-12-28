import SwiftUI

struct ArchiveReviewView: View {
    @Bindable var model: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State var rows: [ArchiveRow] = []
    @State private var selected = Set<String>()
    @State private var shelf = [String: String]()
    @State private var scope = "All books"
    @State private var title = ""
    @State private var query = ""
    @State private var rules = Set<String>()
    @State private var message = ""
    @State private var creating = false
    @State private var busy = false
    @State private var comparison: Task<Void, Never>?
    private let scopes = ["All books", "Incomplete", "No Longer Listed", "Missing on Audiobookshelf", "Different edition"]

    private var collections: [String: [String]] {
        guard let account = model.activeAccountID else { return [:] }
        return model.smartCollections[account] ?? [:]
    }

    private var visible: [ArchiveRow] {
        let filters = collections[scope] ?? []
        return rows.filter { row in
            guard query.isEmpty || row.title.localizedCaseInsensitiveContains(query) || row.asin.localizedCaseInsensitiveContains(query) else { return false }
            switch scope {
            case "Incomplete": return row.incomplete
            case "No Longer Listed": return row.retired
            case "Missing on Audiobookshelf": return shelf[row.id] == "Missing"
            case "Different edition": return shelf[row.id] == "Different edition"
            default: return filters.allSatisfy { row.matches($0) }
            }
        }
    }

    private var chosen: [ArchiveRow] { visible.filter { selected.contains($0.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Archive Completeness")).font(.title2.bold())
                Spacer()
                TextField(tr("Search title or ASIN"), text: $query).frame(width: 220)
            }
            HStack {
                Picker(tr("Show"), selection: $scope) {
                    ForEach(scopes + collections.keys.sorted(), id: \.self) { Text(scopes.contains($0) ? tr($0) : $0) }
                }
                Button(tr("New Smart Collection…")) { creating = true }
                Button(tr("Remove Collection")) {
                    if let id = model.activeAccountID { model.smartCollections[id]?[scope] = nil }
                    scope = scopes[0]
                }.disabled(collections[scope] == nil || model.readOnlyLibrary)
            }
            let filtered = visible
            Table(filtered, selection: $selected) {
                TableColumn(tr("Book")) { row in
                    VStack(alignment: .leading) {
                        Text(row.title)
                        Text(row.retired ? tr("No longer listed · {0}", row.removedOn ?? "") : row.asin).foregroundStyle(.secondary)
                    }
                }.width(min: 180)
                TableColumn(tr("Original")) { Text($0.original ? tr("Saved") : tr("Missing")) }.width(70)
                TableColumn(tr("Conversions")) { row in
                    Text(model.outputs.map { "\($0.label) · \(row.missing.contains($0.id) ? tr("Missing") : tr("Saved"))" }.joined(separator: "\n"))
                }.width(min: 180)
                TableColumn("PDF") { Text($0.pdf ? tr("Saved") : $0.hasPDF ? tr("Missing") : tr("None")) }.width(70)
                TableColumn("Audiobookshelf") { Text(tr(shelf[$0.id] ?? "Unchecked")) }.width(130)
            }.accessibilityLabel(tr("Archive copies"))
            Text(tr("{0} books. Estimated additional audio where duration is known, {1}.", filtered.count, Int64(filtered.reduce(0) { $0 + $1.estimatedBytes }).formatted(.byteCount(style: .file))))
            if !message.isEmpty { Text(message).textSelection(.enabled) }
            HStack {
                Button(tr("Complete Selected")) { complete(chosen) }.disabled(chosen.isEmpty || !model.canMaintain)
                Button(tr("Complete Archive…")) {
                    let pending = filtered.filter { $0.incomplete && !$0.retired && !$0.ignored }
                    let alert = NSAlert()
                    alert.messageText = tr("Check {0} incomplete books for missing copies?", pending.count)
                    alert.informativeText = tr("DownAudible uses local audio first. Missing originals and PDFs can require downloads.")
                    alert.addButton(withTitle: tr("Cancel"))
                    alert.addButton(withTitle: tr("Queue Missing Files"))
                    if alert.runModal() == .alertSecondButtonReturn { complete(pending) }
                }.disabled(filtered.isEmpty || !model.canMaintain)
                Button(tr("Book Files…")) {
                    if let book = model.archiveBooks.first(where: { $0.id == chosen.first?.id }) {
                        dismiss()
                        Task { await Task.yield(); model.manageBookFiles(book) }
                    }
                }.disabled(chosen.count != 1)
                Spacer()
                Button(tr("Compare Audiobookshelf")) { compare(filtered) }.disabled(model.shelfSettings.destination == nil || busy)
                Button(tr("Upload Missing…")) {
                    let ids = Set((chosen.isEmpty ? filtered : chosen).filter { shelf[$0.id] == "Missing" }.map(\.id))
                    let books = model.archiveBooks.filter { ids.contains($0.id) }
                    guard !books.isEmpty else { message = tr("Compare first. Select missing titles to upload."); return }
                    Task { await model.queueShelfBooks(books) }
                }.disabled(!shelf.values.contains("Missing") || busy || !model.canMaintain)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18).frame(minWidth: 900, idealWidth: 960, minHeight: 475, idealHeight: 590)
        .sheet(isPresented: $creating) { collectionEditor }
        .task {
            if !rows.isEmpty { return }
            busy = true
            defer { busy = false }
            do { rows = try await model.audit() }
            catch { message = error.localizedDescription }
        }
        .onDisappear { comparison?.cancel() }
    }

    private var collectionEditor: some View {
        VStack(alignment: .leading) {
            Text(tr("New Smart Collection")).font(.title2.bold())
            TextField(tr("Name"), text: $title)
            Text(tr("Match all selected conditions"))
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(ArchiveRow.rules, id: \.self) { rule in Toggle(tr(rule), isOn: include(rule)) }
                    ForEach(model.outputs, id: \.id) { choice in Toggle(tr("Missing {0}", choice.label), isOn: include(choice.id)) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(tr("Cancel")) { creating = false }.keyboardShortcut(.cancelAction)
                Spacer()
                let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                Button(tr("Save")) {
                    guard let id = model.activeAccountID else { return }
                    model.smartCollections[id, default: [:]][name] = rules.sorted()
                    scope = name
                    rules = []
                    title = ""
                    creating = false
                }.disabled(name.isEmpty || scopes.contains(name) || collections[name] != nil || rules.isEmpty || model.readOnlyLibrary)
                    .keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 430, height: 400)
    }

    private func include(_ id: String) -> Binding<Bool> {
        Binding(get: { rules.contains(id) }, set: { if $0 { rules.insert(id) } else { rules.remove(id) } })
    }

    private func complete(_ rows: [ArchiveRow]) {
        if model.complete(rows) > 0 { dismiss() }
        else { message = tr("No eligible missing copies. Check account access and the queue.") }
    }

    private func compare(_ rows: [ArchiveRow]) {
        guard let destination = model.shelfSettings.destination else { return }
        let ids = Set(rows.map(\.id))
        busy = true
        comparison = Task {
            defer { busy = false }
            do {
                guard let token = try ShelfCredentials.read(destination.server) else { throw ShelfError.token }
                let client = try ShelfClient(server: destination.server, token: token)
                var count = 0
                for book in model.archiveBooks where ids.contains(book.id) {
                    try Task.checkCancellation()
                    let candidate = ShelfBook(asin: book.id, title: book.title, authors: book.authors, series: book.series,
                                              audio: [], cover: nil, pdf: nil)
                    do { shelf[book.id] = try await client.contains(candidate, in: destination.library) ? "Saved" : "Missing" }
                    catch ShelfError.editionConflict { shelf[book.id] = "Different edition" }
                    count += 1
                    message = tr("Checked {0} of {1} books.", count, ids.count)
                }
            } catch { message = error.localizedDescription }
        }
    }
}
