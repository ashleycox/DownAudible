import SwiftUI

// The order and content here apply to both Settings and the setup assistant.
enum SettingsPane: CaseIterable, Identifiable {
    case general, accounts, library, downloads, conversion, files, jobs, notifications, audiobookshelf, automation, storage

    var id: Self { self }

    var title: String {
        switch self {
        case .general: tr("General")
        case .accounts: tr("Accounts")
        case .library: tr("Library")
        case .downloads: tr("Downloads")
        case .conversion: tr("Conversion")
        case .files: tr("Files")
        case .jobs: tr("Jobs")
        case .automation: tr("Automation")
        case .storage: tr("Storage")
        case .notifications: tr("Notifications")
        case .audiobookshelf: "Audiobookshelf"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .accounts: "person.crop.circle"
        case .library: "books.vertical"
        case .downloads: "arrow.down.to.line"
        case .conversion: "waveform"
        case .files: "folder"
        case .jobs: "list.bullet.rectangle"
        case .automation: "clock"
        case .storage: "internaldrive"
        case .notifications: "bell"
        case .audiobookshelf: "server.rack"
        }
    }

    var helpTag: String {
        switch self {
        case .general: tr("Change update and interface preferences.")
        case .accounts: tr("Manage the Audible accounts connected to DownAudible.")
        case .library: tr("Choose which books to load and how library filters behave.")
        case .downloads: tr("Choose audio quality, original files, and what to save with a download.")
        case .conversion: tr("Choose the format, chapters, and audio settings for converted files.")
        case .files: tr("Choose where and how DownAudible names saved files.")
        case .jobs: tr("Set transfer speed, progress, and logging.")
        case .automation: tr("Schedule downloads and conversions.")
        case .storage: tr("Review space and clean up old or duplicate files.")
        case .notifications: tr("Check macOS permissions and choose how DownAudible announces transfer results.")
        case .audiobookshelf: tr("Connect your Audiobookshelf server and choose what to upload.")
        }
    }

    @MainActor @ViewBuilder
    func content(for model: WorkspaceModel, softwareUpdater: SoftwareUpdater) -> some View {
        @Bindable var model = model
        switch self {
        case .general:
            GeneralPreferencesView(model: model, softwareUpdater: softwareUpdater)
        case .accounts:
            AccountPreferencesView(model: model)
        case .library:
            LibraryPreferencesView(model: model)
        case .downloads:
            DownloadPreferencesView(model: model)
        case .conversion:
            Form {
                ConversionPreferencesView(preferences: $model.conversionPreferences)
            }
            .formStyle(.grouped)
        case .files:
            FilePreferencesView(model: model)
        case .jobs:
            JobPreferencesView(model: model)
        case .automation:
            AutomationPreferencesView(model: model)
        case .storage:
            StoragePreferencesView(model: model)
        case .notifications:
            TransferFeedbackSettingsView(model: model)
        case .audiobookshelf:
            AudiobookshelfPreferencesView(model: model)
        }
    }
}

struct PreferencesView: View {
    let model: WorkspaceModel
    let softwareUpdater: SoftwareUpdater
    @State private var selection: SettingsPane

    init(model: WorkspaceModel, softwareUpdater: SoftwareUpdater, selection: SettingsPane = .general) {
        self.model = model
        self.softwareUpdater = softwareUpdater
        _selection = State(initialValue: selection)
    }

    var body: some View {
        HStack(spacing: 0) {
            List(SettingsPane.allCases, selection: Binding<SettingsPane?>(
                get: { selection }, set: { if let pane = $0 { selection = pane } }
            )) { pane in
                Label(pane.title, systemImage: pane.systemImage)
                    .appHelp(pane.helpTag)
                    .tag(pane)
            }
            .listStyle(.sidebar)
            .accessibilityLabel(tr("Settings pages"))
            .frame(width: 186)
            Divider()
            selection.content(for: model, softwareUpdater: softwareUpdater)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(selection)
        }
        .frame(minWidth: 820, idealWidth: 908, minHeight: 560, idealHeight: 625)
    }
}

private struct LibraryPreferencesView: View {
    @Bindable var model: WorkspaceModel
    @AppStorage(LibraryFilters.suggestionsPreferenceKey) private var showsFilterSuggestions = true

