import AppKit
import SwiftUI

#if !HELP_SCREENSHOTS
@main
struct DownAudibleApp: App {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @NSApplicationDelegateAdaptor(DownAudibleAppDelegate.self) private var appDelegate
    @AppStorage private var showsStatusBar: Bool
    @AppStorage("StartHidden") private var startHidden = true
    @AppStorage("KeepRunning") private var keepRunning = false
    private let loginLaunch = CommandLine.arguments.contains("--background")
    private var hidden: Bool {
        loginLaunch && startHidden && UserDefaults.standard.bool(forKey: "HasFinishedOnboarding")
    }
    @State private var model: WorkspaceModel
    @State private var showingOnboarding = false
    @State private var showingConversionOptions = false
    @State private var requestingBatchRestart = false
    @State private var sidebarVisibility = NavigationSplitViewVisibility.all
    @State private var helpChapterRequest: String?

    init() {
        DownAudibleIdentity.migratePreferences()
        _showsStatusBar = AppStorage(wrappedValue: true, "ShowsLibraryStatusBar")
        _model = State(initialValue: WorkspaceModel())
    }

    var body: some Scene {
        scenes
            .onChange(of: scenePhase, initial: true) { [openWindow] in
                appDelegate.model = model
                appDelegate.observeTransferNotifications {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                    openWindow(id: "workspace")
                }
                if hidden && !appDelegate.didStartInBackground {
                    appDelegate.didStartInBackground = true
                    NSApp.setActivationPolicy(.accessory)
                    Task { await model.load() }
                }
            }
    }

