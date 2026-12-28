import AppKit
import SwiftUI

struct AudibleWishlistView: View {
    let client: AudibleClient

    @FocusState private var filterFocused: Bool
    @State private var books: [AudibleBook] = []
    @State private var search = ""
    @State private var selection: Set<String> = []
    @State private var work: Task<Void, Never>?
    @State private var loading = false
    @State private var hasLoaded = false
    @State private var issue: String?
    @State private var showingCatalog = false
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                TextField(tr("Filter Wish List"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($filterFocused)
                    .appHelp(tr("Show wish list titles that match a title, author, series or ASIN."))
                Button(tr("Refresh"), systemImage: "arrow.clockwise") {
                    run { try await load() }
                }
                .keyboardShortcut("r", modifiers: [.control, .shift])
                .disabled(isBusy)
                .appHelp(tr("Fetch this account’s latest wish list from Audible."))
                if isBusy && hasLoaded {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(tr("Working on the wish list"))
                        .appHelp(tr("The Wish List is being updated."))
                }
            }
            AudibleCatalogTable(books: visibleBooks, selection: $selection)
                .overlay {
                    if loading && !hasLoaded {
                        ProgressView(tr("Loading Wish List"))
                            .appHelp(tr("DownAudible is fetching your Wish List from Audible."))
                    } else if hasLoaded && visibleBooks.isEmpty && issue == nil {
                        if search.isEmpty {
                            ContentUnavailableView(tr("Your Wish List Is Empty"), systemImage: "bookmark")
                        } else {
                            ContentUnavailableView.search(text: search)
                        }
                    }
                }
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(tr("Add Titles…"), systemImage: "plus") { showingCatalog = true }
                    .keyboardShortcut("a", modifiers: [.control, .shift])
                    .disabled(isBusy)
                    .appHelp(tr("Search the Audible catalogue for titles to add to the wish list."))
                Button(tr("Remove"), systemImage: "minus") { confirmingRemoval = true }
                    .keyboardShortcut(.delete, modifiers: [.control, .shift])
                    .disabled(selection.isEmpty || isBusy)
                    .appHelp(tr("Review removing the selected titles from this account’s wish list."))
                Spacer()
                Menu(tr("Export"), systemImage: "square.and.arrow.up") {
                    WishlistExportActions(state: exportState)
                }
                .disabled(!exportState.canExport)
                .appHelp(tr("Choose a file format for exporting the complete wish list."))
            }
        }
        .focusedSceneValue(\.wishListCommands, exportState)
        .padding(12)
        .task {
            do {
                try await load()
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
        .onDisappear { work?.cancel() }
        .onChange(of: search) {
            selection.formIntersection(visibleBooks.map(\.asin))
        }
        .sheet(isPresented: $showingCatalog) {
            AudibleCatalogSearchView(client: client, existing: Set(books.map(\.asin))) { added in
                update(added, removing: false)
            }
        }
        .confirmationDialog(tr("Remove selected titles from your wish list?"), isPresented: $confirmingRemoval) {
            Button(tr("Remove"), role: .destructive) { update(selection, removing: true) }
                .appHelp(tr("Remove the selected titles from this account’s Audible wish list."))
        }
    }

    private var visibleBooks: [AudibleBook] {
        guard !search.isEmpty else { return books }
        return books.filter {
            $0.title.localizedStandardContains(search)
                || $0.asin.localizedStandardContains(search)
                || $0.authors.contains { $0.localizedStandardContains(search) }
                || ($0.series?.localizedStandardContains(search) ?? false)
        }
    }

    private var isBusy: Bool { loading || work != nil }

    private var exportState: WishlistExportState {
        WishlistExportState(canExport: !books.isEmpty && !isBusy, export: export, find: { filterFocused = true })
    }

    private func load() async throws {
        loading = true
        issue = nil
        defer { loading = false }
        let loaded = try await client.wishlist()
        try Task.checkCancellation()
        books = loaded.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        selection.formIntersection(visibleBooks.map(\.asin))
        hasLoaded = true
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        issue = nil
        work = Task {
            defer { work = nil }
            do {
                try await action()
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    private func update(_ asins: Set<String>, removing: Bool) {
        guard !asins.isEmpty else { return }
        run {
            let failed = try await (removing
                ? client.removeFromWishlist(asins.sorted())
                : client.addToWishlist(asins.sorted()))
            var problems: [String] = []
            if !failed.isEmpty {
                let action = removing ? "remove" : "add"
                let titles = failed.count == 1 ? tr("the selected title") : tr("{0} selected titles", failed.count)
                problems.append(tr("Couldn’t {0} {1}.", action, titles))
                problems += Set(failed.values.map(\.localizedDescription)).sorted()
            }
            do {
                try await load()
            } catch {
                try Task.checkCancellation()
                problems.append(tr("Couldn’t refresh the Wish List. {0}", error.localizedDescription))
            }
            issue = problems.isEmpty ? nil : problems.joined(separator: " ")
        }
    }

    private func export(as format: LibraryExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        panel.nameFieldStringValue = "wishlist.\(format.rawValue)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let items = books
        run { try await format.write(items, to: destination, wishlist: true) }
    }
}

extension FocusedValues {
    @Entry fileprivate var wishListCommands: WishlistExportState?
}

struct WishlistExportCommands: View {
    @FocusedValue(\.wishListCommands) private var state

    var body: some View {
        if let state {
            Button(tr("Find in Wish List"), action: state.find)
                .keyboardShortcut("f")
                .appHelp(tr("Move keyboard focus to the Wish List filter."))
            Menu(tr("Export Wish List")) {
                WishlistExportActions(state: state, inMenuBar: true)
            }
            .disabled(!state.canExport)
            .appHelp(tr("Choose a file format for exporting the complete wish list."))
        }
    }
}

private struct WishlistExportState {
    let canExport: Bool
    let export: (LibraryExportFormat) -> Void
    let find: () -> Void
}

private struct WishlistExportActions: View {
    let state: WishlistExportState
    var inMenuBar = false

    var body: some View {
        ForEach(LibraryExportFormat.allCases) { format in
            Button(format.rawValue.uppercased()) { state.export(format) }
                .keyboardShortcut(inMenuBar ? shortcut(for: format).map { KeyboardShortcut($0, modifiers: [.control, .shift]) } : nil)
                .disabled(!state.canExport)
                .appHelp(tr("Save the complete wish list as {0}.", format.rawValue.uppercased()))
        }
    }

    private func shortcut(for format: LibraryExportFormat) -> KeyEquivalent? {
        switch format {
        case .json: "j"
        case .csv: "g"
        case .tsv: "t"
        case .xlsx: nil
        }
    }
}

private struct AudibleCatalogSearchView: View {
    let client: AudibleClient
    let existing: Set<String>
    let add: (Set<String>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var books: [AudibleBook] = []
    @State private var selection: Set<String> = []
    @State private var issue: String?
    @State private var hasSearched = false
    @State private var work: Task<Void, Never>?

    #if HELP_SCREENSHOTS
    init(client: AudibleClient, existing: Set<String>, demoResults: [AudibleBook] = [], add: @escaping (Set<String>) -> Void) {
        self.client = client
        self.existing = existing
        self.add = add
        _query = State(initialValue: tr("Demo Book"))
        _books = State(initialValue: demoResults)
        _selection = State(initialValue: Set(demoResults.prefix(1).map(\.id)))
        _hasSearched = State(initialValue: true)
    }
    #endif

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                TextField(tr("Title or ASIN"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(search)
                    .appHelp(tr("Enter a book title or its Audible identifier to search the catalogue."))
                Button(tr("Search"), systemImage: "magnifyingglass", action: search)
                    .keyboardShortcut("f", modifiers: [.control, .shift])
                    .disabled(!canSearch)
                    .appHelp(tr("Find matching Audible titles that you haven’t already added to the wish list."))
            }
            AudibleCatalogTable(books: books, selection: $selection)
                .overlay {
                    if work != nil {
                        ProgressView(tr("Searching Audible"))
                            .appHelp(tr("Audible is searching its catalogue."))
                    } else if books.isEmpty && hasSearched && issue == nil {
                        ContentUnavailableView(
                            tr("No New Titles Found"), systemImage: "magnifyingglass",
                            description: Text(tr("Try a different title or ASIN."))
                        )
                    }
                }
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appHelp(tr("Close the catalogue search without adding titles."))
                Button(tr("Add to Wish List")) {
                    add(selection)
                    dismiss()
                }
                .keyboardShortcut("a", modifiers: [.control, .shift])
                .disabled(selection.isEmpty || work != nil)
                .appHelp(tr("Add the selected search results to this account’s wish list."))
            }
        }
        .padding(16)
        .frame(minWidth: 512, idealWidth: 600, minHeight: 320, idealHeight: 400)
        .onDisappear { work?.cancel() }
    }

    private var canSearch: Bool {
        work == nil && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func search() {
        guard canSearch else { return }
        issue = nil
        books = []
        selection = []
        let requested = query
        work = Task {
            defer { work = nil }
            do {
                let found = try await client.searchCatalog(requested)
                try Task.checkCancellation()
                books = found.filter { !existing.contains($0.asin) }
                hasSearched = true
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}

#if HELP_SCREENSHOTS
@MainActor func demoAudibleCatalogue(client: AudibleClient, books: [AudibleBook]) -> some View {
    AudibleCatalogSearchView(client: client, existing: [], demoResults: books) { _ in }
}
#endif

private struct AudibleCatalogTable: View {
    let books: [AudibleBook]
    @Binding var selection: Set<String>

    var body: some View {
        Table(books, selection: $selection) {
            TableColumn(tr("Title")) { book in
                Text(book.title).appHelp(book.title)
            }
            .width(min: 140, ideal: 148)
            TableColumn(tr("Author")) { book in
                let authors = book.authors.formatted(.list(type: .and))
                Text(authors).appHelp(authors)
            }
            .width(min: 84, ideal: 92)
            TableColumn(tr("Series")) { book in
                Text(book.series ?? "").appHelp(book.series ?? "")
            }
            .width(min: 60, ideal: 64)
            TableColumn("ASIN") { book in
                Text(book.asin).appHelp(tr("Audible identifies this edition as {0}.", book.asin))
            }
            .width(min: 78, ideal: 82)
        }
    }
}
