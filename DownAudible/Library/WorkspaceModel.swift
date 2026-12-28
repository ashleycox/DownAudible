import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

struct BookEditRequest: Identifiable {
    let id = UUID()
    let origin: BookEditOrigin
    let localAudio: [StoredAudio]
    let account: SavedAudibleAccount?
    let apiOptions: AudibleAPIOptions
    let destination: ArchiveLayout
    var activationBytes: String? = nil

    var chapterASIN: String? {
        let asin = origin.archiveTitle.asin
        return asin == ArchiveTitle.unknownASIN ? nil : asin
    }
}

@MainActor @Observable
final class WorkspaceModel {
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    enum LibraryDownloadScope {
        case missing, entireLibrary, visibleResults, selectedBooks

        var description: String {
            switch self {
            case .missing: tr("Missing audio across the loaded library.")
            case .entireLibrary: tr("Eligible titles across the loaded library.")
            case .visibleResults: tr("Only the titles currently shown in the library table.")
            case .selectedBooks: tr("Only the selected titles.")
            }
        }
    }

    struct TransferNotificationSelection: Equatable {
        let id = UUID()
        let transferIDs: Set<UUID>
    }

    private enum AccountError: LocalizedError {
        case busy

        var errorDescription: String? { tr("Wait for the current account operation to finish, then try again.") }
    }

    private struct IgnoredDownloadsError: LocalizedError {
        var errorDescription: String? { tr("Untick Ignore Downloads for the titles you want to download.") }
    }

    var automation: AutomationPreferences {
        didSet {
            save(automation, as: "Automation")
            nextAutomation = .now
            if lastBatch?.automated == true { pacingWait?.cancel() }
        }
    }
    var reviewArchive = false
    var manageStorage = false
    var organiseLibrary = false
    var organiseUndo = false
    var metadataBook: AudibleBook?
    var maintenanceBusy = false
    var automationSummary = tr("Ready")
    var showApplet = false { didSet { defaults.set(showApplet, forKey: "ShowApplet") } }
    @ObservationIgnored var automationTask: Task<Void, Never>?
    @ObservationIgnored var nextAutomation = Date.now
    @ObservationIgnored let progressSpeaker = ProgressSpeaker()
    var page: WorkspacePage? = .library
    var marketplace: AudibleMarketplace
    private(set) var signIn: AudibleSignIn?
    private(set) var signInBusy = false
    var accountBusy = false
    var signedIn = false
    var isRefreshing = false
    var isScanning = false
    var isPreparingFiles = false
    private(set) var isCheckingFiles = false
    var books: [AudibleBook] = []
    private(set) var libraryLoadError: String?
    var transfers: [Transfer] = []
    var transferHistory: [TransferHistoryBatch] = []
    var transferHistorySelection: UUID?
    private(set) var transferNotificationSelection: TransferNotificationSelection?
    var selectedBooks: Set<AudibleBook.ID> = []
    var selectedFiles: Set<LocalAudioFile.ID> = []
    var localFiles: [LocalAudioFile] = []
    var activationBytes = ""
    var keepLibraryTogether = false
    var readOnlyLibrary = false
    var libraryID = UUID()
    var metadataEdits: [UUID: [String: [String: String]]] = [:] { didSet { scheduleLibrarySave() } }
    var smartCollections: [UUID: [String: [String]]] = [:] { didSet { scheduleLibrarySave() } }
    @ObservationIgnored var libraryDocument: LiveLibrary?
    @ObservationIgnored var libraryLease: LiveLibrary.Lease?
    @ObservationIgnored var librarySave: Task<Void, Never>?
    @ObservationIgnored var lastLibrarySaveError: String?
    @ObservationIgnored var profileIDs: [UUID: UUID] = [:]
    @ObservationIgnored var changingLibrary = false
    var hasLibraryChanges: Bool { librarySave != nil || changingLibrary }
    var canBrowse: Bool { signedIn || !books.isEmpty }
    var audioImport: AudioImport?
    @ObservationIgnored var discovery: Task<Void, Never>?
    var downloadRequest: DownloadRequest?
    var bookEditRequest: BookEditRequest?
    var bookFilesRequest: BookFilesRequest?
    var notice: Notice?

    var outputDirectory: URL {
        didSet {
            defaults.set(outputDirectory.path, forKey: "OutputDirectory")
            if oldValue != outputDirectory { watchFiles() }
        }
    }

    var folderTemplate: String {
        didSet { defaults.set(folderTemplate, forKey: "FolderTemplate") }
    }

    var filenameStyle: FilenameStyle {
        didSet { defaults.set(filenameStyle.rawValue, forKey: "FilenameStyle") }
    }

    var filenameLength: Int {
        didSet { defaults.set(filenameLength, forKey: "FilenameLength") }
    }

    var outputNaming: OutputNaming {
        didSet { save(outputNaming, as: "OutputNaming") }
    }

    var conversionPreferences: ConversionPreferences {
        didSet {
            save(conversionPreferences, as: "ConversionPreferences")
            checkDefaultPreset()
        }
    }

    var appleBooksDestination: AppleBooksDestination {
        didSet { defaults.set(appleBooksDestination.rawValue, forKey: "AppleBooksDestination") }
    }

    var downloadOptions: DownloadOptions {
        didSet {
            save(downloadOptions, as: "DownloadOptions")
            checkDefaultPreset()
        }
    }

    var defaultDownloadPreset: DownloadPresetChoice? {
        didSet { save(defaultDownloadPreset, as: "DefaultDownloadPreset") }
    }

    private func checkDefaultPreset() {
        if let choice = defaultDownloadPreset, !choice.matches(downloadOptions, conversionPreferences, in: downloadPresets) {
            defaultDownloadPreset = nil
        }
    }

    func setDownloadDefaults(_ options: DownloadOptions, _ conversion: ConversionPreferences, preset: DownloadPresetChoice?) {
        downloadOptions = options
        conversionPreferences = conversion
        defaultDownloadPreset = preset
        checkDefaultPreset()
    }

    var downloadPresets: [DownloadPreset] {
        didSet { save(downloadPresets, as: "DownloadPresets") }
    }

    var apiOptions: AudibleAPIOptions {
        didSet { save(apiOptions, as: "AudibleAPIOptions") }
    }

    var transferPreferences: TransferPreferences {
        didSet { save(transferPreferences, as: "TransferPreferences") }
    }

    var downloadPacing: DownloadPacing {
        didSet {
            save(downloadPacing, as: "DownloadPacing")
            for index in transfers.indices where transfers[index].paceResumeAt != nil {
                transfers[index].paceResumeAt = .now
            }
            pacingWait?.cancel()
        }
    }

    var libraryOrganization: LibraryOrganization {
        didSet {
            save(libraryOrganization, as: "LibraryOrganization")
            scheduleLibrarySave()
        }
    }

    var titlePreferences: LibraryTitlePreferences {
        didSet {
            save(titlePreferences, as: "LibraryTitlePreferences")
            scheduleLibrarySave()
        }
    }

    var backgroundLibraryRefresh: Bool {
        didSet {
            defaults.set(backgroundLibraryRefresh, forKey: "BackgroundLibraryRefresh")
            startBackgroundLibraryRefresh()
        }
    }

    var catalogSnapshots: [UUID: LibraryCatalog] = [:] {
        didSet { scheduleLibrarySave() }
    }
    var catalogFailures: [UUID: String] = [:]
    var audibleRetryDelays: [UUID: AudibleRetryDelay] {
        didSet { save(audibleRetryDelays, as: "AudibleRetryDelays") }
    }

    var shelfSettings: ShelfSettings {
        didSet { save(shelfSettings, as: "AudiobookshelfSettings") }
    }

    private(set) var shelfLibraries: [ShelfLibrary] = []
    private(set) var shelfUploads: [ShelfUpload] = []
    var showShelfUploads = false

    var transferFeedback: TransferFeedbackPreferences {
        didSet { save(transferFeedback, as: "TransferFeedback") }
    }

    var accounts: [SavedAudibleAccount] {
        didSet {
            save(accounts, as: "Accounts")
            scheduleLibrarySave()
        }
    }

    var activeAccountID: UUID? {
        didSet { defaults.set(activeAccountID?.uuidString, forKey: "ActiveAccountID") }
    }

    var localMatches: LocalMatches
    private(set) var exportedFiles: [String: [URL]] = [:]
    private var inventory: [String: ArchiveInventoryItem] = [:]
    private var validLocalMatches: [String: [URL]] = [:]
    private var missingLinkedAudio: [String: [URL]] = [:]
    var isTransferring = false
    var didRestoreTransfers = false
    var isFinishingForQuit = false
    var acceptingDownloadRunID: UUID?

    static let legacyBooksImportError = tr("The files were saved. Books couldn’t open them.")

    let defaults: UserDefaults
    let audible: AudibleClient
    let media = MediaTools()
    let archive: ArchiveWorker
    let transferLog = TransferLog()
    let downloadPacer = DownloadPacer()
    var catalogStore = LibraryCatalogStore()
    @ObservationIgnored var backgroundLibraryTask: Task<Void, Never>?
    var shelfQueue: ShelfUploadQueue
    @ObservationIgnored var shelfTask: Task<Void, Never>?
    var queue = TransferQueueStore()
    let completionSoundPlayer = QueueCompletionSoundPlayer()
    @ObservationIgnored var queueSaveTask: Task<Void, Never>?
    @ObservationIgnored var queueRevision = 0
    @ObservationIgnored var pendingQueueWrites = 0
    @ObservationIgnored var completedQueueRevision = 0
    @ObservationIgnored var queueSaveFailed = false
    @ObservationIgnored var scheduledTransferIndices: [Int] = []
    @ObservationIgnored var pacingWait: Task<Void, Never>?
    @ObservationIgnored var activeJobs: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var batchEncounteredError = false
    @ObservationIgnored var feedbackProgress: [UUID: TransferFeedbackProgress] = [:]
    @ObservationIgnored var outputWatcher: ArchiveWatcher?
    @ObservationIgnored var matchWatcher: ArchiveWatcher?
    @ObservationIgnored var fileCheckTask: Task<Void, Never>?
    @ObservationIgnored var fileCheckRevision = 0
    @ObservationIgnored private var fallbackFileCheck: Task<Void, Never>?
    @ObservationIgnored var activeTransfer: Task<Void, Never>?
    @ObservationIgnored var initialLoad = false
    @ObservationIgnored var lastBatch: TransferBatch?
    @ObservationIgnored private var pendingAccount: (destination: SavedAudibleAccount, matching: SavedAudibleAccount?)?
    @ObservationIgnored var matchesByAccount: [UUID: LocalMatches]