    @SceneBuilder
    private var scenes: some Scene {
        Window("DownAudible", id: "workspace") {
            WorkspaceView(model: model, softwareUpdater: appDelegate.softwareUpdater, showsStatusBar: showsStatusBar,
                          showingOnboarding: $showingOnboarding, showingConversionOptions: $showingConversionOptions,
                          requestingBatchRestart: $requestingBatchRestart,
                          sidebarVisibility: $sidebarVisibility, openManual: { openHelp() })
                .frame(minWidth: 720, minHeight: 440)
        }
        .defaultLaunchBehavior(hidden ? .suppressed : .automatic)
        .restorationBehavior(.disabled)
        .defaultSize(width: 1_080, height: 640)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button(keepRunning ? tr("Minimise to Menu Bar") : tr("Quit DownAudible")) {
                    if keepRunning {
                        NSApp.hide(nil)
                        NSApp.setActivationPolicy(.accessory)
                    } else { NSApp.terminate(nil) }
                }.keyboardShortcut("q")
            }
            CommandGroup(replacing: .appInfo) {
                Button(tr("About DownAudible")) { openWindow(id: "about") }
                    .keyboardShortcut("a", modifiers: [.command, .control, .shift])
                    .appHelp(tr("Show app version, licence, and developer information."))
                Button(tr("Check for Updates…"), action: appDelegate.softwareUpdater.checkForUpdates)
                    .disabled(!appDelegate.softwareUpdater.canCheckForUpdates)
                    .appHelp(tr("Check for a new version of DownAudible."))
            }
            CommandGroup(replacing: .newItem) {
                Button(tr("Choose Library…")) { Task { await model.chooseLibrary() } }
                    .disabled(!model.canRemoveAccounts || showingOnboarding)
                MaintenanceCommands(model: model)
                    .disabled(showingOnboarding)
                LibraryFolderActions(model: model, inMenuBar: true)
                    .disabled(showingOnboarding)
                Divider()
                Button(tr("Open Audio Files…"), action: openAudioFiles)
                    .keyboardShortcut("o")
                    .disabled(model.isPreparingFiles)
                    .appHelp(tr("Add audio files to Convert Files."))
                Button(tr("Open Audio Folder…"), action: openAudioFolder)
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .disabled(model.isPreparingFiles)
                    .appHelp(tr("Scan a folder for audio files to add to Convert Files."))
            }
            CommandGroup(after: .toolbar) {
                Button(sidebarVisibility == .detailOnly ? tr("Show Sidebar") : tr("Hide Sidebar"), action: toggleSidebar)
                    .keyboardShortcut("s", modifiers: [.command, .control])
                    .appHelp(tr("Show or hide the sidebar that switches between workspaces."))
                Button(showsStatusBar ? tr("Hide Status Bar") : tr("Show Status Bar")) {
                    showsStatusBar.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .appHelp(tr("Show or hide the library counts and status at the bottom of the window."))
                LibraryBrowseCommands()
                    .disabled(showingOnboarding || model.downloadRequest != nil)
                Divider()
                Button(tr("Library")) { show(.library) }
                    .keyboardShortcut("1")
                    .appHelp(tr("Open the library or use its refresh, file matching, and export commands."))
                Button(tr(WorkspacePage.transfers.rawValue)) { show(.transfers) }
                    .keyboardShortcut("2")
                    .appHelp(tr("Show the downloads and conversions queue."))
                Button(tr("Convert Files")) { show(.convert) }
                    .keyboardShortcut("3")
                    .appHelp(tr("Open the workspace for converting local audio files."))
                Button(tr("Library Status")) { openWindow(id: "library-status") }
                    .keyboardShortcut("4")
                    .appHelp(tr("Open the breakdown of downloaded, matched, and unavailable audiobooks."))
            }
            CommandMenu(tr("Audiobooks")) {
                LibraryDownloadCommands(model: model, activateLibrary: { show(.library) })
                    .disabled(showingOnboarding)

                Menu(tr("Library")) {
                    Button(tr("Refresh Library")) {
                        show(.library)
                        Task { await model.refresh() }
                    }
                    .keyboardShortcut("r")
                    .disabled(!model.canRefreshLibrary)
                    .appHelp(tr("Fetch the latest library information from Audible."))
                    ArchiveVerificationButton(model: model)
                    PortableArchiveCommands(model: model)

                    Divider()
                    LibraryContextCommands(model: model)
                        .disabled(showingOnboarding || model.downloadRequest != nil || model.bookEditRequest != nil)
                    Menu(tr("Export Library")) {
                        Button(tr("JSON…")) { Task { await model.exportLibrary(.json) } }
                            .keyboardShortcut("j", modifiers: [.command, .control])
                            .appHelp(tr("Export book information to a JSON file."))
                        Button(tr("CSV…")) { Task { await model.exportLibrary(.csv) } }
                            .keyboardShortcut("c", modifiers: [.command, .control])
                            .appHelp(tr("Export book information to a comma-separated file."))
                        Button(tr("TSV…")) { Task { await model.exportLibrary(.tsv) } }
                            .keyboardShortcut("t", modifiers: [.command, .control])
                            .appHelp(tr("Export book information to a tab-separated file."))
                        Button(tr("Excel (.xlsx)…")) { Task { await model.exportLibrary(.xlsx) } }
                            .appHelp(tr("Export book information as an Excel workbook."))
                    }
                    .disabled(!model.signedIn || model.isRefreshing)
                    .appHelp(tr("Save the loaded library as a structured list."))
                    LibraryVisibleExportCommands(model: model)
                }
                .appHelp(tr("Open the library or use its refresh, file matching, and export commands."))

                Divider()
                Button(tr("Audible Tools…")) { openWindow(id: "audible-tools") }
                    .keyboardShortcut("5")
                    .disabled(model.activeAudibleClient == nil)
                    .appHelp(tr("Open the Wish List, catalogue search, and account tools."))
                Button(tr("Listening Statistics…")) { openWindow(id: "listening-statistics") }
                    .disabled(model.signedInCatalogAccounts.isEmpty)
                    .appHelp(tr("Filter and export monthly listening time for this Audible account."))
                WishlistExportCommands()

                Divider()
                ConversionSelectionCommands {
                    show(.convert)
                    showingConversionOptions = true
                }
                .disabled(showingOnboarding || model.downloadRequest != nil || model.bookEditRequest != nil)
            }
            CommandMenu(tr(WorkspacePage.transfers.rawValue)) {
                Button(tr("Cancel Batch")) {
                    show(.transfers)
                    model.cancelBatch()
                }
                .keyboardShortcut(".", modifiers: [.command, .control])
                .disabled(!model.isTransferring)
                .appHelp(tr("Stop the running download and conversion jobs."))
                Button(tr("Retry Incomplete")) {
                    show(.transfers)
                    model.retryBatch()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(!model.canRetry)
                .appHelp(tr("Retry unfinished jobs and reuse valid partial downloads."))
                Button(tr("Restart Incomplete Downloads…")) {
                    show(.transfers)
                    requestingBatchRestart = true
                }
                .keyboardShortcut("r", modifiers: [.command, .control])
                .disabled(!model.canRestart)
                .appHelp(tr("Review restarting unfinished downloads from the beginning."))
                Divider()
                Button(tr("Clear Completed")) {
                    show(.transfers)
                    model.clearCompletedTransfers()
                }
                .keyboardShortcut("k", modifiers: [.command, .control])
                .disabled(!model.canClearCompleted)
                .appHelp(tr("Remove successful jobs from Downloads and keep their saved files."))
                TransferSelectionCommands()
                Divider()
                Button(tr("Audiobookshelf Uploads…")) { model.showShelfUploads = true }
            }
            CommandGroup(after: .windowArrangement) {
                Button(tr("Show DownAudible")) { openWindow(id: "workspace") }
                    .keyboardShortcut("0", modifiers: [.command, .control])
                    .appHelp(tr("Bring the main DownAudible window to the front."))
            }
            CommandGroup(replacing: .help) {
                Button(tr("DownAudible Help")) { openHelp() }
                    .keyboardShortcut("/", modifiers: [.command, .shift])
                    .appHelp(tr("Open the DownAudible manual."))
                Button(tr("Keyboard Shortcuts")) { openHelp(anchor: DownAudibleHelp.shortcuts) }
                    .keyboardShortcut("/", modifiers: [.command, .option])
                    .appHelp(tr("Open the keyboard shortcuts chapter of the manual."))
                Button(tr("Settings Reference")) { openHelp(anchor: DownAudibleHelp.settings) }
                    .appHelp(tr("Open the manual chapter explaining every setting."))
                Button("Widevine Stereo") { openHelp(anchor: DownAudibleHelp.widevine) }
                    .appHelp(tr("Find out when to use Widevine stereo and how to set it up."))
                Button("Audiobookshelf") { openHelp(anchor: DownAudibleHelp.audiobookshelf) }
                    .appHelp(tr("Learn how to connect Audiobookshelf and upload books."))
                Button(tr("Set Up DownAudible…")) {
                    openWindow(id: "workspace")
                    showingOnboarding = true
                }
                .keyboardShortcut(",", modifiers: [.command, .option])
                .disabled(showingOnboarding || model.downloadRequest != nil)
                .appHelp(tr("Open the setup assistant to review accounts and settings."))
                Divider()
                Button(tr("Donate…")) { openURL(DownAudibleLinks.donation) }
                    .keyboardShortcut("y", modifiers: [.command, .control])
                    .appHelp(tr("Open the DownAudible donation page in your browser."))
            }
        }

        MenuBarExtra("DownAudible", systemImage: "headphones",
                     isInserted: .constant(hidden || keepRunning || model.automation.enabled || model.showApplet)) {
            Text(model.backgroundStatus)
            Divider()
            Button(tr("Open DownAudible")) {
                NSApp.setActivationPolicy(.regular)
                NSApp.unhide(nil)
                NSApp.activate()
                openWindow(id: "workspace")
            }
            SettingsLink { Text(tr("DownAudible Settings…")) }
            Divider()
            Button(tr("Quit DownAudible")) { NSApp.terminate(nil) }
        }
        Settings {
            PreferencesView(model: model, softwareUpdater: appDelegate.softwareUpdater)
        }

        Window(tr("About DownAudible"), id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .commandsRemoved()

        Window(tr("Audible Tools"), id: "audible-tools") {
            if let client = model.activeAudibleClient {
                AudibleToolsView(client: client, accountName: model.activeAccount?.name ?? "Audible")
                    .id(model.activeAccount?.id)
            } else {
                ContentUnavailableView {
                    Label(tr("Sign In to Audible"), systemImage: "person.crop.circle")
                } actions: {
                    Button(tr("Show Library")) { show(.library) }
                        .appHelp(tr("Return to the library to connect an Audible account."))
                }
            }
        }
        .defaultSize(width: 840, height: 560)
        .commandsRemoved()

        Window(tr("Listening Statistics"), id: "listening-statistics") {
            ListeningStatisticsWindow(model: model)
        }
        .defaultSize(width: 760, height: 480)
        .commandsRemoved()

        Window(tr("DownAudible Help"), id: "help") {
            DownAudibleHelpView(requestedChapter: $helpChapterRequest)
        }
        .defaultSize(width: 820, height: 580)
        .commandsRemoved()

        Window(tr("Keyboard Shortcuts"), id: "keyboard-shortcuts") {
            DownAudibleHelpView(keyboardShortcuts: true, requestedChapter: $helpChapterRequest)
        }
        .defaultSize(width: 780, height: 620)
        .commandsRemoved()

        Window(tr("Library Status"), id: "library-status") {
            LibraryStatusView(model: model)
        }
        .defaultSize(width: 960, height: 560)
        .commandsRemoved()
    }

    private func openHelp(anchor: String? = nil) {
        if DownAudibleHelp.openSystemHelp(anchor: anchor) { return }
        if anchor == DownAudibleHelp.shortcuts {
            openWindow(id: "keyboard-shortcuts")
        } else {
            helpChapterRequest = anchor ?? DownAudibleHelp.contents
            openWindow(id: "help")
        }
    }

    private func toggleSidebar() {
        sidebarVisibility = sidebarVisibility == .detailOnly ? .all : .detailOnly
    }

    private func show(_ page: WorkspacePage) {
        model.page = page
        openWindow(id: "workspace")
    }

    private func openAudioFiles() {
        addAudio(Panels.openAudio(allowFolders: false))
    }

    private func openAudioFolder() {
        if let folder = Panels.openFolder() { addAudio([folder]) }
    }

    private func addAudio(_ files: [URL]) {
        guard !files.isEmpty else { return }
        show(.convert)
        Task { await model.addFiles(at: files) }
    }
}
#endif

struct WorkspaceView: View {
    @AppStorage("HasFinishedOnboarding") private var hasFinishedOnboarding = false
    @Bindable var model: WorkspaceModel
    let softwareUpdater: SoftwareUpdater
    let showsStatusBar: Bool
    @Binding var showingOnboarding: Bool
    @Binding var showingConversionOptions: Bool
    @Binding var requestingBatchRestart: Bool
    @Binding var sidebarVisibility: NavigationSplitViewVisibility
    let openManual: () -> Void
    @State private var libraryFilters = LibraryFilters()
    @State private var openManualAfterSetup = false