    var body: some View {
        Form {
            Section(tr("Library")) {
                Picker(tr("Podcasts"), selection: $model.apiOptions.podcasts) {
                    ForEach(AudiblePodcastMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .appHelp(tr("Hide podcasts or include podcast series or individual episodes when loading the library."))
                Toggle(isOn: $model.backgroundLibraryRefresh) {
                    Text(tr("Refresh libraries automatically")).appHelp(refreshHelp)
                }
                .appHelp(refreshHelp)
                .accessibilityHint(Text(refreshHelp))
                Text(refreshHelp).foregroundStyle(.secondary)
                NumberPreference(tr("Library titles per request"), value: $model.apiOptions.pageSize, range: 10...1_000,
                                 help: tr("Set the maximum number of library titles requested from Audible at a time."))
                Text(tr("DownAudible requests more batches automatically until it has loaded all titles that match your library settings."))
                    .foregroundStyle(.secondary)
            }

            Section(tr("Purchase date")) {
                PurchaseDateOption(title: tr("Purchased on or after"), date: $model.apiOptions.purchaseStart,
                                   help: tr("Include purchases starting on this date."))
                PurchaseDateOption(title: tr("Purchased on or before"), date: $model.apiOptions.purchaseEnd,
                                   help: tr("Include purchases through the end of this date."))
                if reversedDateRange {
                    Label(tr("Choose an end date on or after the start date."), systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Text(tr("Refresh the library to apply these settings."))
                    .foregroundStyle(.secondary)
                Button(tr("Refresh Library")) { Task { await model.refresh() } }
                    .keyboardShortcut("r", modifiers: [.control, .shift])
                    .disabled(!model.signedIn || !model.canSwitchAccounts || reversedDateRange)
                    .appHelp(tr("Reload your Audible library using the options above."))
            }

            Section(tr("Browsing")) {
                Toggle(tr("Suggest filter values as you type"), isOn: $showsFilterSuggestions)
                    .appHelp(tr("Offer matching titles, authors, and other values from the current library in filter fields."))
            }
        }
        .formStyle(.grouped)
    }

    private let refreshHelp = tr("Check Audible when opening a library or switching accounts, then every 30 minutes while transfers are idle.")

    private var reversedDateRange: Bool {
        guard let start = model.apiOptions.purchaseStart, let end = model.apiOptions.purchaseEnd else { return false }
        return Calendar.current.startOfDay(for: start) > Calendar.current.startOfDay(for: end)
    }
}

private struct PurchaseDateOption: View {
    let title: String
    @Binding var date: Date?
    let help: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                dateToggle
                Spacer(minLength: 8)
                datePicker
            }
            VStack(alignment: .leading, spacing: 8) {
                dateToggle
                datePicker
            }
        }
    }

    private var dateToggle: some View {
        Toggle(title, isOn: enabled)
            .toggleStyle(.checkbox)
            .appHelp(help)
    }

    @ViewBuilder private var datePicker: some View {
        if date != nil {
            DatePicker(title, selection: selectedDate, displayedComponents: .date)
                .labelsHidden()
                .appHelp(help)
        }
    }

    private var enabled: Binding<Bool> {
        Binding {
            date != nil
        } set: { enabled in
            date = enabled ? (date ?? .now) : nil
        }
    }

    private var selectedDate: Binding<Date> {
        Binding { date ?? .now } set: { date = $0 }
    }
}

private struct DownloadPreferencesView: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        Form {
            Section(tr("Download presets")) {
                LabeledContent(tr("Default preset"), value: model.defaultDownloadPreset?.name(in: model.downloadPresets) ?? tr("Custom settings"))
                DownloadPresetControls(model: model, options: $model.downloadOptions, conversion: $model.conversionPreferences,
                                       selection: $model.defaultDownloadPreset, requiresAudio: false)
                if !model.downloadOptions.hasSelection {
                    Text(tr("Choose audio or at least one companion file.")).foregroundStyle(.secondary)
                } else if let error = model.conversionPreferences.presetError {
                    Text(error).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle(tr("Download audio"), isOn: $model.downloadOptions.downloadAudio)
                    .appHelp(tr("Save audiobook audio. Turn this off to download only the additional files you select."))
                Picker(tr("Audible source format"), selection: $model.apiOptions.format) {
                    ForEach(AudibleDownloadFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .disabled(!model.downloadOptions.downloadAudio)
                .appHelp(tr("Auto compares available sources for each book at the selected quality."))
                Picker(tr("Download quality"), selection: $model.apiOptions.quality) {
                    ForEach(AudibleQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
                .disabled(!model.downloadOptions.downloadAudio)
                .appHelp(tr("Choose the audio quality DownAudible requests from Audible."))
                Toggle(tr("Prefer whole-book downloads"), isOn: $model.apiOptions.prefersWholeBookDownloads)
                    .disabled(!model.downloadOptions.downloadAudio)
                    .appHelp(tr("Ask for the whole book before requesting individual parts."))
                Toggle(tr("Convert downloads to {0}", model.conversionPreferences.formats), isOn: $model.downloadOptions.convert)
                    .disabled(!model.downloadOptions.downloadAudio)
                    .appHelp(tr("Convert downloaded audio using the current Conversion settings."))
                Toggle(tr("Keep the original after conversion"), isOn: $model.downloadOptions.keepOriginal)
                    .disabled(!model.downloadOptions.downloadAudio || !model.downloadOptions.convert)
                    .appHelp(tr("Save the original Audible audio alongside the converted copy."))
            } header: {
                Text(tr("Audio"))
            } footer: {
                Text(tr("Edit all outputs in Conversion settings. Changing these options leaves your saved presets intact."))
            }

            Section(tr("Additional files")) {
                Toggle(tr("Download companion PDFs"), isOn: $model.downloadOptions.downloadPDF)
                    .appHelp(tr("Save any PDF that Audible supplies with the book."))
                Toggle(tr("Save cover images"), isOn: $model.downloadOptions.downloadCover)
                    .appHelp(tr("Save cover art as a separate image file."))
                Toggle(tr("Save chapters as JSON"), isOn: $model.downloadOptions.downloadChapters)
                    .appHelp(tr("Save Audible’s chapter list as a separate JSON file."))
                Picker(tr("Chapter file layout"), selection: $model.apiOptions.chapterStyle) {
                    ForEach(AudibleChapterStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .disabled(!model.downloadOptions.downloadChapters)
                .appHelp(tr("Choose whether the chapter JSON has a flat list or nested chapter groups."))
                Toggle(tr("Save annotations as JSON"), isOn: $model.downloadOptions.downloadAnnotations)
                    .appHelp(tr("Save the account’s notes and bookmarks for the book as JSON."))
            }

            Section(tr("Cover sizes")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), alignment: .leading)], spacing: 8) {
                    ForEach(AudibleAPIOptions.availableCoverSizes, id: \.self) { size in
                        Toggle(isOn: selectedCoverSize(size)) {
                            Text("\(size, format: .number.grouping(.never)) px")
                        }
                        .toggleStyle(.checkbox)
                        .appHelp(tr("Request a cover image at this size."))
                    }
                }
                Text(tr("Leave the sizes unchecked to use the largest cover Audible provides."))
                    .foregroundStyle(.secondary)
                Button(tr("Use Largest Available")) { model.apiOptions.coverSizes = [] }
                    .keyboardShortcut("l", modifiers: [.control, .shift])
                    .disabled(model.apiOptions.coverSizes.isEmpty)
                    .appHelp(tr("Clear specific cover sizes so Audible supplies its largest available image."))
            }

            Section(tr("Apple Books")) {
                Picker(tr("Add after saving"), selection: $model.appleBooksDestination) {
                    ForEach(AppleBooksDestination.allCases) { destination in
                        Text(destination.displayName).tag(destination)
                    }
                }
                .appHelp(tr("Choose which newly saved audio to send to Apple Books."))
                if model.appleBooksDestination == .m4b && !model.conversionPreferences.outputs.contains(where: { $0.format == .m4b }) {
                    Text(tr("Choose M4B in Conversion to send converted files to Apple Books."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func selectedCoverSize(_ size: Int) -> Binding<Bool> {
        Binding {
            model.apiOptions.coverSizes.contains(size)
        } set: { selected in
            var sizes = Set(model.apiOptions.coverSizes)
            if selected { sizes.insert(size) } else { sizes.remove(size) }
            model.apiOptions.coverSizes = sizes.sorted()
        }
    }
}

private struct FilePreferencesView: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        Form {
            Section(tr("Destination")) {
                DestinationPicker(directory: Binding(get: { model.outputDirectory }, set: { folder in
                    Task { await model.changeDestination(folder) }
                }))
                RescanFilesButton(model: model)
                Toggle(tr("Keep library data with audiobooks"), isOn: Binding(
                    get: { model.keepLibraryTogether }, set: { enabled in Task { await model.setLibraryStorage(enabled) } }
                ))
                .appHelp(tr("Keep a portable catalogue and file records in the DownAudible Library folder. Sign-ins stay on this Mac."))
                .disabled(model.readOnlyLibrary || model.isTransferring || model.accountBusy)
                TextField(tr("Folder template"), text: $model.folderTemplate)
                    .font(.body.monospaced())
                    .appHelp(tr("Arrange exported files into folders using the tokens shown in the template preview."))
                Text(tr("Separate folders with /."))
                    .foregroundStyle(.secondary)
                Button(tr("Restore Default Template")) {
                    model.folderTemplate = ArchiveLayout.defaultTemplate
                }
                .keyboardShortcut("d", modifiers: [.control, .shift])
                .disabled(model.folderTemplate == ArchiveLayout.defaultTemplate)
                .appHelp(tr("Reset the folder template to DownAudible’s default."))
            }

            Section(tr("Convert Files")) {
                Toggle(tr("Save output beside the source file"), isOn: $model.outputNaming.saveBesideSource)
                    .appHelp(tr("Use each source folder instead of the archive and folder template."))
                Toggle(tr("Keep the source filename"), isOn: $model.outputNaming.keepSourceFilename)
                    .appHelp(tr("Use the source name with the new extension and add numbers for separate chapters."))
            }

            Section(tr("Filenames")) {
                Toggle(tr("Keep Audible’s AAX filename"), isOn: $model.outputNaming.keepOriginalAAXFilename)
                    .appHelp(tr("Keep the original filename supplied by Audible for a new AAX download."))
                Text(tr("Use the filename supplied by Audible when saving a new AAX download."))
                    .foregroundStyle(.secondary)
                TextField(tr("Filename template"), text: $model.outputNaming.filenameTemplate,
                          prompt: Text(tr("Use the filename style")))
                    .font(.body.monospaced())
                    .appHelp(tr("Use book details and other template tokens in saved filenames."))
                TextField(tr("Chapter filename template"), text: $model.outputNaming.chapterFilenameTemplate)
                    .font(.body.monospaced())
                    .appHelp(tr("Name each exported chapter file using tokens such as chapter number and chapter title."))
                Picker(tr("Name files by"), selection: $model.filenameStyle) {
                    ForEach(FilenameStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .appHelp(tr("Choose what appears in a filename when a filename template is empty."))
                NumberPreference(tr("Maximum filename length"), value: $model.filenameLength, range: 40...230, unit: tr("bytes"),
                                 help: tr("Limit the number of bytes used for each saved filename."))
                Picker(tr("Spaces"), selection: $model.outputNaming.whitespace) {
                    ForEach(NamingWhitespace.allCases) { rule in
                        Text(rule.displayName).tag(rule)
                    }
                }
                .appHelp(tr("Keep spaces in filenames or replace them with the selected separator."))
                Picker(tr("Letter case"), selection: $model.outputNaming.letterCase) {
                    ForEach(NamingLetterCase.allCases) { rule in
                        Text(rule.displayName).tag(rule)
                    }
                }
                .appHelp(tr("Keep the original letter case or change it for saved filenames."))
                Toggle(tr("Use ASCII characters"), isOn: $model.outputNaming.transliterate)
                    .appHelp(tr("Use basic Latin characters in saved names for compatibility with more devices."))
                Picker(tr("If a file is already saved"), selection: $model.transferPreferences.existingFiles) {
                    ForEach(ExistingFiles.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .appHelp(tr("Reuse a saved file when possible or create a new copy with a distinct name."))
            }

            Section(tr("Template preview")) {
                let paths = examplePaths
                if !paths.isEmpty {
                    let path = paths.joined(separator: "\n")
                    Text(path)
                        .monospaced()
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .appHelp(tr("This is an example path built from the current folder and filename options."))
                } else {
                    Label(tr("Check the folder and filename templates."), systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
                Text(ArchiveLayout.tokens.map { "{\($0)}" }.joined(separator: "  "))
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .appHelp(tr("Copy tokens from this list into your folder or filename templates."))
            }
        }
        .formStyle(.grouped)
    }

    private var examplePaths: [String] {
        let book = ArchiveTitle(title: "My Great Book", author: "Annie Reader", asin: "B001EXAMPLE", metadata: [
            "subtitle": "A Memoir", "authors": "Annie Reader", "narrator": "Ella Day", "narrators": "Ella Day",
            "series": "Village Stories", "seriesNumber": "2", "publisher": "Square Press", "year": "2026", "language": "English"
        ])
        return model.layout.conversionPreviews(for: book, preferences: model.conversionPreferences,
                                                chapterTitle: "The Beginning")
    }
}

private struct JobPreferencesView: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        Form {
            Section(tr("Concurrency")) {
                NumberPreference(tr("Simultaneous downloads"), value: $model.transferPreferences.jobLimit, range: 1...12,
                                 help: tr("Limit how many download jobs can run at once."))
                NumberPreference(tr("Simultaneous conversions"), value: $model.transferPreferences.conversionJobLimit, range: 1...12,
                                 help: tr("Limit how many audio conversions can run at once."))
            }

            Section(tr("Network")) {
                NumberPreference(tr("Request timeout"), value: $model.apiOptions.timeout, range: 0...600, step: 5, unit: tr("seconds"),
                                 help: tr("Set how long to wait for a network request. Set 0 to turn off the timeout."))
                DownloadBandwidthPicker(bytesPerSecond: $model.apiOptions.bytesPerSecond)
                Text(tr("Enter 0 seconds to turn off the request timeout."))
                    .foregroundStyle(.secondary)
            }

            Section(tr("Download pacing")) {
                Picker(tr("Daily download limit"), selection: $model.downloadPacing.scope) {
                    ForEach(DownloadPacing.Scope.allCases) { scope in Text(scope.label).tag(scope) }
                }
                .appHelp(tr("Limit successful audio downloads over a rolling 24 hours."))
                if model.downloadPacing.scope != .off {
                    NumberPreference(tr("Download limit"), value: $model.downloadPacing.limit, range: 1...100_000,
                                     help: tr("Set how many books or how much audio data to download in 24 hours."))
                    Picker(tr("Unit"), selection: $model.downloadPacing.unit) {
                        ForEach(DownloadPacing.Unit.allCases) { unit in Text(unit.label).tag(unit) }
                    }
                }
            }

            Section(tr("Batch behavior")) {
                Toggle(tr("Continue after a job fails"), isOn: $model.transferPreferences.continueAfterError)
                    .appHelp(tr("Start the jobs still waiting in the batch after one job fails."))
                Toggle(tr("Show detailed transfer progress"), isOn: $model.transferPreferences.showProgress)
                    .appHelp(tr("Show progress bars for each running job and for the batch."))
            }

            Section(tr("Transfer log")) {
                Picker(tr("Log"), selection: $model.transferPreferences.logLevel) {
                    ForEach(TransferLogLevel.allCases) { level in
                        Text(level.displayName).tag(level)
                    }
                }
                .appHelp(tr("Choose whether the text log records failures, all results, or nothing."))
                if model.transferPreferences.logLevel != .off {
                    LabeledContent(tr("Log file")) {
                        HStack(spacing: 8) {
                            Text(logFile.path(percentEncoded: false))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .appHelp(logFile.path(percentEncoded: false))
                            Button(tr("Choose…"), action: model.chooseLogFile)
                                .keyboardShortcut("g", modifiers: [.control, .shift])
                                .accessibilityLabel(tr("Choose transfer log file"))
                                .appHelp(tr("Choose a file for logging transfer results."))
                        }
                    }
                    if model.transferPreferences.logFile != nil {
                        Button(tr("Use Default Location")) { model.transferPreferences.logFile = nil }
                            .keyboardShortcut("k", modifiers: [.control, .shift])
                            .appHelp(tr("Save the transfer log in DownAudible’s Application Support folder."))
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var logFile: URL { model.transferPreferences.logFile ?? TransferLog.defaultURL }
}

private struct NumberPreference: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String?
    let help: String

    init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1,
         unit: String? = nil, help: String) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.help = help
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                TextField(title, value: boundedValue, format: .number)
                    .labelsHidden()
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .appHelp(help)
                Stepper(title, value: boundedValue, in: range, step: step)
                    .labelsHidden()
                    .appHelp(help)
                if let unit { Text(unit).foregroundStyle(.secondary) }
            }
        }
    }

    private var boundedValue: Binding<Int> {
        Binding { value } set: { number in
            value = min(max(number, range.lowerBound), range.upperBound)
        }
    }
}