    init(defaultsSuite: String? = nil, audible: AudibleClient = AudibleClient(),
         shelfQueue: ShelfUploadQueue = ShelfUploadQueue()) {
        defaults = defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        automation = Self.load("Automation", from: defaults) ?? AutomationPreferences()
        showApplet = defaults.bool(forKey: "ShowApplet")
        self.audible = audible
        self.shelfQueue = shelfQueue
        archive = ArchiveWorker(media: media, defaultsSuite: defaultsSuite)
        marketplace = defaults.string(forKey: "Marketplace")
            .flatMap(AudibleMarketplace.init(rawValue:)) ?? .unitedKingdom
        if let path = defaults.string(forKey: "OutputDirectory") {
            outputDirectory = URL(filePath: path, directoryHint: .isDirectory)
        } else {
            outputDirectory = URL.documentsDirectory.appending(component: "Audiobooks", directoryHint: .isDirectory)
        }
        folderTemplate = defaults.string(forKey: "FolderTemplate") ?? ArchiveLayout.defaultTemplate
        filenameStyle = defaults.string(forKey: "FilenameStyle").flatMap(FilenameStyle.init(rawValue:)) ?? .unicode
        filenameLength = (defaults.object(forKey: "FilenameLength") as? Int) ?? 230
        outputNaming = Self.load("OutputNaming", from: defaults) ?? OutputNaming()
        conversionPreferences = Self.load("ConversionPreferences", from: defaults) ?? ConversionPreferences()
        appleBooksDestination = defaults.string(forKey: "AppleBooksDestination").flatMap(AppleBooksDestination.init(rawValue:)) ?? .off
        downloadOptions = Self.load("DownloadOptions", from: defaults) ?? DownloadOptions()
        downloadPresets = DownloadPreset.preservingCustomNames(Self.load("DownloadPresets", from: defaults) ?? [])
        defaultDownloadPreset = Self.load("DefaultDownloadPreset", from: defaults)
        apiOptions = Self.load("AudibleAPIOptions", from: defaults) ?? AudibleAPIOptions()
        transferPreferences = Self.load("TransferPreferences", from: defaults) ?? TransferPreferences()
        downloadPacing = Self.load("DownloadPacing", from: defaults) ?? DownloadPacing()
        libraryOrganization = Self.load("LibraryOrganization", from: defaults) ?? LibraryOrganization()
        titlePreferences = Self.load("LibraryTitlePreferences", from: defaults) ?? LibraryTitlePreferences()
        backgroundLibraryRefresh = (defaults.object(forKey: "BackgroundLibraryRefresh") as? Bool) ?? true
        audibleRetryDelays = Self.load("AudibleRetryDelays", from: defaults) ?? [:]
        shelfSettings = Self.load("AudiobookshelfSettings", from: defaults) ?? ShelfSettings()
        transferFeedback = Self.load("TransferFeedback", from: defaults) ?? TransferFeedbackPreferences()
        accounts = Self.load("Accounts", from: defaults) ?? []
        activeAccountID = defaults.string(forKey: "ActiveAccountID").flatMap(UUID.init(uuidString:))
        matchesByAccount = Self.load("AccountMatches", from: defaults) ?? [:]
        localMatches = Self.load("LocalMatches", from: defaults) ?? LocalMatches()
        checkDefaultPreset()
    }

    #if HELP_SCREENSHOTS
    @ObservationIgnored private var helpScreenshotArchive: [String: URL]?
    @ObservationIgnored var helpScreenshotBookFileCopies: [BookFileCopy]?
    @ObservationIgnored var helpScreenshotSearch: String?

    func seedHelpScreenshots(
        accounts: [SavedAudibleAccount], inventory: [String: ArchiveInventoryItem],
        matchedFiles: [String: [URL]], matchDirectory: URL,
        currentBatch: TransferBatch?, history: [TransferHistoryBatch], active: Bool = false
    ) {
        initialLoad = true
        didRestoreTransfers = true
        self.accounts = accounts
        activeAccountID = accounts.first?.id
        signedIn = !accounts.isEmpty
        self.inventory = inventory
        validLocalMatches = matchedFiles
        localMatches = LocalMatches(directory: matchDirectory, automatic: matchedFiles)
        exportedFiles = inventory.mapValues(\.files)
        lastBatch = currentBatch
        transferHistory = history
        isTransferring = active
        acceptingDownloadRunID = active ? UUID() : nil
    }

    func seedHelpScreenshotArchive(_ files: [String: URL]) {
        helpScreenshotArchive = files
    }

    func seedHelpScreenshotCatalogs(_ catalogs: [UUID: LibraryCatalog]) {
        catalogSnapshots = catalogs
    }

    func seedHelpScreenshotTitleRules(
        hidden: [AudibleBook] = [], ignored: [AudibleBook] = [], pending: [AudibleBook] = [],
        suppressedConfirmations: [LibraryTitlePreferences.Rule] = []
    ) {
        guard let account = activeAccountID else { return }
        var preferences = LibraryTitlePreferences()
        preferences.set(.hidden, for: hidden.map(LibraryTitlePreferences.Title.init), account: account, enabled: true)
        preferences.set(.ignored, for: ignored.map(LibraryTitlePreferences.Title.init), account: account, enabled: true)
        preferences.markNew(pending, account: account)
        for rule in suppressedConfirmations { preferences.suppressConfirmation(for: rule) }
        titlePreferences = preferences
    }
    #endif

    var layout: ArchiveLayout {
        ArchiveLayout(
            root: outputDirectory, template: folderTemplate, filenameStyle: filenameStyle,
            filenameLength: filenameLength, naming: outputNaming
        )
    }

    var activeAccount: SavedAudibleAccount? { accounts.first { $0.id == activeAccountID } }
    var canSwitchAccounts: Bool { didRestoreTransfers && !maintenanceBusy && !accountBusy && !signInBusy && !isRefreshing && !isScanning }
    var canRemoveAccounts: Bool { canSwitchAccounts && !isTransferring }
    var activeAudibleClient: AudibleClient? { signedIn ? client(for: activeAccount) : nil }
    var hasPendingQueueWrite: Bool { queueSaveTask != nil || pendingQueueWrites > 0 || queueSaveFailed }
    var displayedTransfers: [Transfer] {
        transferHistory.first { $0.id == transferHistorySelection }?.transfers ?? transfers
    }
    var canRetry: Bool { canRetryBatch(transferHistorySelection) && displayedTransfers.contains(where: \.canRetry) }
    var canRestart: Bool { canRetryBatch(transferHistorySelection) && displayedTransfers.contains(where: \.canRestart) }
    var canRemoveTransfers: Bool { !isTransferring && !isFinishingForQuit }
    var canClearCompleted: Bool {
        canRemoveTransfers && displayedTransfers.contains {
            if case .done(_, nil) = $0.status { true } else { false }
        }
    }
    private func canRetryBatch(_ historyID: UUID?) -> Bool {
        let batch = if let historyID { transferHistory.first { $0.id == historyID }?.batch } else { lastBatch }
        guard !isTransferring, !isFinishingForQuit, let batch else { return false }
        if batch.work.contains(where: \.isDownload) {
            guard let id = batch.account?.id else { return false }
            return accounts.contains { $0.id == id }
        }
        return true
    }

    var missingBooks: [AudibleBook] {
        books.filter { book in
            !hasTitleRule(.ignored, for: book.id)
                && LibraryAudioCategory(status: downloadStatus(for: book), isDownloadable: book.isDownloadable) == .toDownload
        }
    }

    var activeLibraryAudioTransfers: [AudibleBook.ID: Transfer.Status] {
        guard isTransferring, let batch = lastBatch, let accountID = activeAccountID,
              batch.account?.id == accountID, batch.options.downloadAudio else { return [:] }
        return zip(batch.work, transfers).reduce(into: [:]) { result, pair in
            let (work, transfer) = pair
            if case .library(let book, _) = work, !transfer.isFinished {
                result[book.id] = transfer.status
            }
        }
    }

    var canDownloadMissing: Bool {
        canRequestDownloads && !isRefreshing && !isScanning && !isCheckingFiles && !missingBooks.isEmpty
    }

    var canStartDownloads: Bool {
        didRestoreTransfers && signedIn && !accountBusy && !signInBusy && !isTransferring && !isFinishingForQuit
            && !isScanning && !changingLibrary && !readOnlyLibrary
    }
    var canRequestDownloads: Bool { canStartDownloads && downloadRequest == nil && bookEditRequest == nil }
    var canAddToDownloadQueue: Bool {
        acceptingDownloadRunID != nil && !isFinishingForQuit && signedIn && !accountBusy && !signInBusy
            && activeAccountID != nil && lastBatch?.account?.id == activeAccountID
            && (!batchEncounteredError || lastBatch?.preferences.continueAfterError == true)
    }
    var selectedAudiobooks: [AudibleBook] { books.filter { selectedBooks.contains($0.id) } }

    var finishedCount: Int { transfers.count(where: \.isFinished) }