    var body: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            List(WorkspacePage.allCases, selection: $model.page) { page in
                SidebarPageRow(page: page, remaining: page == .transfers ? remainingJobs : 0)
                    .tag(page)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 160, ideal: AppLanguage.current == .us || AppLanguage.current == .uk ? 180 : 220, max: 280)
        } detail: {
            Group {
                switch model.page ?? .library {
                case .library:
                    LibraryView(model: model, showsStatusBar: showsStatusBar, sort: librarySort, filters: $libraryFilters)
                        .id(model.activeAccountID)
                case .transfers:
                    TransfersView(model: model, requestingBatchRestart: $requestingBatchRestart)
                case .convert:
                    ConverterView(model: model, showingOptions: $showingConversionOptions)
                }
            }
            .navigationTitle(tr((model.page ?? .library).rawValue))
        }
        .task {
            if !hasFinishedOnboarding { showingOnboarding = true }
            await model.load()
        }
        .onChange(of: model.activeAccountID) { libraryFilters = LibraryFilters() }
        .onChange(of: model.signedIn) {
            if !model.signedIn { libraryFilters = LibraryFilters() }
        }
        .onChange(of: model.layout) {
            Task { await model.refreshExportStatus() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard model.signedIn && model.canSwitchAccounts && !model.isCheckingFiles else { return }
            Task { await model.recheckFiles() }
        }
        .sheet(isPresented: $model.reviewArchive) { ArchiveReviewView(model: model) }
        .sheet(item: $model.metadataBook) { book in MetadataView(model: model, book: book) }
        .sheet(isPresented: $model.organiseLibrary) { StorageReviewView(model: model, organising: true) }
        .sheet(isPresented: $model.manageStorage) { StorageReviewView(model: model) }
        .sheet(item: showingOnboarding ? .constant(nil) : $model.audioImport) { request in
            AudioImportView(model: model, request: request)
        }
        .sheet(item: $model.downloadRequest) { request in
            DownloadOptionsView(model: model, request: request)
        }
        .sheet(item: $model.bookEditRequest) { request in
            BookEditorView(model: model, request: request)
        }
        .sheet(item: $model.bookFilesRequest) { request in
            BookFilesView(model: model, request: request)
        }
        .sheet(isPresented: $model.showingArchiveVerification) {
            ArchiveVerificationView(model: model)
        }
        .sheet(item: $model.portableArchiveRequest) { request in
            PortableArchiveView(model: model, request: request)
        }
        .sheet(item: $model.titleCheckRequest) { request in
            TitleInsightsView(request: request)
        }
        .sheet(item: $model.annotationsRequest) { request in
            AudibleAnnotationsView(request: request)
        }
        .sheet(item: $model.goodreadsExport) { export in
            GoodreadsExportView(export: export)
        }
        .sheet(item: $model.qualityAudit) { scope in
            QualityAuditView(scope: scope) { try model.queueQualityUpgrades($0, from: scope) }
        }
        .sheet(isPresented: $model.showShelfUploads) {
            ShelfUploadsView(model: model)
        }
        .sheet(isPresented: $showingOnboarding, onDismiss: openSetupManualIfRequested) {
            OnboardingView(model: model, softwareUpdater: softwareUpdater) { destination in
                hasFinishedOnboarding = true
                openManualAfterSetup = destination == .manual
                showingOnboarding = false
            }
        }
        .alert(item: workspaceNotice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
    }

    private var remainingJobs: Int {
        model.isTransferring ? model.transfers.count - model.finishedCount : 0
    }

    private var librarySort: Binding<LibrarySort> {
        guard let accountID = model.activeAccountID else { return .constant(LibrarySort()) }
        return Binding {
            model.librarySort(for: accountID)
        } set: { sort in
            model.setLibrarySort(sort, for: accountID)
        }
    }

    private var workspaceNotice: Binding<WorkspaceModel.Notice?> {
        Binding {
            showingOnboarding ? nil : model.notice
        } set: { notice in
            if !showingOnboarding { model.notice = notice }
        }
    }

    private func openSetupManualIfRequested() {
        guard openManualAfterSetup else { return }
        openManualAfterSetup = false
        openManual()
    }
}

private struct SidebarPageRow: View {
    let page: WorkspacePage
    let remaining: Int

    var body: some View {
        HStack(spacing: 8) {
            Label(tr(page.rawValue), systemImage: page.icon)
                .accessibilityLabel(accessibleTitle)
                .accessibilityInputLabels([Text(tr(page.rawValue))])
            if remaining > 0 {
                Spacer(minLength: 4)
                Text(remaining, format: .number)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .appHelp(pageHelp)
    }

    private var pageHelp: String {
        switch page {
        case .library: tr("Browse and manage the active Audible library.")
        case .transfers: tr("See the download and conversion queue and manage unfinished jobs.")
        case .convert: tr("Add and convert audio files already on this Mac.")
        }
    }

    private var accessibleTitle: String {
        switch remaining {
        case 0: tr(page.rawValue)
        case 1: tr("{0}, 1 job remaining", tr(page.rawValue))
        default: tr("{0}, {1} jobs remaining", tr(page.rawValue), remaining.formatted())
        }
    }
}
