import AppKit
import SwiftUI

struct LibraryView: View {
    @Environment(\.openWindow) private var openWindow
    @Bindable var model: WorkspaceModel
    let showsStatusBar: Bool
    @Binding var sort: LibrarySort
    @Binding var filters: LibraryFilters
    @AppStorage("LibraryColumnCustomization") private var columnCustomization: TableColumnCustomization<LibraryRow>
    @AppStorage(LibraryFilters.suggestionsPreferenceKey) private var showsFilterSuggestions = true
    @FocusState private var searchFocused: Bool
    @State private var search = ""
    @State private var showingSearch = false
    @State private var editingFilter: LibraryFilters.Field?
    @State private var organizationSheet: LibraryOrganizationSheet?
    @State private var showingCatalogChanges = false
    @State private var showingAllAccounts = false
    @State private var showingSignIn = false
    @State private var addingAccount = false
    @State private var showingImport = false

    var body: some View {
        let rows = model.canBrowse ? visibleRows : []
        let visibleBooks = rows.map(\.book)
        Group {
            if model.canBrowse {
                if model.readOnlyLibrary { Text(tr("Read-only library")).foregroundStyle(.secondary) }
                library(rows: rows)
                    .searchable(text: $search, isPresented: $showingSearch, prompt: tr("Search Library"))
                    .searchFocused($searchFocused)
            } else {
                ContentUnavailableView {
                    Label(tr("Your Audible Library"), systemImage: "books.vertical")
                } description: {
                    Text(tr("Sign in to see your audiobooks and choose what to download."))
                } actions: {
                    Button(tr("Sign In…")) { openSignIn(adding: false) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canSwitchAccounts)
                        .appHelp(tr("Connect your Audible account to load its library."))
                    Button(tr("Import Account…")) { showingImport = true }
                        .disabled(!model.canSwitchAccounts)
                        .appHelp(tr("Use a saved Audible CLI or OpenAudible sign-in to connect your account."))
                }
            }
        }
        #if HELP_SCREENSHOTS
        .onAppear {
            if let query = model.helpScreenshotSearch {
                search = query
                showingSearch = true
            }
        }
        #endif
        .sheet(isPresented: $showingSignIn) {
            AudibleSignInView(model: model, addingAccount: addingAccount)
        }
        .sheet(isPresented: $showingImport) {
            AudibleAccountImportView(model: model)
        }
        .sheet(item: $editingFilter) { field in
            LibraryTextFilterView(field: field, value: filters[field], suggestions: suggestions(for: field)) { filters[field] = $0 }
        }
        .sheet(item: $organizationSheet) { sheet in
            switch sheet {
            case .save(let account):
                LibrarySaveViewSheet(saved: model.libraryOrganization.savedViews(for: account)) { name in
                    let view = SavedLibraryView(name: name, search: search, sort: sort, filters: filters)
                    model.libraryOrganization.save(view, for: account)
                }
            case .manage(let account):
                LibraryManageViewsSheet(model: model, account: account)
            case .tags(let account, let books):
                LibraryTagsSheet(model: model, account: account, books: books)
            }
        }
        .sheet(isPresented: $showingCatalogChanges) { LibraryChangesView(model: model) }
        .sheet(isPresented: $showingAllAccounts) { AllAccountsLibraryView(model: model) }
        .toolbar {
            if model.signedIn {
                ToolbarItemGroup {
                    Button(tr("Refresh Library"), systemImage: "arrow.clockwise", action: refresh)
                        .disabled(!model.canRefreshLibrary)
                        .appHelp(tr("Fetch the latest information from your Audible library."))

                    Menu(tr(LibraryBrowseMenu.sort.rawValue), systemImage: "arrow.up.arrow.down") {
                        LibrarySortItems(actions: browseActions)
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityValue("\(sort.field.displayName), \(sort.field.orderName(sort.direction))")
                    .appHelp(tr("Choose how audiobooks are ordered. Open this menu with Shift–Command–S."))

                    Menu {
                        LibraryFilterItems(actions: browseActions)
                        Menu(tr("Saved Views")) { LibrarySavedViewItems(actions: browseActions) }
                    } label: {
                        Label(tr(LibraryBrowseMenu.filter.rawValue), systemImage: filters.isEmpty
                              ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityValue(filters.summary.formatted(.list(type: .and)))
                    .appHelp(tr("Narrow the library by book details or download status. Open this menu with Shift–Command–F."))

                    Menu(tr("Download"), systemImage: "arrow.down.to.line") {
                        LibraryDownloadActions(model: model, visibleBooks: visibleBooks)
                    }
                    .disabled(model.books.isEmpty || !(model.canRequestDownloads || model.canAddToDownloadQueue))
                    .labelStyle(.iconOnly)
                    .appHelp(tr("Choose which audiobooks to download and whether to review the batch settings first."))

                    Menu(tr("Library Actions"), systemImage: "ellipsis.circle") {
                        Button(tr("Library Status"), systemImage: "info.circle") { openWindow(id: "library-status") }
                            .appHelp(tr("See which books have saved audio, need a download, or are unavailable."))
                        ArchiveVerificationButton(model: model)
                        PortableArchiveCommands(model: model)
                        Button(tr("Library Changes…")) { showingCatalogChanges = true }
                            .disabled(model.currentCatalog == nil && !model.hasPendingDownloads)
                        Button(tr("Refresh All Accounts")) { Task { await model.refreshAllAccounts() } }
                            .disabled(!model.canSwitchAccounts)
                        LibraryVisibleExportMenu(model: model, books: visibleBooks)
                        Divider()
                        LibraryFolderActions(model: model)
                        let selection = model.selectedAudiobooks
                        if !selection.isEmpty {
                            Divider()
                            LibraryBookActions(model: model, books: selection, editTags: editTags, showsTitleRules: false)
                        }
                        if model.activeAudibleClient != nil {
                            Divider()
                            Button(tr("Audible Tools…"), systemImage: "wrench.and.screwdriver") {
                                openWindow(id: "audible-tools")
                            }
                            .appHelp(tr("Open the Wish List, catalogue search, and Audible account tools."))
                        }
                    }
                    .labelStyle(.iconOnly)
                    .appHelp(tr("Show file matching, saved audio, and other actions for this library."))
                }
            }
            if !model.accounts.isEmpty {
                ToolbarItem {
                    accountMenu
                }
            }
        }
        .focusedSceneValue(\.libraryWorkspaceActions, LibraryWorkspaceActions(
            find: {
                showingSearch = true
                searchFocused = true
            },
            signIn: { openSignIn(adding: model.signedIn) },
            importAccount: { showingImport = true },
            editTags: editTags,
            showChanges: { showingCatalogChanges = true },
            showAllAccounts: { showingAllAccounts = true },
            visibleBooks: visibleBooks
        ))
        .focusedSceneValue(\.libraryBrowseActions, model.signedIn ? browseActions : nil)
    }

    private var browseActions: LibraryBrowseActions {
        let account = model.activeAccountID
        return LibraryBrowseActions(
            field: $sort.field, direction: $sort.direction, filters: $filters,
            savedViews: account.map { model.libraryOrganization.savedViews(for: $0) } ?? [],
            tags: account.map { model.libraryOrganization.tags(for: $0) } ?? [],
            applyView: { view in
                search = view.search
                showingSearch = !view.search.isEmpty
                sort = view.sort
                filters = view.filters
            },
            saveView: { if let account { organizationSheet = .save(account) } },
            manageViews: { if let account { organizationSheet = .manage(account) } },
            editFilter: { editingFilter = $0 }
        )
    }

    private func editTags(_ books: [AudibleBook]) {
        if let account = model.activeAccountID, !books.isEmpty { organizationSheet = .tags(account, books) }
    }

    private func tags(for book: AudibleBook) -> [String] {
        guard let account = model.activeAccountID else { return [] }
        return model.libraryOrganization.tags(for: book.asin, account: account)
    }

    private var tableSortOrder: Binding<[KeyPathComparator<LibraryRow>]> {
        Binding {
            guard let column = sort.field.column else { return [] }
            return [KeyPathComparator(column, comparator: .localizedStandard, order: sort.direction.tableOrder)]
        } set: { order in
            guard let primary = order.first,
                  let field = LibrarySortField.allCases.first(where: { $0.column == primary.keyPath }) else { return }
            sort = LibrarySort(field: field, direction: primary.order == .forward ? .ascending : .descending)
        }
    }

    private var accountMenu: some View {
        Menu {
            Button(tr("All Accounts…")) { showingAllAccounts = true }
                .appHelp(tr("Find audiobooks across your saved account libraries."))
            Divider()
            ForEach(model.accounts) { account in
                Button {
                    Task { await model.switchAccount(to: account) }
                } label: {
                    if model.activeAccount?.id == account.id {
                        Label(account.name, systemImage: "checkmark")
                    } else {
                        Text(account.name)
                    }
                }
                .disabled(!model.canSwitchAccounts || model.activeAccount?.id == account.id)
                .appHelp(tr("Show the library for {0}.", account.name))
            }
            Divider()
            Button(tr("Add Account…")) { openSignIn(adding: true) }
                .disabled(!model.canSwitchAccounts)
                .appHelp(tr("Connect another Audible account."))
            Button(tr("Import Account…")) { showingImport = true }
                .disabled(!model.canSwitchAccounts)
                .appHelp(tr("Connect another account using a saved Audible CLI or OpenAudible sign-in."))
            SettingsLink { Label(tr("Settings…"), systemImage: "gearshape") }
                .appHelp(tr("Open DownAudible settings."))
            if model.signedIn {
                Button(tr("Sign Out"), action: model.signOut)
                    .disabled(!model.canRemoveAccounts)
                    .appHelp(tr("Clear the saved sign-in for the current Audible account."))
            }
        } label: {
            Label(model.activeAccount?.name ?? tr("Audible Accounts"), systemImage: "person.crop.circle")
        }
        .labelStyle(.iconOnly)
        .accessibilityLabel(tr("Audible Accounts"))
        .accessibilityValue(model.activeAccount?.name ?? "")
        .appHelp(tr("Switch accounts or manage the current Audible sign-in."))
    }

    private func library(rows: [LibraryRow]) -> some View {
        VStack(spacing: 0) {
            if model.currentCatalog != nil || model.currentCatalogFailure != nil || model.currentCatalogRetry != nil {
                LibraryCatalogStatusView(catalog: model.currentCatalog, failure: model.currentCatalogFailure,
                                         retry: model.currentCatalogRetry)
                Divider()
            }
            if !filters.isEmpty {
                activeFilters(rows: rows)
                Divider()
            }
            Table(
                rows, selection: $model.selectedBooks, sortOrder: tableSortOrder,
                columnCustomization: $columnCustomization
            ) {
                TableColumn(tr("Title"), value: \.title, comparator: .localizedStandard) { row in
                    titleCell(row)
                }
                .width(min: 128, ideal: 280)
                .customizationID("title")
                .disabledCustomizationBehavior(.visibility)
                TableColumn(tr("Author"), value: \.authors, comparator: .localizedStandard) { row in
                    Text(row.authors).appHelp(row.authors)
                }
                .width(min: 80, ideal: 144)
                .customizationID("author")
                .disabledCustomizationBehavior(.visibility)
                TableColumn(tr("Narrator"), value: \.narrators, comparator: .localizedStandard) { row in
                    Text(row.narrators).appHelp(row.narrators)
                }
                .width(min: 80, ideal: 144)
                .customizationID("narrator")
                .disabledCustomizationBehavior(.visibility)
                TableColumn(tr("Download Status"), value: \.statusLabel, comparator: .localizedStandard) { row in
                    Label(row.statusLabel, systemImage: row.statusSymbol)
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .appHelp(row.statusDetails)
                        .accessibilityRepresentation {
                            Text(row.spokenStatus)
                        }
                }
                .width(min: 124, ideal: 144, max: 180)
                .customizationID("downloadStatus")
                .disabledCustomizationBehavior(.visibility)
                if let rule = filters.visibility?.rule {
                    TableColumn(tr("Action")) { row in
                        Button(rule.undoLabel) { model.setTitleRule(rule, for: [row.book], enabled: false) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .accessibilityLabel("\(rule.undoLabel) \(row.title)")
                    }
                    .width(80)
                    .customizationID("titleVisibilityAction")
                    .disabledCustomizationBehavior(.visibility)
                }
            }
            .contextMenu(forSelectionType: AudibleBook.ID.self) { ids in
                let books = rows.filter { ids.contains($0.id) }.map(\.book)
                if !books.isEmpty {
                    if model.canAddToDownloadQueue {
                        Button(tr("Add to Queue…")) { model.reviewAddingToDownloadQueue(books) }
                            .disabled(model.downloadQueueAdditions(from: books).isEmpty)
                            .appHelp(tr("Add these audiobooks using the running batch’s destination and options."))
                    } else {
                        Button(tr("Download")) { model.requestSelectedDownloads(books) }
                            .disabled(!model.canRequestDownloads || model.eligibleDownloads(
                                books, includesAudio: model.downloadOptions.downloadAudio
                            ).isEmpty)
                            .appHelp(tr("Download these audiobooks using the saved settings."))
                        Button(tr("Download As…")) { model.requestDownloads(books, customizing: true) }
                            .disabled(!model.canRequestDownloads)
                            .appHelp(tr("Review the options before downloading these audiobooks."))
                    }
                    LibraryRestartAction(model: model, books: books)
                    Divider()
                    LibraryBookActions(model: model, books: books, editTags: editTags)
                }
            }
            .overlay {
                if rows.isEmpty { emptyLibrary }
            }
            .onChange(of: Set(rows.map(\.id)), initial: true) { _, visibleIDs in
                model.selectedBooks.formIntersection(visibleIDs)
            }

            if showsStatusBar {
                Divider()
                libraryStatus(visibleCount: rows.count)
            }
        }
    }

    @ViewBuilder
    private func titleCell(_ row: LibraryRow) -> some View {
        if model.hasTitleRule(.hidden, for: row.id) {
            Label(row.title, systemImage: "eye.slash")
                .accessibilityLabel(row.title)
                .accessibilityValue(tr("Hidden from Library"))
                .appHelp(tr("Hidden from Library"))
        } else {
            Text(row.title).appHelp(row.title)
        }
    }

    private func activeFilters(rows: [LibraryRow]) -> some View {
        let summary = filters.summary.formatted(.list(type: .and))
        return HStack(spacing: 8) {
            Label(summary, systemImage: "line.3.horizontal.decrease.circle.fill")
                .lineLimit(1)
                .appHelp(summary)
                .accessibilityLabel(tr("Active filters. {0}", summary))
            Spacer(minLength: 8)
            if let rule = filters.visibility?.rule {
                let selection = rows.filter { model.selectedBooks.contains($0.id) }.map(\.book)
                Button(tr("{0} Selected", rule.undoLabel)) { model.setTitleRule(rule, for: selection, enabled: false) }
                    .disabled(selection.isEmpty)
            }
            Button(tr("Clear Filters")) { filters = LibraryFilters() }
                .appHelp(tr("Show all books that match the search text."))
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var emptyLibrary: some View {
        if model.isRefreshing && model.books.isEmpty {
            ProgressView(tr("Loading your library…"))
                .controlSize(.regular)
                .appHelp(tr("DownAudible is fetching audiobook information from Audible."))
        } else if model.books.isEmpty, let error = model.libraryLoadError {
            ContentUnavailableView {
                Label(tr("Couldn’t load your library"), systemImage: "exclamationmark.circle")
            } description: {
                Text(error)
            } actions: {
                Button(tr("Retry"), action: refresh)
                    .appHelp(tr("Try to fetch the Audible library again."))
            }
        } else if model.books.isEmpty {
            ContentUnavailableView(tr("No Audiobooks"), systemImage: "books.vertical", description: Text(tr("Your library is empty.")))
        } else if model.visibleLibraryBooks.isEmpty && filters.visibility == nil {
            ContentUnavailableView {
                Label(tr("No Visible Audiobooks"), systemImage: "eye.slash")
            } description: {
                Text(tr("All titles in this library are hidden."))
            } actions: {
                Button(tr("Show Hidden Titles")) { filters.visibility = .hidden }
            }
        } else if !filters.isEmpty {
            ContentUnavailableView(tr("No Matching Audiobooks"), systemImage: "line.3.horizontal.decrease.circle", description: Text(tr("Change the filters or search to show more books.")))
        } else {
            ContentUnavailableView.search(text: search)
        }
    }

    private func libraryStatus(visibleCount: Int) -> some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    statusSummary(visibleCount: visibleCount)
                    Spacer(minLength: 12)
                    matchedFolder
                }
                VStack(alignment: .leading, spacing: 4) {
                    statusSummary(visibleCount: visibleCount)
                    matchedFolder
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(tr("Library Status"), systemImage: "info.circle") { openWindow(id: "library-status") }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .appHelp(tr("See which books need audio or already have a local copy."))
        }
        .foregroundStyle(.secondary)
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func statusSummary(visibleCount: Int) -> some View {
        HStack(spacing: 8) {
            if let activity {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                    .appHelp(tr("DownAudible is updating library or file information."))
                Text(activity)
            } else {
                let total = libraryBooksForVisibility.count
                if visibleCount == total {
                    Text(visibleCount == 1 ? tr("1 audiobook") : tr("{0} audiobooks", visibleCount.formatted()))
                } else {
                    Text(tr("{0} of {1} audiobooks", visibleCount.formatted(), total.formatted()))
                }
                Text("·").accessibilityHidden(true)
                Text(tr("{0} selected", model.selectedBooks.count.formatted()))
                Text("·").accessibilityHidden(true)
                let displayedIDs = Set(libraryBooksForVisibility.map(\.id))
                Text(tr("{0} to download", model.missingBooks.count { displayedIDs.contains($0.id) }.formatted()))
            }
        }
    }

    private var activity: String? {
        if model.isScanning { return tr("Matching audio files…") }
        if model.isRefreshing { return tr("Refreshing library…") }
        if model.isCheckingFiles { return tr("Checking saved files…") }
        return nil
    }

    @ViewBuilder
    private var matchedFolder: some View {
        if let folder = model.localMatches.directory {
            Label(folder.lastPathComponent, systemImage: "folder")
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityLabel(tr("Matched folder {0}", folder.lastPathComponent))
                .appHelp(folder.path(percentEncoded: false))
        }
    }

    private var visibleRows: [LibraryRow] {
        let rows = filters.rows(
            in: model.books, search: search, statusFor: model.downloadStatus, missingFiles: model.missingOutputFiles,
            tagsFor: tags, hasTitleRule: hasTitleRule
        )
        return sort.field.sorted(rows, direction: sort.direction)
    }

    private var libraryBooksForVisibility: [AudibleBook] {
        model.books.filter { filters.includesTitle($0, hasTitleRule: hasTitleRule) }
    }

    private func hasTitleRule(_ rule: LibraryTitlePreferences.Rule, _ book: AudibleBook) -> Bool {
        model.hasTitleRule(rule, for: book.id)
    }

    private func suggestions(for field: LibraryFilters.Field) -> LibraryFilterSuggestions? {
        guard showsFilterSuggestions else { return nil }
        let rows = filters.rows(in: model.books, search: search, excluding: field,
                                statusFor: model.downloadStatus, tagsFor: tags, hasTitleRule: hasTitleRule)
        return LibraryFilterSuggestions(field: field, books: rows.map(\.book))
    }

    private func refresh() {
        Task { await model.refresh() }
    }

    private func openSignIn(adding: Bool) {
        addingAccount = adding
        showingSignIn = true
    }
}

struct DownloadOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    let model: WorkspaceModel
    let request: DownloadRequest

    @State private var options: DownloadOptions
    @State private var conversion: ConversionPreferences
    @State private var preset: DownloadPresetChoice?
    @State private var directory: URL
    @State private var template: String
    @State private var rememberOptions = false

    init(model: WorkspaceModel, request: DownloadRequest) {
        self.model = model
        self.request = request
        var options = model.downloadOptions
        if request.requestsAudio { options.downloadAudio = true }
        _options = State(initialValue: options)
        _preset = State(initialValue: model.defaultDownloadPreset)
        _conversion = State(initialValue: model.conversionPreferences)
        _directory = State(initialValue: model.outputDirectory)
        _template = State(initialValue: model.folderTemplate)
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                form.padding(24)
                ScrollView { form.padding(24) }
            }
            Divider()
            HStack {
                Toggle(tr("Use as download defaults"), isOn: $rememberOptions)
                    .toggleStyle(.checkbox)
                    .appHelp(tr("Save these options and destination for future downloads."))
                Spacer()
                Button(tr("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appHelp(tr("Close this sheet without starting the batch."))
                Button(request.restartsIncomplete ? tr("Restart") : tr("Download"), action: startDownload)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canDownload)
                    .appHelp(tr("Start this batch using the displayed options."))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(width: 560)
        .frame(minHeight: 280, maxHeight: 640)
    }

    private var canDownload: Bool {
        layout.isValid && options.hasSelection && !eligibleBooks.isEmpty && model.canStartDownloads
            && (!options.makesConversion || conversion.configurationError == nil)
            && (!rememberOptions || conversion.presetError == nil)
            && (!options.makesConversion || !model.shelfSettings.autoUpload || conversion.uploadOutput != nil)
    }

    private var eligibleBooks: [AudibleBook] {
        model.eligibleDownloads(request.books, includesAudio: options.downloadAudio)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            if request.books.count == 1, let book = request.books.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(request.restartsIncomplete ? tr("Restart Download") : tr("Download Audiobook"))
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(book.title).foregroundStyle(.secondary)
                }
            } else {
                Text(request.restartsIncomplete
                     ? tr("Restart {0} Downloads", request.books.count.formatted())
                     : tr("Download {0} Audiobooks", request.books.count.formatted()))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
            }

            DownloadPresetControls(model: model, options: $options, conversion: $conversion,
                                   selection: $preset, requiresAudio: request.restartsIncomplete) {
                directory = model.outputDirectory
                template = model.folderTemplate
                rememberOptions = false
            }

            DownloadFileChoices(options: $options, conversion: $conversion, requiresAudio: request.restartsIncomplete)

            Text(tr("Select Use as download defaults to keep these choices for future downloads."))
                .font(.callout)
                .foregroundStyle(.secondary)
            if eligibleBooks.count < request.books.count {
                let count = request.books.count - eligibleBooks.count
                Text(count == 1 ? tr("One ignored title will be skipped.") : tr("{0} ignored titles will be skipped.", count.formatted()))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                DestinationPicker(directory: $directory)
                    .disabled(request.restartsIncomplete)
                LabeledContent(tr("Folder template")) {
                    TextField(tr("Folder template"), text: $template)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .appHelp(tr("Use book details and format tokens to arrange the files from this batch into folders."))
                }
                Text(tr("Use fields such as {format}, {author}, {title}, and {asin}. Separate folders with /."))
                    .font(.callout)
                    .foregroundStyle(.secondary)

                if !layout.isValid {
                    Label(tr("Check the folder and filename templates in Settings."), systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                } else if let book = eligibleBooks.first {
                    destinationPreview(for: book)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var layout: ArchiveLayout {
        ArchiveLayout(root: directory, template: template, filenameStyle: model.filenameStyle,
                      filenameLength: model.filenameLength, naming: model.outputNaming)
    }

    private func destinationPreview(for book: AudibleBook) -> some View {
        let preferredFormat = model.apiOptions.format == .aaxcOnly ? "aaxc" : "aax"
        let existingFormat = request.restartsIncomplete ? nil
            : model.previewSourceFormat(for: book, downloadingAudio: options.downloadAudio)
        let sourceFormat = existingFormat ?? preferredFormat
        let usesAudibleFilename = layout.naming.keepOriginalAAXFilename && sourceFormat == "aax" && existingFormat == nil
        return VStack(alignment: .leading, spacing: 4) {
            Text(tr("Example paths"))
                .font(.callout.bold())
            if options.savesOriginal, let path = previewPath(for: book, format: sourceFormat, folderOnly: usesAudibleFilename) {
                Text(path).appHelp(path)
                if usesAudibleFilename {
                    Text(tr("Uses Audible’s AAX filename when available."))
                        .font(.callout)
                        .lineLimit(nil)
                }
            }
            if options.makesConversion {
                ForEach(layout.conversionPreviews(for: ArchiveTitle(book), preferences: conversion,
                                                  chapterTitle: tr("First Chapter")), id: \.self) { path in
                    Text(path).appHelp(path)
                }
            }
            if !options.downloadAudio && options.hasSelection,
               let path = previewPath(for: book, format: existingFormat ?? "extras", folderOnly: true) {
                Text(path).appHelp(path)
            }
        }
        .font(.callout.monospaced())
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.top, 4)
    }

    private func previewPath(for book: AudibleBook, format: String, folderOnly: Bool = false) -> String? {
        layout.previewPath(for: ArchiveTitle(book), format: format, folderOnly: folderOnly)
    }

    private func startDownload() {
        guard canDownload else { return }
        model.startDownloads(for: eligibleBooks, options: options, restartsIncomplete: request.restartsIncomplete,
                             conversion: conversion, archiveLayout: layout, rememberOptions: rememberOptions, preset: preset)
        dismiss()
    }
}