    private var enteredActivationBytes: String? {
        let value = activationBytes.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var hasValidActivationBytes: Bool {
        guard let value = enteredActivationBytes else { return true }
        return MediaCredentials(activationBytes: value).hasActivationBytes
    }

    func load() async {
        guard !initialLoad else { return }
        initialLoad = true
        #if !HELP_SCREENSHOTS
        guard await openInitialLibrary() else { return }
        #endif
        watchFiles()
        startFallbackFileCheck()
        await restoreTransfers()
        didRestoreTransfers = true
        await refreshShelfUploads()
        sendShelfUploads()
        do {
            if accounts.isEmpty, libraryDocument == nil, try audible.hasSession() {
                let account = SavedAudibleAccount(id: UUID(), name: marketplace.displayName, marketplace: marketplace, usesLegacySession: true)
                accounts = [account]
                activeAccountID = account.id
            }
            if libraryDocument == nil {
                let available = Set(accounts.map(\.id))
                catalogSnapshots = ((try? await catalogStore.load()) ?? [:]).filter { available.contains($0.key) }
            }
            migrateLibrarySort()
            if let account = activeAccount ?? accounts.first {
                try await activate(account)
            }
        } catch {
            show(tr("Couldn’t open the saved session"), error: error)
        }
        startBackgroundLibraryRefresh()
        startAutomation()
    }

    func beginSignIn(
        marketplace: AudibleMarketplace,
        name: String = "",
        legacyUsername: Bool = false,
        addingAccount: Bool = false,
        deviceProfile: AudibleDeviceProfile? = nil,
        matching existing: SavedAudibleAccount? = nil
    ) async {
        guard canSwitchAccounts, signIn == nil else { return }
        if let existing, !canChangeAndroidSignIn(for: existing) {
            show(tr("Couldn’t start sign-in"), error: AccountError.busy)
            return
        }
        signInBusy = true
        defer { signInBusy = false }
        let account = (addingAccount ? nil : existing)
            ?? accountForSignIn(marketplace: marketplace, name: name, addingAccount: addingAccount)
        do {
            signIn = try await client(for: account).beginSignIn(
                marketplace: marketplace, legacyUsername: legacyUsername, deviceProfile: deviceProfile
            )
            pendingAccount = (account, existing)
        } catch {
            show(tr("Couldn’t start sign-in"), error: error)
        }
    }

    @discardableResult
    func finishSignIn(_ attempt: AudibleSignIn, redirect: String) async -> Bool {
        guard !signInBusy, signIn?.url == attempt.url, let pendingAccount else { return false }
        guard let url = URL(string: redirect.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host() != nil else {
            show(tr("Check the address"), error: AudibleError.invalidRedirect)
            return false
        }
        if let existing = pendingAccount.matching, !canChangeAndroidSignIn(for: existing) {
            show(tr("Couldn’t finish sign-in"), error: AccountError.busy)
            return false
        }
        signInBusy = true
        defer { signInBusy = false }
        do {
            let account = pendingAccount.destination
            try await client(for: account).completeSignIn(
                attempt, redirectURL: url, matching: pendingAccount.matching.map { client(for: $0) }
            )
            store(account)
            cancelBrowserSignIn(attempt)
            try await activate(account, initialSignIn: true)
            return true
        } catch {
            if let failure = error as? AudibleError,
               [.accountMismatch, .accountVerification, .signInFailed].contains(failure) {
                cancelBrowserSignIn(attempt)
            }
            show(tr("Couldn’t sign in"), error: error)
            return false
        }
    }

    func canChangeAndroidSignIn(for account: SavedAudibleAccount) -> Bool {
        guard canRemoveAccounts, accounts.contains(where: { $0.id == account.id }) else { return false }
        #if HELP_SCREENSHOTS
        if helpScreenshotArchive != nil { return true }
        #endif
        return (try? client(for: account).hasSession()) == true
    }

    func cancelBrowserSignIn(_ attempt: AudibleSignIn) {
        guard signIn?.url == attempt.url else { return }
        signIn = nil
        pendingAccount = nil
    }

    func signInWithCredentials(
        marketplace: AudibleMarketplace,
        name: String,
        legacyUsername: Bool,
        addingAccount: Bool,
        username: String,
        password: String,
        respond: @escaping @Sendable (AudibleSignInChallenge) async throws -> String
    ) async throws {
        guard canSwitchAccounts, signIn == nil else { throw AccountError.busy }
        signInBusy = true
        defer { signInBusy = false }
        let account = accountForSignIn(marketplace: marketplace, name: name, addingAccount: addingAccount)
        try await client(for: account).signInWithCredentials(
            marketplace: marketplace, legacyUsername: legacyUsername,
            username: username, password: password, respond: respond
        )
        store(account)
        try await activate(account, initialSignIn: true)
    }

    private func accountForSignIn(
        marketplace: AudibleMarketplace, name: String, addingAccount: Bool
    ) -> SavedAudibleAccount {
        if !addingAccount, let activeAccount, activeAccount.marketplace == marketplace { return activeAccount }
        return SavedAudibleAccount(id: UUID(), name: Self.accountName(name, marketplace), marketplace: marketplace)
    }

    func switchAccount(to account: SavedAudibleAccount) async {
        guard canSwitchAccounts, account.id != activeAccountID else { return }
        accountBusy = true
        defer { accountBusy = false }
        do {
            try await activate(account)
        } catch {
            show(tr("Couldn’t open this account"), error: error)
        }
    }

    func signOut() {
        guard canRemoveAccounts, let account = activeAccount else { return }
        do {
            try client(for: account).signOut()
            finishSigningOut(account)
        } catch {
            show(tr("Couldn’t sign out"), error: error)
        }
    }

    private func finishSigningOut(_ account: SavedAudibleAccount) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index].widevineEnabled = nil
        }
        catalogFailures[account.id] = nil
        audibleRetryDelays[account.id] = nil
        catalogSnapshots[account.id] = nil
        Task { try? await catalogStore.save(catalogSnapshots) }
        if activeAccountID == account.id { clearLibrary() }
    }

    func renameAccount(_ account: SavedAudibleAccount, to name: String) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index].name = Self.accountName(name, account.marketplace)
        }
    }

    func librarySort(for accountID: UUID) -> LibrarySort {
        accounts.first { $0.id == accountID }?.librarySort ?? LibrarySort()
    }

    func setLibrarySort(_ sort: LibrarySort, for accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }),
              accounts[index].librarySort != sort else { return }
        accounts[index].librarySort = sort
    }

    private func migrateLibrarySort() {
        let field = defaults.string(forKey: "LibrarySortField")
        let direction = defaults.string(forKey: "LibrarySortDirection")
        guard field != nil || direction != nil else { return }
        let previous = LibrarySort(
            field: field.flatMap(LibrarySortField.init(rawValue:)) ?? .title,
            direction: direction.flatMap(LibrarySortDirection.init(rawValue:)) ?? .ascending
        )
        let migrated = accounts.map { account in
            var account = account
            if account.librarySort == nil { account.librarySort = previous }
            return account
        }
        if migrated != accounts { accounts = migrated }
        defaults.removeObject(forKey: "LibrarySortField")
        defaults.removeObject(forKey: "LibrarySortDirection")
    }

    func removeAccount(_ account: SavedAudibleAccount) async {
        guard canRemoveAccounts else { return }
        accountBusy = true
        defer { accountBusy = false }
        do {
            try client(for: account).signOut()
            accounts.removeAll { $0.id == account.id }
            libraryOrganization.removeAccount(account.id)
            titlePreferences.removeAccount(account.id)
            catalogSnapshots[account.id] = nil
            catalogFailures[account.id] = nil
            audibleRetryDelays[account.id] = nil
            matchesByAccount.removeValue(forKey: account.id)
            save(matchesByAccount, as: "AccountMatches")
            if activeAccountID == account.id {
                clearLibrary()
                activeAccountID = nil
                if let next = accounts.first { try await activate(next) }
            }
            try await catalogStore.save(catalogSnapshots)
        } catch {
            show(tr("Couldn’t remove the account"), error: error)
        }
    }

    func hasTitleRule(_ rule: LibraryTitlePreferences.Rule, for id: AudibleBook.ID, account: UUID? = nil) -> Bool {
        guard let account = account ?? activeAccountID else { return false }
        return titlePreferences.contains(id, rule: rule, account: account)
    }

    var visibleLibraryBooks: [AudibleBook] {
        filterVisibleLibraryBooks(books)
    }

    func filterVisibleLibraryBooks(_ books: [AudibleBook]) -> [AudibleBook] {
        books.filter { !hasTitleRule(.hidden, for: $0.id) }
    }

    var hasPendingDownloads: Bool {
        guard let account = activeAccountID else { return false }
        return !titlePreferences.pendingIDs(for: account).isEmpty
    }

    func pendingDownloads(for account: UUID) -> [PendingLibraryDownload] {
        let current = activeAccountID == account ? books : (catalogSnapshots[account]?.books ?? [])
        let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return titlePreferences.pendingTitles(for: account).map { entry in
            guard let book = byID[entry.id] else { return .init(title: entry, status: .outsideLibrary) }
            let status: PendingLibraryDownload.Status
            if hasTitleRule(.ignored, for: book.id, account: account) {
                status = .ignored
            } else if activeAccountID == account, [.downloaded, .matched].contains(downloadStatus(for: book)) {
                status = .saved
            } else {
                status = book.isDownloadable ? .ready : .unavailable
            }
            return .init(title: .init(book), status: status)
        }
    }

    func dismissPendingDownloads(_ ids: Set<AudibleBook.ID>, account: UUID) {
        titlePreferences.clearPending(ids, account: account)
    }

    @discardableResult
    func queuePendingDownloads(_ ids: Set<AudibleBook.ID>, account: UUID) -> Bool {
        guard canRequestDownloads, activeAccountID == account, !isCheckingFiles, !isRefreshing,
              !isScanning, layout.isValid else { return false }
        let ready = Set(pendingDownloads(for: account).lazy.filter { $0.status == .ready }.map(\.id))
        let selected = books.filter { ids.contains($0.id) && ready.contains($0.id) }
        guard !selected.isEmpty else { return false }
        var options = downloadOptions
        options.downloadAudio = true
        startDownloads(for: selected, options: options)
        return isTransferring
    }

    func eligibleDownloads(_ books: [AudibleBook], includesAudio: Bool) -> [AudibleBook] {
        includesAudio ? books.filter { !hasTitleRule(.ignored, for: $0.id) } : books
    }

    func setTitleRule(_ rule: LibraryTitlePreferences.Rule, for books: [AudibleBook], enabled: Bool) {
        guard let account = activeAccountID else { return }
        let entries = books.filter { hasTitleRule(rule, for: $0.id, account: account) != enabled }
            .map(LibraryTitlePreferences.Title.init)
        guard !entries.isEmpty else { return }
        var suppressConfirmation = false
        if enabled, titlePreferences.requiresConfirmation(for: rule) {
            let alert = Self.titleRuleConfirmation(rule, titles: entries)
            guard alert.runModal() == .alertFirstButtonReturn, activeAccountID == account else { return }
            suppressConfirmation = alert.suppressionButton?.state == .on
        }
        var updated = titlePreferences
        if suppressConfirmation { updated.suppressConfirmation(for: rule) }
        updated.set(rule, for: entries, account: account, enabled: enabled)
        titlePreferences = updated
    }

    static func titleRuleConfirmation(_ rule: LibraryTitlePreferences.Rule, titles: [LibraryTitlePreferences.Title]) -> NSAlert {
        let alert = NSAlert()
        let title = titles.count == 1 ? "“\(titles[0].name)”" : tr("{0} books", titles.count.formatted())
        switch rule {
        case .hidden:
            alert.messageText = tr("Hide {0} from the library?", title)
            alert.informativeText = tr("Hidden titles stay eligible for whole-library downloads. Use the Hidden Titles filter to find and unhide them.")
        case .ignored:
            alert.messageText = tr("Ignore downloads for {0}?", title)
            alert.informativeText = tr("DownAudible skips these titles for new audio downloads. Untick Ignore Downloads to include them again.")
        }
        alert.addButton(withTitle: rule.enableLabel(for: titles.count))
        alert.addButton(withTitle: tr("Cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = tr("Don’t ask again")
        return alert
    }

    // The defaults domain also contains the archive index and account records.
    func restoreSettings() {
        automation = .init()
        showApplet = false
        downloadPresets = []
        setDownloadDefaults(.init(), .init(), preset: nil)
        apiOptions = .init()
        transferPreferences = .init()
        downloadPacing = .init()
        transferFeedback = .init()
        folderTemplate = ArchiveLayout.defaultTemplate
        filenameStyle = .unicode
        filenameLength = 230
        outputNaming = .init()
        appleBooksDestination = .off
        shelfSettings.autoUpload = false
        shelfSettings.includePDFs = false
        activationBytes = ""
        resetLibraryConfirmations()
        for index in accounts.indices where accounts[index].librarySort != nil {
            accounts[index].librarySort = nil
        }
        defaults.removeObject(forKey: "LibraryColumnCustomization")
        for key in [HelpTags.preferenceKey, LibraryFilters.suggestionsPreferenceKey,
                    "ShowsLibraryStatusBar", "StartHidden"] {
            defaults.set(true, forKey: key)
        }
        defaults.set(false, forKey: "KeepRunning")
        backgroundLibraryRefresh = true
    }

    func resetLibraryConfirmations() {
        titlePreferences.resetConfirmations()
    }

    func cliProfiles(config: URL) async throws -> [AudibleCLIProfile] {
        try await audible.cliProfiles(config: config)
    }

    func inspectAuthFile(_ url: URL) async throws -> Bool {
        try await audible.inspectAuthFile(url)
    }

    func openAudibleProfiles(_ url: URL) async throws -> [OpenAudibleProfile] {
        try await audible.openAudibleProfiles(url)
    }

    func importAccount(
        from url: URL, name: String, password: String?, marketplace: AudibleMarketplace?, openAudible: OpenAudibleProfile? = nil
    ) async throws {
        guard canSwitchAccounts else { throw AccountError.busy }
        accountBusy = true
        defer { accountBusy = false }
        let id = UUID()
        let scoped = audible.scoped(to: id, options: apiOptions)
        let accepted = if let openAudible {
            try await scoped.importOpenAudible(url, profile: openAudible)
        } else {
            try await scoped.importAuthFile(url, password: password, marketplace: marketplace)
        }
        let account = SavedAudibleAccount(id: id, name: Self.accountName(name, accepted), marketplace: accepted)
        store(account)
        try await activate(account, initialSignIn: true)
    }

    func activate(_ account: SavedAudibleAccount, initialSignIn: Bool = false) async throws {
        let hasSession = try client(for: account).hasSession()
        clearLibrary()
        activeAccountID = account.id
        nextAutomation = .now
        if let matches = matchesByAccount[account.id] {
            localMatches = matches
        } else if account.usesLegacySession {
            localMatches = Self.load("LocalMatches", from: defaults) ?? LocalMatches()
        } else {
            localMatches = LocalMatches()
        }
        marketplace = account.marketplace
        defaults.set(marketplace.rawValue, forKey: "Marketplace")
        signedIn = hasSession && !readOnlyLibrary
        watchFiles()
        if signedIn || catalogSnapshots[account.id] != nil {
            books = (catalogSnapshots[account.id]?.books ?? []).map { edited($0, for: account.id) }
            libraryLoadError = catalogFailures[account.id]
            if signedIn && (initialSignIn || (backgroundLibraryRefresh && !isTransferring)) {
                await refreshCatalogs([account])
            } else {
                await recheckFiles()
            }
        }
    }

    func clearLibrary() {
        signedIn = false
        books = []
        libraryLoadError = nil
        selectedBooks = []
        downloadRequest = nil
        exportedFiles = [:]
        inventory = [:]
        validLocalMatches = [:]
        missingLinkedAudio = [:]
    }

    private func store(_ account: SavedAudibleAccount) {
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index].widevineEnabled = nil
        } else {
            accounts.append(account)
        }
    }

    func setWidevine(enabled: Bool, for account: SavedAudibleAccount) async throws {
        guard canSwitchAccounts, !isTransferring, accounts.contains(where: { $0.id == account.id }) else {
            throw AccountError.busy
        }
        accountBusy = true
        defer { accountBusy = false }
        if enabled { try await client(for: account).provisionWidevine() }
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index].widevineEnabled = enabled ? true : nil
        }
    }

    private static func accountName(_ name: String, _ marketplace: AudibleMarketplace) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? marketplace.displayName : trimmed
    }

    func client(for account: SavedAudibleAccount?, with settings: AudibleAPIOptions? = nil) -> AudibleClient {
        var options = settings ?? apiOptions
        let calendar = Calendar.current
        options.purchaseStart = options.purchaseStart.map { calendar.startOfDay(for: $0) }
        options.purchaseEnd = options.purchaseEnd.flatMap { calendar.dateInterval(of: .day, for: $0) }?
            .end.addingTimeInterval(-0.000_001)
        options.preferWidevine = accounts.first { $0.id == account?.id }?.widevineEnabled
        let profileID = account?.usesLegacySession == false ? account?.id : nil
        return audible.scoped(to: profileID, options: options)
    }

    func archiveID(for account: SavedAudibleAccount) -> String {
        account.usesLegacySession ? account.marketplace.rawValue : account.id.uuidString
    }

    func refresh() async {
        guard canRefreshLibrary, let account = activeAccount else { return }
        await refreshCatalogs([account])
    }

    var canRefreshLibrary: Bool { signedIn && !maintenanceBusy && !isRefreshing && !isScanning && !accountBusy && !signInBusy }

    var signedInCatalogAccounts: [SavedAudibleAccount] {
        #if HELP_SCREENSHOTS
        accounts
        #else
        accounts.filter { (try? client(for: $0).hasSession()) == true }
        #endif
    }

    var currentCatalog: LibraryCatalog? {
        guard let account = activeAccountID else { return nil }
        return catalogSnapshots[account]
    }

    var currentCatalogFailure: String? {
        guard let account = activeAccountID else { return nil }
        return catalogFailures[account]
    }

    var currentCatalogRetry: AudibleRetryDelay? {
        guard let account = activeAccountID, let retry = audibleRetryDelays[account], retry.until > .now else { return nil }
        return retry
    }

    func refreshAllAccounts() async {
        guard !maintenanceBusy, !isRefreshing, !isScanning, !signInBusy, !accountBusy, !readOnlyLibrary else { return }
        await refreshCatalogs(signedInCatalogAccounts)
    }

    func startBackgroundLibraryRefresh() {
        backgroundLibraryTask?.cancel()
        guard initialLoad, backgroundLibraryRefresh, !readOnlyLibrary else { return }
        backgroundLibraryTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30 * 60)) } catch { return }
                guard let self else { return }
                if !self.isTransferring { await self.refreshAllAccounts() }
            }
        }
    }

    private func refreshCatalogs(_ targets: [SavedAudibleAccount]) async {
        guard !targets.isEmpty, !readOnlyLibrary, libraryAvailable else { return }
        if let start = apiOptions.purchaseStart, let end = apiOptions.purchaseEnd,
           Calendar.current.compare(start, to: end, toGranularity: .day) == .orderedDescending {
            let message = tr("Choose a purchase end date on or after the start date in Settings > Library.")
            for account in targets { catalogRefreshFailed(message, for: account.id) }
            return
        }
        let options = apiOptions
        let query = LibraryCatalog.Query(options)
        var changed = false
        isRefreshing = true
        defer { isRefreshing = false }

        for account in targets where !Task.isCancelled {
            if let retry = audibleRetryDelays[account.id], retry.until > .now {
                catalogRefreshFailed(retry.reason, for: account.id)
                continue
            }
            do {
                let loadedBooks = try await client(for: account, with: options).library()
                try Task.checkCancellation()
                guard accounts.contains(where: { $0.id == account.id }) else { continue }
                let snapshot = LibraryCatalog(
                    books: loadedBooks, query: query, previous: catalogSnapshots[account.id]
                )
                catalogSnapshots[account.id] = snapshot
                if let additions = snapshot.changes?.added, !additions.isEmpty {
                    titlePreferences.markNew(additions, account: account.id)
                }
                catalogFailures[account.id] = nil
                changed = true
                if activeAccountID == account.id, signedIn {
                    books = loadedBooks.map { edited($0, for: account.id) }
                    nextAutomation = .now
                    libraryLoadError = nil
                    selectedBooks.formIntersection(books.map(\.id))
                }
            } catch is CancellationError {
                break
            } catch {
                if let delay = AudibleRetryDelay(error: error) { _ = rememberAudibleDelay(delay, for: account.id) }
                catalogRefreshFailed(error.localizedDescription, for: account.id)
            }
        }
        if changed {
            do {
                try await catalogStore.save(catalogSnapshots)
            } catch {
                show(tr("Couldn’t save the offline library"), error: error)
            }
        }
        if !Task.isCancelled, let activeAccountID, targets.contains(where: { $0.id == activeAccountID }) {
            await refreshExportStatus()
            if catalogFailures[activeAccountID] == nil, let directory = localMatches.directory {
                await scanMatches(in: directory)
            }
        }
    }

    private func catalogRefreshFailed(_ message: String, for account: UUID) {
        catalogFailures[account] = message
        if activeAccountID == account { libraryLoadError = message }
    }

    func rememberAudibleDelay(_ delay: AudibleRetryDelay, for account: UUID) -> AudibleRetryDelay {
        if let existing = audibleRetryDelays[account], existing.until >= delay.until { return existing }
        audibleRetryDelays[account] = delay
        if lastBatch?.account?.id == account {
            for index in transfers.indices where !transfers[index].isFinished && transfers[index].audibleRetry != nil {
                transfers[index].audibleRetry = delay
            }
            pacingWait?.cancel()
        }
        return delay
    }

    func refreshExportStatus() async {
        await recheckFiles()
    }

    func recheckFiles() async {
        guard canBrowse, !changingLibrary, libraryAvailable, let account = activeAccount else { return }
        fileCheckRevision += 1
        let revision = fileCheckRevision
        isCheckingFiles = true
        defer { if fileCheckRevision == revision { isCheckingFiles = false } }
        let layout = layout
        let ids = books.map(\.id)
        let matches = Dictionary(uniqueKeysWithValues: ids.map { ($0, localMatches.files(for: $0)) })
        let current = await archive.inventory(for: ids, account: archiveID(for: account), layout: layout)
        let matched = await archive.validMatches(matches)
        let linked = await archive.checkLinkedBookCopies(for: Set(ids), account: archiveID(for: account))
        let valid = matched.merging(linked.available) { matched, _ in matched }
        guard canBrowse, activeAccountID == account.id, self.layout == layout,
              fileCheckRevision == revision, !Task.isCancelled else { return }
        inventory = current
        scheduleLibrarySave()
        if discovery == nil && audioImport == nil && !books.isEmpty && !isScanning { scheduleDiscovery() }
        validLocalMatches = valid
        missingLinkedAudio = linked.missing
        exportedFiles = current.mapValues(\.files).filter { !$0.value.isEmpty }
        let saved = Set(titlePreferences.pendingIDs(for: account.id).lazy.filter {
            !(current[$0]?.files.isEmpty ?? true) || !(valid[$0]?.isEmpty ?? true)
        })
        if !saved.isEmpty { titlePreferences.clearPending(saved, account: account.id) }
    }

    func downloadStatus(for book: AudibleBook) -> LibraryDownloadStatus {
        let item = inventory[book.id]
        if !(item?.files.isEmpty ?? true) { return .downloaded }
        if !(validLocalMatches[book.id]?.isEmpty ?? true) { return .matched }
        if item?.hasPartial == true { return .partial }
        if item?.hadAudio == true || !localMatches.files(for: book.id).isEmpty || missingLinkedAudio[book.id] != nil { return .missing }
        return book.isDownloadable ? .notDownloaded : .unavailable
    }

    func originalFiles(for book: AudibleBook) -> [URL] {
        let matchedOriginals = (validLocalMatches[book.id] ?? []).filter {
            ["aax", "aaxc", "aa"].contains($0.pathExtension.lowercased())
        }
        return (inventory[book.id]?.originals ?? []) + matchedOriginals
    }

    func missingOutputFiles(for book: AudibleBook) -> [URL] {
        let paths = (inventory[book.id]?.missingFiles ?? []) + (missingLinkedAudio[book.id] ?? [])
        return Array(Set(paths)).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    func watchFiles() {
        guard initialLoad, !changingLibrary else { return }
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.scheduleFileCheck() }
        }
        outputWatcher = ArchiveWatcher(root: outputDirectory, changed: changed)
        if let matchDirectory = localMatches.directory, matchDirectory != outputDirectory {
            matchWatcher = ArchiveWatcher(root: matchDirectory, changed: changed)
        } else {
            matchWatcher = nil
        }
        scheduleFileCheck()
    }

    func scheduleFileCheck() {
        guard !changingLibrary else { return }
        scheduleDiscovery()
        // File events already arrive in batches. Keep one additional check pending.
        guard fileCheckTask == nil else { return }
        fileCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            self.fileCheckTask = nil
            if !Task.isCancelled { await self.recheckFiles() }
        }
    }

    private func startFallbackFileCheck() {
        fallbackFileCheck = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(self?.outputWatcher == nil ? 30 : 900))
                } catch {
                    return
                }
                guard let self else { return }
                if NSApplication.shared.isActive, self.signedIn, !self.isCheckingFiles, !self.isRefreshing,
                   !self.isTransferring, !self.inventory.isEmpty || !self.localMatches.manual.isEmpty || self.localMatches.directory != nil {
                    await self.recheckFiles()
                }
            }
        }
    }

    func scanMatches(in directory: URL) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        do {
            let files = try await media.scan(directory)
            let matches = try await Self.matchBooks(books, with: files)
            try Task.checkCancellation()
            localMatches.directory = directory
            localMatches.automatic = matches
            persistMatches()
            watchFiles()
            await recheckFiles()
        } catch is CancellationError {
            return
        } catch {
            show(tr("Couldn’t scan the folder"), error: error)
        }
    }

    @concurrent private nonisolated static func matchBooks(_ books: [AudibleBook], with files: [LocalAudioFile]) async throws -> [String: [URL]] {
        try LocalAudioIndex(files: files).matches(for: books)
    }

    func match(_ book: AudibleBook, to urls: [URL]) {
        localMatches.manual[book.id] = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        localMatches.excluded.remove(book.id)
        persistMatches()
    }

    func removeMatch(_ book: AudibleBook) {
        localMatches.manual.removeValue(forKey: book.id)
        localMatches.excluded.insert(book.id)
        persistMatches()
    }

    func unlinkFolder() {
        localMatches.directory = nil
        localMatches.automatic.removeAll()
        persistMatches()
        watchFiles()
    }

    func persistMatches() {
        guard let id = activeAccountID else { return }
        matchesByAccount[id] = localMatches
        save(matchesByAccount, as: "AccountMatches")
        scheduleFileCheck()
    }

    func localAudio(for book: AudibleBook) -> [URL] { localMatches.files(for: book.id) }
    func availableLocalAudio(for book: AudibleBook) -> [URL] { validLocalMatches[book.id] ?? [] }

    func addFiles(at urls: [URL]) async {
        guard !isPreparingFiles else { return }
        isPreparingFiles = true
        defer { isPreparingFiles = false }
        do {
            var new: [LocalAudioFile] = []
            var failed: [(url: URL, error: any Error)] = []
            for url in urls {
                do {
                    new.append(contentsOf: try await media.scan(url))
                } catch is CancellationError {
                    return
                } catch MediaError.toolsMissing {
                    throw MediaError.toolsMissing
                } catch {
                    failed.append((url, error))
                }
            }
            try Task.checkCancellation()
            guard !new.isEmpty else { throw failed.first?.error ?? ArchiveError.noAudio }
            let existing = Set(localFiles.map(\.id))
            var added = Set<LocalAudioFile.ID>()
            localFiles += new.filter { !existing.contains($0.id) && added.insert($0.id).inserted }
            if let first = failed.first {
                let title = failed.count == 1 ? tr("Couldn’t open {0}", first.url.lastPathComponent) : tr("Couldn’t open some items")
                show(title, error: first.error)
            }
        } catch is CancellationError {
            return
        } catch {
            show(tr("Couldn’t open the audio files"), error: error)
        }
    }

    func removeFiles(_ ids: Set<LocalAudioFile.ID>) {
        localFiles.removeAll { ids.contains($0.id) }
        selectedFiles.subtract(ids)
    }

    func requestMissingDownloads(customizing: Bool = false) {
        guard canDownloadMissing, let accountID = activeAccountID else { return }
        Task {
            guard canDownloadMissing, activeAccountID == accountID else { return }
            await recheckFiles()
            guard canRequestDownloads, activeAccountID == accountID,
                  !isRefreshing, !isScanning, !isCheckingFiles else { return }
            let missing = missingBooks
            guard !missing.isEmpty else {
                notice = Notice(title: tr("Library is up to date"), message: tr("Every eligible title has a saved or matched audio file."))
                return
            }
            if customizing {
                requestDownloads(missing, customizing: true, ensureAudio: true)
            } else {
                reviewBulkDownload(missing, scope: .missing, ensureAudio: true)
            }
        }
    }

    func reviewBulkDownload(_ books: [AudibleBook], scope: LibraryDownloadScope, ensureAudio: Bool = false) {
        let eligible = eligibleDownloads(books, includesAudio: ensureAudio || downloadOptions.downloadAudio)
        guard canRequestDownloads, !eligible.isEmpty, let accountID = activeAccountID else { return }
        if !ensureAudio, !downloadOptions.hasSelection {
            requestDownloads(books)
            return
        }
        let ignored = books.count - eligible.count
        var message = tr("{0} The batch uses your saved download options.", scope.description)
        if ignored > 0 {
            message += ignored == 1 ? tr(" One ignored title will be skipped.") : tr(" {0} ignored titles will be skipped.", ignored.formatted())
        }
        guard confirmLibraryDownload(
            count: eligible.count, message: message
        ) else { return }
        let loadedIDs = Set(self.books.map(\.id))
        guard activeAccountID == accountID, canRequestDownloads,
              eligible.allSatisfy({ loadedIDs.contains($0.id) }) else {
            notice = Notice(title: tr("The batch could not start"), message: tr("The library or download queue changed. Review your titles and choose the download again."))
            return
        }
        requestDownloads(eligible, ensureAudio: ensureAudio)
    }

    func requestSelectedDownloads(_ books: [AudibleBook]) {
        if books.count > 1 {
            reviewBulkDownload(books, scope: .selectedBooks)
        } else {
            requestDownloads(books)
        }
    }

    func reviewAddingToDownloadQueue(_ books: [AudibleBook]) {
        guard let accountID = activeAccountID, let runID = acceptingDownloadRunID else { return }
        let additions = downloadQueueAdditions(from: books)
        guard !additions.isEmpty, confirmLibraryDownload(
            count: additions.count, message: tr("These audiobooks use the running batch’s destination and options."), appending: true
        ) else { return }
        guard activeAccountID == accountID, acceptingDownloadRunID == runID,
              downloadQueueAdditions(from: additions).count == additions.count else {
            notice = Notice(title: tr("Couldn’t add the audiobooks"), message: tr("The running batch changed or finished. Review your titles and choose a download again."))
            return
        }
        addToDownloadQueue(additions)
    }

    private func confirmLibraryDownload(count: Int, message: String, appending: Bool = false) -> Bool {
        let alert = NSAlert()
        let titles = count == 1 ? tr("1 Audiobook") : tr("{0} Audiobooks", count.formatted())
        alert.messageText = appending ? tr("Add {0} to Queue?", titles) : tr("Download {0}?", titles)
        alert.informativeText = message
        alert.addButton(withTitle: appending ? tr("Add to Queue") : tr("Download"))
        alert.addButton(withTitle: tr("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func hasIncompleteDownload(for book: AudibleBook) -> Bool {
        inventory[book.id]?.hasPartial == true
    }

    func restartDownloads(_ books: [AudibleBook]) {
        let resumable = eligibleDownloads(books, includesAudio: true).filter { hasIncompleteDownload(for: $0) }
        guard canRequestDownloads, !resumable.isEmpty else { return }
        downloadRequest = DownloadRequest(books: resumable, restartsIncomplete: true, requestsAudio: true)
    }

    func requestDownloads(_ books: [AudibleBook], customizing: Bool = false, ensureAudio: Bool = false) {
        guard canRequestDownloads, !books.isEmpty else { return }
        if customizing {
            downloadRequest = DownloadRequest(books: books, requestsAudio: ensureAudio)
            return
        }
        var options = downloadOptions
        if ensureAudio { options.downloadAudio = true }
        guard options.hasSelection else {
            notice = Notice(title: tr("Choose What to Download"), message: tr("Use a Download As command or choose what to save in Downloads settings."))
            return
        }
        startDownloads(for: books, options: options)
    }

    func startDownloads(
        for books: [AudibleBook], options: DownloadOptions, restartsIncomplete: Bool = false, repairsArchive: Bool = false,
        existingFiles: ExistingFiles? = nil, audioOptions: AudibleAPIOptions? = nil, forceRemoteAudio: Bool = false,
        conversion: ConversionPreferences? = nil, archiveLayout: ArchiveLayout? = nil, rememberOptions: Bool = false,
        preset: DownloadPresetChoice? = nil
    ) {
        guard canStartDownloads, options.hasSelection, !restartsIncomplete || options.downloadAudio,
              let account = activeAccount else { return }
        let books = eligibleDownloads(books, includesAudio: options.downloadAudio)
        guard !books.isEmpty else {
            show(tr("Downloads Ignored"), error: IgnoredDownloadsError())
            return
        }
        let work = books.map { book in
            TransferWork.library(book, matches: restartsIncomplete || repairsArchive || forceRemoteAudio ? [] : sourceFiles(for: book))
        }
        let jobLimit = options.makesConversion
            ? min(transferPreferences.jobLimit, transferPreferences.conversionJobLimit)
            : transferPreferences.jobLimit
        var preferences = transferPreferences
        if let existingFiles { preferences.existingFiles = existingFiles }
        let destination = archiveLayout ?? layout
        let conversion = conversion ?? conversionPreferences
        if options.makesConversion, let issue = shelfSettings.autoUpload ? conversion.presetError : conversion.configurationError {
            notice = Notice(title: tr("Check Conversion Settings"), message: issue)
            return
        }
        if rememberOptions, destination.root.standardizedFileURL != outputDirectory.standardizedFileURL {
            Task {
                if await changeDestination(destination.root) {
                    startDownloads(for: books, options: options, restartsIncomplete: restartsIncomplete,
                                   repairsArchive: repairsArchive, existingFiles: existingFiles, audioOptions: audioOptions,
                                   forceRemoteAudio: forceRemoteAudio, conversion: conversion,
                                   archiveLayout: destination, rememberOptions: true, preset: preset)
                }
            }
            return
        }
        if rememberOptions {
            folderTemplate = destination.template
            setDownloadDefaults(options, conversion, preset: preset)
        }
        run(
            TransferBatch(
                work: work, account: account, apiOptions: audioOptions ?? apiOptions, layout: destination, options: options,
                conversion: conversion, appleBooks: appleBooksDestination,
                preferences: preferences, jobLimit: jobLimit, repairsArchive: repairsArchive ? true : nil,
                forcesRemoteAudio: forceRemoteAudio ? true : nil
            ), restartIncomplete: restartsIncomplete
        )
    }

    func downloadMissingPDFs() async {
        guard canRequestDownloads, let account = activeAccount else { return }
        let candidates = books.filter(\.hasPDF)
        let destination = layout
        let saved = await archive.inventory(for: candidates.map(\.id), account: archiveID(for: account), layout: destination)
        let missing = candidates.filter { saved[$0.id]?.hasPDF != true }
        guard !Task.isCancelled, canRequestDownloads, activeAccount?.id == account.id, layout == destination else { return }
        guard !missing.isEmpty else {
            notice = Notice(title: tr("No Missing PDFs"), message: tr("The loaded library has no unsaved companion PDFs in this archive."))
            return
        }
        let alert = NSAlert()
        alert.messageText = missing.count == 1 ? tr("Download 1 Missing PDF?") : tr("Download {0} Missing PDFs?", missing.count.formatted())
        alert.informativeText = tr("DownAudible will save the companion PDFs and keep existing audio files.")
        alert.addButton(withTitle: tr("Download PDFs"))
        alert.addButton(withTitle: tr("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, canRequestDownloads,
              activeAccount?.id == account.id, layout == destination else { return }
        var options = DownloadOptions()
        options.downloadAudio = false
        options.downloadPDF = true
        startDownloads(for: missing, options: options, existingFiles: .reuse)
    }

    func previewSourceFormat(for book: AudibleBook, downloadingAudio: Bool) -> String? {
        let matched = validLocalMatches[book.id]?.first
        let usesOriginal = !downloadingAudio || transferPreferences.existingFiles == .reuse
        let original = usesOriginal ? inventory[book.id]?.originals.first : nil
        return (original ?? matched)?.pathExtension.lowercased()
    }

    private func sourceFiles(for book: AudibleBook) -> [URL] {
        if let paths = validLocalMatches[book.id], !paths.isEmpty { return paths }
        if transferPreferences.existingFiles == .reuse { return inventory[book.id]?.originals ?? [] }
        return []
    }

    func startConversion(_ files: [LocalAudioFile]) async {
        let needsActivationBytes = files.contains { $0.format == "aax" }
        guard !needsActivationBytes || hasValidActivationBytes else {
            show(tr("Check the activation bytes"), error: ArchiveError.invalidActivation)
            return
        }
        let account = activeAccount
        var batch = TransferBatch(
            work: files.map(TransferWork.local), account: account, apiOptions: apiOptions,
            layout: layout, options: DownloadOptions(), conversion: conversionPreferences,
            appleBooks: appleBooksDestination, preferences: transferPreferences, jobLimit: transferPreferences.conversionJobLimit
        )
        batch.activation = needsActivationBytes ? enteredActivationBytes : nil
        if let account {
            let titles = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let matches = titles.mapValues { localAudio(for: $0) }
            let owners = await archive.bookFileOwners(for: Set(files.map { $0.url.standardizedFileURL }),
                                                      account: archiveID(for: account), matches: matches)
            batch.localBookOwners = owners.compactMapValues { owner in
                titles[owner.0].map { BookFileOwner(book: $0, isExcerpt: owner.1) }
            }
        }
        guard !Task.isCancelled, activeAccount?.id == account?.id else { return }
        run(batch)
    }

    var canOpenBookEditor: Bool {
        didRestoreTransfers && !isTransferring && !isFinishingForQuit && !isPreparingFiles
            && bookEditRequest == nil && downloadRequest == nil
    }

    func editBook(_ book: AudibleBook) {
        guard canOpenBookEditor, let account = activeAccount else { return }
        let matches = (validLocalMatches[book.id] ?? []).map { StoredAudio(url: $0, asin: nil) }
        bookEditRequest = BookEditRequest(
            origin: .library(book), localAudio: matches, account: account, apiOptions: apiOptions, destination: layout
        )
    }

    func editBook(_ files: [LocalAudioFile]) {
        guard canOpenBookEditor else { return }
        let ordered = files.sorted { lhs, rhs in
            let order = lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent)
            return order == .orderedSame ? lhs.url.path < rhs.url.path : order == .orderedAscending
        }
        guard let first = ordered.first else { return }
        let usesActivation = ordered.contains { $0.format == "aax" }
        guard !usesActivation || hasValidActivationBytes else {
            show(tr("Check the activation bytes"), error: ArchiveError.invalidActivation)
            return
        }
        let firstTitle = ArchiveTitle(first)
        let title = ordered.count == 1 ? firstTitle : ArchiveTitle(
            title: first.collectionTitle ?? firstTitle.title, author: first.collectionAuthor ?? firstTitle.author,
            asin: first.asin, metadata: firstTitle.metadata
        )
        bookEditRequest = BookEditRequest(
            origin: .local(title), localAudio: ordered.map { StoredAudio(url: $0.url, asin: $0.asin) },
            account: activeAccount, apiOptions: apiOptions, destination: layout,
            activationBytes: usesActivation ? enteredActivationBytes : nil
        )
    }

    func prepareBookEdit(_ request: BookEditRequest) async throws -> PreparedBookEdit? {
        try await archive.prepareBookEdit(
            request.origin, localAudio: request.localAudio, account: request.account.map(archiveID(for:)),
            audible: client(for: request.account, with: request.apiOptions), layout: request.destination,
            activationBytes: request.activationBytes
        )
    }

    func chapterRepair(for request: BookEditRequest, file: URL?) async throws -> ChapterRepair {
        try await client(for: request.account, with: request.apiOptions).chapterRepair(asin: request.chapterASIN, file: file)
    }

    func repairBookEdit(
        _ prepared: PreparedBookEdit, request: BookEditRequest, selection: ChapterRepairSelection
    ) async throws -> PreparedBookEdit {
        try await archive.repairBookEdit(
            prepared, origin: request.origin, audible: client(for: request.account, with: request.apiOptions),
            activationBytes: request.activationBytes, selection: selection
        )
    }

    func previewBookSection(
        _ section: BookEditSection, at position: BookPreviewPosition, source: BookEditSource,
        request: BookEditRequest, to destination: URL
    ) async throws {
        try await archive.previewBookSection(
            section, at: position, source: source, book: request.origin.book,
            audible: client(for: request.account, with: request.apiOptions),
            activationBytes: request.activationBytes, to: destination
        )
    }

    func downloadOriginalForBookEdit(_ request: BookEditRequest) -> UUID? {
        guard canStartDownloads, let book = request.origin.book, book.isDownloadable,
              request.account?.id == activeAccountID, !hasTitleRule(.ignored, for: book.id) else { return nil }
        let batch = TransferBatch(
            work: [.library(book, matches: [])], account: request.account, apiOptions: request.apiOptions,
            layout: request.destination, options: DownloadOptions(), conversion: conversionPreferences,
            appleBooks: .off, preferences: transferPreferences, jobLimit: 1
        )
        run(batch)
        return isTransferring ? transfers.first?.id : nil
    }

    func convertEditedBook(_ request: BookEditRequest, prepared: PreparedBookEdit, excludedSections: Set<Int>) -> Bool {
        guard !isTransferring, !isFinishingForQuit, request.destination.isValid,
              excludedSections.count < prepared.layout.sections.count else { return false }
        var conversion = conversionPreferences.outputs[0]
        conversion.format = .m4b
        conversion.chapterMode = .single
        conversion.moveAAXToTrash = false
        if prepared.chapterRepair != nil { conversion.embedChapters = true }
        let work = BookEditWork(
            origin: request.origin, sources: prepared.sources, audibleChapters: prepared.audibleChapters,
            edit: BookEdit(layout: prepared.layout, excludedSections: excludedSections, chapterRepair: prepared.chapterRepair)
        )
        var batch = TransferBatch(
            work: [.editedBook(work)], account: request.account, apiOptions: request.apiOptions,
            layout: request.destination, options: DownloadOptions(), conversion: conversion,
            appleBooks: appleBooksDestination, preferences: transferPreferences, jobLimit: 1
        )
        batch.activation = request.activationBytes
        run(batch)
        return isTransferring
    }

    func downloadQueueAdditions(from books: [AudibleBook]) -> [AudibleBook] {
        guard canAddToDownloadQueue, let batch = lastBatch else { return [] }
        let libraryIDs = Set(self.books.map(\.id))
        var queuedIDs = Set(batch.work.compactMap(\.bookID))
        return eligibleDownloads(books, includesAudio: batch.options.downloadAudio)
            .filter { libraryIDs.contains($0.id) && queuedIDs.insert($0.id).inserted }
    }

    func addToDownloadQueue(_ books: [AudibleBook]) {
        let additions = downloadQueueAdditions(from: books)
        guard !additions.isEmpty, var batch = lastBatch else { return }
        let firstNewIndex = batch.work.count
        batch.work += additions.map { .library($0, matches: sourceFiles(for: $0)) }
        let destination = scheduledTransferIndices.first.flatMap { transfers[$0].downloadDestination }
        transfers += additions.map { Transfer(title: $0.title, downloadDestination: destination) }
        scheduledTransferIndices.append(contentsOf: firstNewIndex..<batch.work.count)
        lastBatch = batch
        transferHistorySelection = nil
        pacingWait?.cancel()
        scheduleQueueSave()
    }

    func cancelBatch() {
        acceptingDownloadRunID = nil
        transferHistorySelection = nil
        activeTransfer?.cancel()
    }

    func selectTransferHistory(_ historyID: UUID?) {
        guard historyID == nil || transferHistory.contains(where: { $0.id == historyID }) else { return }
        transferHistorySelection = historyID
    }

    func selectHistoryForNotification(_ ids: Set<UUID>) {
        if transfers.contains(where: { ids.contains($0.id) }) {
            transferHistorySelection = nil
        } else {
            transferHistorySelection = transferHistory.first { entry in
                entry.transfers.contains { ids.contains($0.id) }
            }?.id
        }
    }

    func showNotifiedTransfers(_ ids: [UUID]) {
        transferNotificationSelection = TransferNotificationSelection(transferIDs: Set(ids))
        page = .transfers
    }

    func didShowNotifiedTransfers(_ selectionID: UUID) {
        guard transferNotificationSelection?.id == selectionID else { return }
        transferNotificationSelection = nil
    }

    func previewTransferSound(for event: TransferFeedbackEvent) throws {
        try completionSoundPlayer.play(transferFeedback[event].sound)
    }

    func installTransferSound(from url: URL, for event: TransferFeedbackEvent) async throws {
        let chosenFile = try await QueueCompletionSoundPlayer.importCustomSound(from: url)
        var settings = transferFeedback[event]
        let previousFile = settings.sound.customFile
        settings.sound.source = .custom
        settings.sound.customFile = chosenFile
        transferFeedback[event] = settings
        if let previousFile { QueueCompletionSoundPlayer.removeCustomSound(previousFile) }
    }

    func setTransferDelivery(_ delivery: TransferFeedbackPreferences.Delivery, for event: TransferFeedbackEvent) {
        transferFeedback[event].setDelivery(delivery)
    }

    func cancelTransfer(_ id: UUID) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        activeJobs[id]?.cancel()
        if case .waiting = transfers[index].status {
            transfers[index].status = .cancelled
            transfers[index].paceResumeAt = nil
            transfers[index].audibleRetry = nil
            pacingWait?.cancel()
            scheduleQueueSave()
        }
    }

    func cancelAndSaveTransfersForQuit() async throws {
        isFinishingForQuit = true
        acceptingDownloadRunID = nil
        activeTransfer?.cancel()
        await activeTransfer?.value
        queueSaveTask?.cancel()
        queueSaveTask = nil
        try await saveQueue()
        try await flushLibrary()
    }

    func resumeAfterCancelledQuit() { isFinishingForQuit = false }

    func waitForTransfersBeforeUpdating() async throws {
        while true {
            while let activeTransfer { await activeTransfer.value }
            guard hasPendingQueueWrite else { return }
            queueSaveTask?.cancel()
            queueSaveTask = nil
            try await saveQueue()
        }
    }

    func addToAppleBooks(_ files: [URL]) async {
        do {
            try await AppleBooks.open(files, activate: true)
        } catch {
            show(tr("Couldn’t open files in Books"), error: error)
        }
    }

    func retryBatch() { retryTransfers(displayedTransfers.map(\.id), historyID: transferHistorySelection) }

    static func retryFolderAlert(_ folders: [URL], current: URL) -> NSAlert {
        let prompt = NSAlert()
        prompt.messageText = tr("Where should DownAudible save these downloads?")
        prompt.informativeText = tr("Current folder\n{0}\n\nSaved for these downloads\n{1}\n\nSwitching folders leaves the original partial audio in place and resumes any partial audio in the current folder.", current.path, folders.map(\.path).joined(separator: "\n"))
        prompt.addButton(withTitle: tr("Use Current Folder"))
        prompt.addButton(withTitle: folders.count == 1 ? tr("Use Original Folder") : tr("Use Original Folders"))
        prompt.addButton(withTitle: tr("Cancel"))
        return prompt
    }

    private func confirmRetryFolders(_ groups: [URL: [Int]], current: URL, restart: Bool) -> Set<Int>? {
        let folders = groups.keys.sorted { $0.path < $1.path }
        let currentPath = PortableArchive.normalizedRoot(current).path
        let different = folders.filter { PortableArchive.normalizedRoot($0).path != currentPath }
        var redirected = Set<Int>()
        if !different.isEmpty {
            let prompt = Self.retryFolderAlert(folders, current: current)
            switch prompt.runModal() {
            case .alertFirstButtonReturn: redirected = Set(different.flatMap { groups[$0] ?? [] })
            case .alertSecondButtonReturn: break
            default: return nil
            }
        }
        let retained = redirected.isEmpty ? folders : folders.filter { !different.contains($0) }
        if restart && !retained.isEmpty {
            let prompt = NSAlert()
            prompt.messageText = tr("Restart the downloads staying in their original folder?")
            prompt.informativeText = tr("This removes their partial audio. Files already saved stay available.\n\n")
                + retained.map(\.path).joined(separator: "\n")
            prompt.addButton(withTitle: tr("Restart Downloads")).hasDestructiveAction = true
            prompt.addButton(withTitle: tr("Cancel"))
            guard prompt.runModal() == .alertFirstButtonReturn else { return nil }
        }
        return redirected
    }

    func retryTransfers(_ ids: [UUID], restartIncomplete: Bool = false, historyID: UUID? = nil) {
        guard canRetryBatch(historyID) else { return }
        let historicalBatch = transferHistory.first { $0.id == historyID }
        guard var batch = historicalBatch?.batch ?? lastBatch else { return }
        let items = historicalBatch?.transfers ?? transfers
        let ids = Set(ids)
        let selected = items.indices.filter {
            let item = items[$0]
            return ids.contains(item.id) && item.canRetry && (!restartIncomplete || item.canRestart)
        }
        guard !selected.isEmpty else { return }
        guard batch.layout.isValid else {
            show(tr("Check the folder and filename templates"), error: ArchiveError.invalidTemplate)
            return
        }
        let current = outputDirectory
        let groups = batch.downloadGroups(items, indices: selected)
        guard let redirect = confirmRetryFolders(groups, current: current, restart: restartIncomplete),
              canRetryBatch(historyID), !maintenanceBusy, !changingLibrary, !readOnlyLibrary, libraryAvailable,
              current == outputDirectory else { return }
        let latest = historyID == nil ? transfers : transferHistory.first { $0.id == historyID }?.transfers
        guard let latest, latest.map(\.id) == items.map(\.id),
              batch.downloadGroups(latest, indices: selected) == groups,
              selected.allSatisfy({ latest[$0].canRetry && (!restartIncomplete || latest[$0].canRestart) }) else { return }
        for index in selected {
            if case .library(let book, _) = batch.work[index], activeAccountID == batch.account?.id {
                let requiresDownload = restartIncomplete || batch.repairsArchive == true || batch.forcesRemoteAudio == true
                batch.work[index] = .library(book, matches: requiresDownload ? [] : sourceFiles(for: book))
            }
        }
        if selected.contains(where: { batch.work[$0].acceptsEnteredActivation }) {
            guard hasValidActivationBytes else {
                show(tr("Check the activation bytes"), error: ArchiveError.invalidActivation)
                return
            }
            batch.activation = enteredActivationBytes
        }
        if let historicalBatch {
            transferHistory.removeAll { $0.id == historicalBatch.id }
            archiveCurrentTransfers()
            transfers = historicalBatch.transfers
        }
        batch.automated = false
        batch.prepareRetry(&transfers, indices: selected, redirect: redirect, to: current, restart: restartIncomplete)
        run(batch, indices: selected)
    }

    func clearCompletedTransfers() {
        let ids = displayedTransfers.compactMap { transfer in
            if case .done(_, nil) = transfer.status { return transfer.id }
            return nil
        }
        removeTransfers(ids, historyID: transferHistorySelection)
    }

    func removeTransfers(_ ids: [UUID], historyID: UUID? = nil) {
        guard canRemoveTransfers, !ids.isEmpty else { return }
        let ids = Set(ids)
        if let historyID {
            guard let index = transferHistory.firstIndex(where: { $0.id == historyID }) else { return }
            var entry = transferHistory[index]
            let kept = entry.transfers.indices.filter { !ids.contains(entry.transfers[$0].id) }
            if kept.isEmpty {
                transferHistory.remove(at: index)
                if transferHistorySelection == historyID { transferHistorySelection = nil }
            } else {
                entry.transfers = kept.map { entry.transfers[$0] }
                entry.batch.work = kept.map { entry.batch.work[$0] }
                transferHistory[index] = entry
            }
            scheduleQueueSave()
            return
        }
        guard var batch = lastBatch else { return }
        let kept = transfers.indices.filter { !ids.contains(transfers[$0].id) }
        transfers = kept.map { transfers[$0] }
        batch.work = kept.map { batch.work[$0] }
        lastBatch = batch.work.isEmpty ? nil : batch
        scheduleQueueSave()
    }

    func chooseLogFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "DownAudible Transfers.txt"
        panel.prompt = tr("Choose")
        if panel.runModal() == .OK { transferPreferences.logFile = panel.url }
    }

    func exportLibrary(_ format: LibraryExportFormat, visibleBooks: [AudibleBook]? = nil) async {
        let titles = visibleBooks ?? books
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        let name = visibleBooks == nil ? "Audible Library" : "Audible Library Results"
        panel.nameFieldStringValue = "\(name).\(format.rawValue)"
        if visibleBooks != nil {
            panel.message = titles.count == 1 ? tr("Export the visible audiobook.")
                : tr("Export the {0} visible audiobooks.", titles.count.formatted())
        }
        panel.prompt = tr("Export")
        guard panel.runModal() == .OK, let path = panel.url else { return }
        do {
            try await format.write(titles, to: path)
        } catch {
            show(tr("Couldn’t export the library"), error: error)
        }
    }

    var showingArchiveVerification = false
    var portableArchiveRequest: PortableArchiveRequest?
    var titleCheckRequest: TitleCheckRequest?
    var annotationsRequest: AnnotationsRequest?
    var goodreadsExport: GoodreadsExport?
    var qualityAudit: QualityAuditScope?

    func listeningClient(for account: SavedAudibleAccount) -> AudibleClient { client(for: account) }

    func requestTitleCheck(_ book: AudibleBook) {
        guard let account = activeAccount, signedIn else { return }
        titleCheckRequest = TitleCheckRequest(book: book, marketplace: account.marketplace, client: client(for: account))
    }

    func requestAnnotations(_ book: AudibleBook) {
        guard let account = activeAccount, signedIn else { return }
        annotationsRequest = AnnotationsRequest(book: book, account: account.name, client: client(for: account))
    }

    func qualityAuditScope() -> QualityAuditScope? {
        guard signedIn, let account = activeAccount else { return nil }
        var options = apiOptions
        options.quality = .best
        let candidates = books.compactMap { book -> QualityAuditScope.Input? in
            let files = (exportedFiles[book.id, default: []] + localAudio(for: book)).filter { file in
                ["m4b", "m4a", "mp3", "aax", "aaxc"].contains(file.pathExtension.lowercased())
            }
            return files.isEmpty ? nil : .init(book: book, files: Array(Set(files)))
        }
        return QualityAuditScope(accountID: account.id, accountName: account.name, client: client(for: account, with: options),
                                 layout: layout, inputs: candidates)
    }

    func queueQualityUpgrades(_ choices: Set<AudibleBook.ID>, from scope: QualityAuditScope) throws {
        guard let account = activeAccount, signedIn, account.id == scope.accountID, layout == scope.layout,
              (account.widevineEnabled == true) == (scope.client.options.preferWidevine == true) else {
            throw QualityAuditError.scopeChanged
        }
        guard canRequestDownloads else { throw ArchiveVerificationError.transfersRunning }
        guard layout.isValid else { throw ArchiveError.invalidTemplate }
        let titles = books.filter { choices.contains($0.id) && $0.isDownloadable }
        guard !titles.isEmpty else { throw QualityAuditError.scopeChanged }
        let eligible = eligibleDownloads(titles, includesAudio: true)
        guard !eligible.isEmpty else { throw IgnoredDownloadsError() }
        startDownloads(for: eligible, options: DownloadOptions(), existingFiles: .saveNewCopy,
                       audioOptions: scope.client.options, forceRemoteAudio: true)
    }

    func deviceRegistration(for account: SavedAudibleAccount) async throws -> AudibleClient.DeviceConfirmation {
        guard canChangeAndroidSignIn(for: account) else { throw AccountError.busy }
        let confirmation = try await client(for: account).deviceRegistration()
        guard confirmation.registration.marketplace == account.marketplace.rawValue else { throw AudibleError.accountMismatch }
        return confirmation
    }

    func deregisterDevice(for account: SavedAudibleAccount, expected: AudibleClient.DeviceConfirmation) async throws {
        guard canChangeAndroidSignIn(for: account) else { throw AccountError.busy }
        accountBusy = true
        defer { accountBusy = false }
        let client = client(for: account)
        try await client.deregisterDevice(expected: expected)
        finishSigningOut(account)
    }

    var canVerifyArchive: Bool {
        signedIn && activeAccount != nil && !books.isEmpty && !isRefreshing && !isScanning
            && !isTransferring && downloadRequest == nil
    }

    func verifyArchive(
        progress: @escaping @MainActor @Sendable (Int, Int) -> Void
    ) async throws -> ArchiveVerificationReport {
        guard let account = activeAccount, canVerifyArchive else {
            throw isTransferring ? ArchiveVerificationError.transfersRunning : ArchiveVerificationError.archiveChanged
        }
        let layout = layout
        let archiveAccount = archiveID(for: account)
        #if HELP_SCREENSHOTS
        if let helpScreenshotArchive {
            await archive.seedHelpScreenshotAudio(helpScreenshotArchive, account: archiveAccount, layout: layout)
        }
        #endif
        let books = books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        var matches: [String: [URL]] = [:]
        for book in books { matches[book.id] = localMatches.files(for: book.id) }
        let issues = try await archive.verifyArchive(
            books: books, account: archiveAccount, layout: layout, matches: matches
        ) { checked, total in
            await progress(checked, total)
        }
        guard signedIn, activeAccountID == account.id, self.layout == layout else {
            throw ArchiveVerificationError.archiveChanged
        }
        return ArchiveVerificationReport(accountID: account.id, layout: layout, checkedCount: books.count, issues: issues)
    }

    func startArchiveRepair(_ report: ArchiveVerificationReport, selecting selection: Set<AudibleBook.ID>) throws {
        guard signedIn, let account = activeAccount, account.id == report.accountID, layout == report.layout else {
            throw ArchiveVerificationError.archiveChanged
        }
        guard canStartDownloads && downloadRequest == nil else { throw ArchiveVerificationError.transfersRunning }
        guard layout.isValid else { throw ArchiveError.invalidTemplate }
        let allowed = Set(report.issues.filter(\.canRepair).map(\.id)).intersection(selection)
        let titles = books.filter { allowed.contains($0.id) && $0.isDownloadable }
        guard !titles.isEmpty else { throw ArchiveVerificationError.archiveChanged }
        let eligible = eligibleDownloads(titles, includesAudio: true)
        guard !eligible.isEmpty else { throw IgnoredDownloadsError() }
        var options = DownloadOptions()
        options.convert = downloadOptions.convert
        options.keepOriginal = downloadOptions.keepOriginal
        startDownloads(for: eligible, options: options, repairsArchive: true)
    }

    func show(_ title: String, error: any Error) {
        notice = Notice(title: title, message: error.localizedDescription)
    }

    func exportPortableArchive(checksums: Bool) async throws -> Int {
        guard let account = activeAccount, !isTransferring else { throw ArchiveVerificationError.archiveChanged }
        let matches = Dictionary(books.map { ($0.id, localMatches.files(for: $0.id)) },
                                 uniquingKeysWith: { first, _ in first })
        return try await archive.exportPortableArchive(
            books: books, account: archiveID(for: account), marketplace: account.marketplace.rawValue,
            layout: layout, matches: matches, checksums: checksums
        )
    }

    func readPortableArchive(in root: URL) async throws -> [PortableArchiveBook] {
        try await archive.readPortableArchive(in: root)
    }

    func attachPortableArchive(_ books: [PortableArchiveBook], in root: URL) async throws -> Int {
        guard let account = activeAccount, !isTransferring else { throw ArchiveVerificationError.archiveChanged }
        guard books.contains(where: { $0.marketplace == account.marketplace.rawValue }) else {
            throw PortableArchiveError.accountMarketplace
        }
        guard await changeDestination(root), account.id == activeAccountID else { throw CancellationError() }
        let attachedLayout = ArchiveLayout(root: root, template: folderTemplate, filenameStyle: filenameStyle,
                                           filenameLength: filenameLength, naming: outputNaming)
        let count = try await archive.attachPortableArchive(
            books, account: archiveID(for: account), marketplace: account.marketplace.rawValue, layout: attachedLayout
        )
        try Task.checkCancellation()
        guard activeAccountID == account.id, !isTransferring else { throw ArchiveVerificationError.archiveChanged }
        await recheckFiles()
        return count
    }

    func portableBackupPlan(from backup: URL) async throws -> PortableArchivePlan {
        guard !isTransferring else { throw ArchiveVerificationError.transfersRunning }
        return try await archive.portableBackupPlan(
            from: PortableArchive.normalizedRoot(backup), to: PortableArchive.normalizedRoot(outputDirectory)
        )
    }

    func portablePlayerPlan(_ books: [AudibleBook], to destination: URL) async throws -> PortableArchivePlan {
        guard let account = activeAccount else { throw ArchiveVerificationError.archiveChanged }
        let matches = Dictionary(books.map { ($0.id, localMatches.files(for: $0.id)) },
                                 uniquingKeysWith: { first, _ in first })
        return try await archive.portablePlayerPlan(
            books: books, account: archiveID(for: account), layout: layout, matches: matches,
            destination: PortableArchive.normalizedRoot(destination)
        )
    }

    func performPortableCopy(_ plan: PortableArchivePlan) async throws -> Int {
        guard !isTransferring else { throw ArchiveVerificationError.transfersRunning }
        let count = try await archive.performPortableCopy(plan)
        await recheckFiles()
        return count
    }

    func exportCue(for url: URL) async {
        do {
            let sheet = try await CueSheet.write(for: url)
            NSWorkspace.shared.activateFileViewerSelecting([sheet])
        } catch {
            show(tr("Couldn’t export the CUE sheet"), error: error)
        }
    }

    func connectShelf(server: String, token: String) async throws {
        let address = try ShelfClient.serverURL(server).absoluteString
        let supplied = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = supplied.isEmpty ? try ShelfCredentials.read(address) ?? "" : supplied
        let client = try ShelfClient(server: address, token: secret)
        let libraries = try await client.libraries()
        if !supplied.isEmpty { try ShelfCredentials.save(secret, server: address) }
        if shelfSettings.server != address {
            shelfSettings.libraryID = ""
            shelfSettings.folderID = ""
            shelfSettings.autoUpload = false
        }
        shelfSettings.server = address
        shelfLibraries = libraries
        let selected = libraries.first { $0.id == shelfSettings.libraryID }
        useShelfLibrary((selected ?? libraries.first)?.id ?? "")
    }

    func forgetShelfToken() throws {
        guard !shelfSettings.server.isEmpty else { return }
        try ShelfCredentials.remove(shelfSettings.server)
        shelfTask?.cancel()
        shelfLibraries = []
        shelfSettings = ShelfSettings()
    }

    func useShelfLibrary(_ id: String) {
        let library = shelfLibraries.first { $0.id == id }
        shelfSettings.libraryID = library?.id ?? ""
        shelfSettings.libraryName = library?.name ?? ""
        let folder = library?.folders.first { $0.id == shelfSettings.folderID } ?? library?.folders.first
        useShelfFolder(folder?.id ?? "")
    }

    func useShelfFolder(_ id: String) {
        let folder = shelfLibraries.first { $0.id == shelfSettings.libraryID }?.folders.first { $0.id == id }
        shelfSettings.folderID = folder?.id ?? ""
        shelfSettings.folderName = folder?.fullPath ?? ""
        sendShelfUploads()
    }

    func showShelfChoiceWarning() {
        let alert = NSAlert()
        alert.messageText = tr("Choose a conversion in Audiobookshelf settings")
        alert.informativeText = tr("The selected conversion was removed. No substitute was uploaded.")
        alert.runModal()
    }

    func queueShelfBooks(_ books: [AudibleBook]) async {
        do {
            guard let account = activeAccount, let destination = shelfSettings.destination else { throw ShelfError.destination }
            let root = layout
            var output: ConversionPreferences?
            if conversionPreferences.outputs.count > 1 || conversionPreferences.uploadOutput == nil {
                let choice = NSAlert()
                choice.messageText = tr("Choose a conversion to upload")
                let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
                let settings = conversionPreferences
                picker.addItems(withTitles: settings.outputs.indices.map { settings.label(at: $0) })
                picker.selectItem(at: settings.outputs.firstIndex { $0.outputID == settings.uploadID } ?? 0)
                picker.setAccessibilityLabel(tr("Conversion to upload"))
                choice.accessoryView = picker
                choice.addButton(withTitle: tr("Upload"))
                choice.addButton(withTitle: tr("Cancel"))
                guard choice.runModal() == .alertFirstButtonReturn else { return }
                output = settings.outputs[picker.indexOfSelectedItem]
            }
            let includePDF = shelfSettings.includePDFs
            var items: [ShelfBook] = []
            for book in books {
                if let item = await archive.shelfBook(
                    book, account: archiveID(for: account), layout: root, matches: localAudio(for: book), output: output, includePDF: includePDF
                ) { items.append(item) }
            }
            guard !items.isEmpty else { throw ShelfError.noFiles }
            try await shelfQueue.add(items, to: destination)
            await refreshShelfUploads()
            showShelfUploads = true
            sendShelfUploads()
        } catch {
            show(tr("Couldn’t queue Audiobookshelf uploads"), error: error)
        }
    }

    func refreshShelfUploads() async {
        do { shelfUploads = try await shelfQueue.list() } catch {
            show(tr("Couldn’t read the Audiobookshelf queue"), error: error)
        }
    }

    func retryShelfUploads() async {
        guard let destination = shelfSettings.destination else { return }
        do {
            try await shelfQueue.repeatFailed(for: destination)
            await refreshShelfUploads()
            sendShelfUploads()
        } catch {
            show(tr("Couldn’t retry Audiobookshelf uploads"), error: error)
        }
    }

    func clearSentShelfUploads() async {
        do {
            try await shelfQueue.clearSent()
            await refreshShelfUploads()
        } catch {
            show(tr("Couldn’t clear completed Audiobookshelf uploads"), error: error)
        }
    }

    func sendShelfUploads() {
        guard !readOnlyLibrary, !changingLibrary, libraryAvailable, shelfTask == nil, let destination = shelfSettings.destination,
              shelfUploads.contains(where: { $0.state == .waiting && $0.destination == destination })
        else { return }
        shelfTask = Task {
            defer {
                shelfTask = nil
                if shelfSettings.destination != destination { sendShelfUploads() }
            }
            do {
                guard let token = try ShelfCredentials.read(destination.server) else { throw ShelfError.token }
                while shelfSettings.destination == destination, try await shelfQueue.sendNext(to: destination, token: token, didStart: {
                    [weak self] in await self?.refreshShelfUploads()
                }) {
                    await refreshShelfUploads()
                }
            } catch {
                show(tr("Couldn’t send Audiobookshelf uploads"), error: error)
            }
            await refreshShelfUploads()
        }
    }

    func save<Value: Encodable>(_ value: Value, as key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    static func load<Value: Decodable>(_ key: String, from defaults: UserDefaults) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }
}

extension WorkspaceModel {
    private func scheduleDiscovery() {
        #if !HELP_SCREENSHOTS
        discovery?.cancel()
        discovery = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            await self.reviewAudio(in: self.outputDirectory, automatic: true)
            if !Task.isCancelled { self.discovery = nil }
        }
        #endif
    }

    var canReviewAudio: Bool {
        canRemoveAccounts && !changingLibrary && !readOnlyLibrary && libraryAvailable && activeAccount != nil
            && !books.isEmpty && audioImport == nil && downloadRequest == nil && bookEditRequest == nil && !isFinishingForQuit
    }

    func reviewAudio(in folder: URL, automatic: Bool = false) async {
        guard !automatic || NSApp.isActive else { return }
        guard canReviewAudio, let account = activeAccount else { return }
        if !automatic {
            discovery?.cancel()
            isScanning = true
            await recheckFiles()
        }
        defer { if !automatic { isScanning = false } }
        let current = layout
        let key = "ReviewedFiles.\(libraryID).\(account.id)"
        let dismissed: [URL: FileRevision] = Self.load(key, from: defaults) ?? [:]
        let linked = matchesByAccount.values.flatMap { Array($0.manual.values) + Array($0.automatic.values) }
        let known = Set(exportedFiles.keys).union(validLocalMatches.keys).union(localMatches.excluded)
        do {
            let choices = try await archive.discover(in: folder, account: archiveID(for: account), books: books, existing: known,
                excluded: Set(linked.joined()), dismissed: automatic ? dismissed : [:], automatic: automatic)
            guard current == layout, account.id == activeAccountID, !Task.isCancelled, !isTransferring,
                  audioImport == nil, !automatic || canRemoveAccounts else { return }
            guard !choices.isEmpty else {
                if !automatic { notice = Notice(title: tr("Scan Complete"), message: tr("No unrecognised audiobook files were found.")) }
                return
            }
            var reviewed = dismissed
            for choice in choices {
                for (file, revision) in zip(choice.files, choice.revisions) { reviewed[file.url] = revision }
            }
            save(reviewed, as: key)
            audioImport = AudioImport(directory: folder, account: account.id, layout: current, choices: choices)
        } catch {
            if !automatic { show(tr("Couldn’t scan the folder"), error: error) }
        }
    }

    func applyImport(_ request: AudioImport, action: AudioImport.Action) async {
        guard canRemoveAccounts, let account = activeAccount, account.id == request.account,
              layout == request.layout else { show(tr("Review the files again"), error: BookFilesError.stale); return }
        isScanning = true
        defer { isScanning = false }
        do {
            var count = 0
            for choice in request.choices where choice.selected {
                guard let book = books.first(where: { $0.id == choice.asin }) else { continue }
                let copies = try await archive.importAudio(choice, book: book, account: archiveID(for: account),
                                                           layout: request.layout, action: action)
                if action == .move {
                    try await flushLibrary()
                    try await archive.retire(copies)
                }
                count += choice.files.count
            }
            notice = Notice(title: tr("Import Complete"), message: tr("{0} files matched.", count))
        } catch { show(tr("Import stopped. Check remaining source files."), error: error) }
        await recheckFiles()
    }
}
