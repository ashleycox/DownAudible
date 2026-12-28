import CryptoKit
import Darwin
import Foundation
import Security
import Synchronization

nonisolated enum AudibleMarketplace: String, Codable, CaseIterable, Identifiable, Sendable {
    case australia = "au"
    case brazil = "br"
    case canada = "ca"
    case france = "fr"
    case germany = "de"
    case india = "in"
    case italy = "it"
    case japan = "jp"
    case spain = "es"
    case unitedKingdom = "uk"
    case unitedStates = "us"

    var id: String { rawValue }

    var supportsLegacySignIn: Bool {
        [.germany, .unitedKingdom, .unitedStates].contains(self)
    }

    var displayName: String {
        switch self {
        case .australia: tr("Australia")
        case .brazil: tr("Brazil")
        case .canada: tr("Canada")
        case .france: tr("France")
        case .germany: tr("Germany")
        case .india: tr("India")
        case .italy: tr("Italy")
        case .japan: tr("Japan")
        case .spain: tr("Spain")
        case .unitedKingdom: tr("United Kingdom")
        case .unitedStates: tr("United States")
        }
    }
}

nonisolated enum AudibleDeviceProfile: String, Encodable, Sendable {
    case android
}

nonisolated struct AudibleSignIn: Sendable {
    let url: URL
    let marketplace: AudibleMarketplace
    fileprivate let serial: String
    fileprivate let verifier: String
    fileprivate let legacyUsername: Bool
    fileprivate let deviceProfile: AudibleDeviceProfile?
    fileprivate let registrationContext: String?
}

#if HELP_SCREENSHOTS
extension AudibleSignIn {
    static let helpScreenshot = Self(url: URL(string: "https://example.com/sign-in")!,
                                     marketplace: .unitedKingdom, serial: "", verifier: "", legacyUsername: false,
                                     deviceProfile: nil, registrationContext: nil)
}
#endif

nonisolated struct AudibleSignInChallenge: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case otp, cvf, captcha, approval
    }

    let kind: Kind
    let imageURL: URL?
}

nonisolated enum AudibleQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case best, high, normal

    var id: String { rawValue }
    var displayName: String { tr(rawValue.capitalized) }
}

nonisolated enum AudibleDownloadFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto, preferAAX, aaxOnly, aaxcOnly

    var allowsFallback: Bool { self == .auto || self == .preferAAX }

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .auto: tr("Auto")
        case .preferAAX: tr("AAX with fallback")
        case .aaxOnly: tr("AAX only")
        case .aaxcOnly: "AAXC"
        }
    }
}

nonisolated enum AudiblePodcastMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case ignore, showSeries, resolveEpisodes

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .ignore: tr("Hide podcasts")
        case .showSeries: tr("Show podcast series")
        case .resolveEpisodes: tr("Show individual episodes")
        }
    }
}

nonisolated enum AudibleChapterStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case tree, flat

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .tree: tr("Nested chapters")
        case .flat: tr("Flat chapter list")
        }
    }
}

nonisolated struct AudibleAPIOptions: Codable, Equatable, Sendable {
    static let availableCoverSizes = [252, 315, 360, 408, 500, 558, 570, 882, 900, 1215]
    var quality: AudibleQuality = .best
    var format: AudibleDownloadFormat = .auto
    var timeout: Int = 45
    var pageSize: Int = 100
    var purchaseStart: Date?
    var purchaseEnd: Date?
    var podcasts: AudiblePodcastMode = .ignore
    var coverSizes: [Int] = []
    var chapterStyle: AudibleChapterStyle = .tree
    var bytesPerSecond: Int = 0
    var preferWidevine: Bool?
    private var preferWholeBookDownloads: Bool?

    var prefersWholeBookDownloads: Bool {
        get { preferWholeBookDownloads ?? true }
        set { preferWholeBookDownloads = newValue ? nil : false }
    }
}

nonisolated struct AudibleCLIProfile: Decodable, Identifiable, Sendable {
    let name: String
    let authFile: URL
    let marketplace: AudibleMarketplace?
    let isDefault: Bool
    let requiresPassword: Bool

    var id: String { name }
}

nonisolated struct OpenAudibleProfile: Decodable, Identifiable, Sendable {
    let name: String
    let marketplace: AudibleMarketplace
    let isDefault: Bool
    let checkpoint: String

    var id: String { checkpoint }
}

nonisolated struct AudibleBook: Codable, Identifiable, Hashable, Sendable {
    enum DownloadUnavailableReason: String, Codable, Sendable {
        case podcastSeries, offlineRestricted, unpublished
    }

    let asin: String
    var title: String
    var subtitle: String?
    var authors: [String]
    var narrators: [String]
    var series: String?
    var seriesSequence: String?
    let publisher: String?
    let description: String?
    let language: String?
    let genres: [String]?
    let releaseDate: String?
    let purchaseDate: String?
    let dateAdded: String?
    let rating: Double?
    let ratingCount: Int?
    let isFinished: Bool?
    let percentComplete: Double?
    let durationSeconds: Int?
    let coverURL: URL?
    let coverImages: [String: URL]?
    let hasPDF: Bool
    var isDownloadable: Bool
    var downloadUnavailableReason: DownloadUnavailableReason?
    var isAudiblePlus: Bool? = nil
    var isIndefinite: Bool? = nil
    var isbn: String? = nil
    var removedOn: String? = nil

    var id: String { asin }
}

nonisolated struct AudibleChapter: Decodable, Sendable {
    let startMilliseconds: Int64
    let durationMilliseconds: Int64
    let title: String
}

nonisolated struct AudibleConversionCredentials: Decodable, Sendable {
    var activationBytes: String?
    var contentKey: String?
    var contentIV: String?
}

nonisolated struct AudibleAudioPart: Sendable {
    let audio: URL
    let credentials: AudibleConversionCredentials
    let asin: String
    let originalFilename: String?
    let downloadedBytes: Int64?
    let sourceChoice: String?
}

nonisolated struct AudibleDownload: Sendable {
    let parts: [AudibleAudioPart]

    fileprivate init(parts: [AudibleAudioPart]) throws {
        guard !parts.isEmpty else { throw AudibleError.unavailable }
        self.parts = parts
    }
}

nonisolated struct AudibleExtras: Sendable {
    let covers: [URL]
    let pdf: URL?
    let failed: [String: AudibleError]
    var cover: URL? { covers.first }
}

nonisolated struct AudibleJSONExtras: Sendable {
    let chapters: URL?
    let annotations: URL?
    let failed: [String: AudibleError]
}

nonisolated enum AudibleError: String, Decodable, LocalizedError {
    case activation, activationRequired, authorization, fileAccess, invalidRedirect, keychain, network
    case notSignedIn, service, signInFailed, credentialSignInFailed, unavailable, voucherMissing, helperMissing
    case chapterRepairFile, chapterRepairMetadata, chapterRepairEdition
    case accountMismatch, accountVerification
    case deviceDeregistrationConfirmation, deviceDeregistration, listeningStatsYear, listeningStatsResponse, annotationsResponse
    case authImport, cliConfig, importPassword, importPasswordIncorrect, importMarketplace, unsupportedLegacySignIn
    case openAudibleFile, openAudibleChanged, openAudibleVerify
    case exportPassword, exportFileAccess, helperStart
    case aaxUnavailable, aaxcUnavailable, licenseDenied, licenseEntitlement, licenseThrottled, licenseResponse
    case notFound, notPublished, offlineRestricted, partsUnavailable, requestRejected, podcastSeries, invalidTitle
    case rateLimited, serverUnavailable, timeout, sourceRejected, downloadResponse, incompleteResponse
    case widevineConsent, widevineRegistration, widevineProvision, widevineLicense, widevineManifest, widevineAudio
    case diskFull, stagingFileAccess, extraUnavailable

    var errorDescription: String? {
        switch self {
        case .activation: tr("Audible could not provide the activation bytes. You can enter them in Convert Files.")
        case .activationRequired: tr("Sign in to Audible or enter your activation bytes in Convert Files.")
        case .authorization: tr("Audible did not accept your saved sign-in. Sign out of this account in Settings > Accounts, then sign in again.")
        case .fileAccess: tr("DownAudible could not open the selected file. Check that it still exists and that you can open it in Finder.")
        case .invalidRedirect: tr("Copy the full address of the final browser page, even if it says “Page Not Found”.")
        case .keychain: tr("DownAudible could not access your credentials in Keychain.")
        case .network: tr("DownAudible lost its connection while contacting Audible. Check your internet connection and retry.")
        case .notSignedIn: tr("Sign in to Audible to continue.")
        case .chapterRepairFile: tr("DownAudible couldn’t read the selected chapter JSON file.")
        case .chapterRepairMetadata: tr("This source does not provide usable Audible chapter data.")
        case .chapterRepairEdition: tr("The chapter data belongs to a different Audible edition.")
        case .service: tr("DownAudible could not complete the request. Try again.")
        case .signInFailed: tr("Amazon could not finish signing you in. Start again with a new sign-in link.")
        case .accountMismatch: tr("You signed in to a different Audible account. Start a new sign-in with the Audible account already connected to this profile.")
        case .accountVerification: tr("DownAudible could not verify that this is the same Audible account. Your saved sign-in is still available. Start again or add an Android profile from Add Account.")
        case .deviceDeregistrationConfirmation: tr("Confirm deregistration for the selected device first.")
        case .deviceDeregistration: tr("Audible could not confirm that this device was deregistered. Check your sign-in and try again.")
        case .listeningStatsYear: tr("Enter a start year from 1997 through the current year.")
        case .listeningStatsResponse: tr("Audible returned unreadable listening statistics. Try again later.")
        case .annotationsResponse: tr("Audible returned unreadable bookmarks or notes. Try again later.")
        case .credentialSignInFailed: tr("Check your credentials and marketplace, then try again. If Amazon asks for a different verification step, choose Web Browser.")
        case .unavailable: tr("Audible did not provide a download for this title.")
        case .voucherMissing: tr("DownAudible could not find a license for this AAXC file. Keep its .voucher file beside it or match it to your Audible library.")
        case .helperMissing: tr("DownAudible’s Audible helper is missing. Reinstall DownAudible and try again.")
        case .helperStart: tr("DownAudible could not start its Audible helper. Reopen DownAudible and try again.")
        case .authImport: tr("DownAudible could not read this Audible CLI authentication file.")
        case .openAudibleFile: tr("Choose an OpenAudible credentials.json file with a supported account.")
        case .openAudibleChanged: tr("The selected profile changed. Choose the OpenAudible file again.")
        case .openAudibleVerify: tr("Audible could not verify this OpenAudible sign-in. Reconnect the account in OpenAudible and choose its credentials file again.")
        case .cliConfig: tr("Choose an Audible CLI config.toml that points to at least one existing authentication file.")
        case .importPassword: tr("Enter the password used to encrypt this Audible CLI authentication file.")
        case .importPasswordIncorrect: tr("DownAudible could not unlock this account file. Check the password or export a new copy of the file.")
        case .importMarketplace: tr("Choose the Audible marketplace for this authentication file.")
        case .unsupportedLegacySignIn: tr("Audible username sign-in is available in the United Kingdom, United States and Germany.")
        case .exportPassword: tr("Enter a password to protect the account file.")
        case .exportFileAccess: tr("DownAudible could not save the account file. Choose a folder you can write to in Finder.")
        case .aaxUnavailable: tr("Audible did not provide an AAX download. Choose AAX with fallback or AAXC in Settings > Downloads and retry.")
        case .aaxcUnavailable: tr("Audible did not provide a downloadable AAXC version for this title. If you have a local copy, open it in Convert Files.")
        case .licenseDenied: tr("Audible refused the download license. Check that the title is still available to this account in the Audible app.")
        case .licenseEntitlement: tr("Audible could not confirm download rights for this account. Check whether the title is still in your purchases or subscription.")
        case .licenseThrottled: tr("Audible is limiting download licenses for this account. Wait before retrying. If it continues on individual titles, sign out and sign in again.")
        case .licenseResponse: tr("Audible returned an unreadable download license. Try again later.")
        case .notFound: tr("Audible could not find what DownAudible requested. Check your account and marketplace, then refresh the library.")
        case .notPublished: tr("This title has not been released. Refresh your library after the release date.")
        case .offlineRestricted: tr("Audible does not allow offline downloads of this title for this account. Check that it is still in your purchases or subscription.")
        case .partsUnavailable: tr("Audible did not provide the audio parts for this book. Refresh your library and retry.")
        case .podcastSeries: tr("Choose an individual podcast episode to download.")
        case .invalidTitle: tr("Audible needs a valid title identifier. Refresh the list and choose the title again.")
        case .requestRejected: tr("Audible rejected the request. Check the account and marketplace. If the problem continues, sign out and sign in again.")
        case .rateLimited: tr("Audible received too many requests. Wait before retrying. For a batch, lower Simultaneous downloads in Settings > Jobs.")
        case .serverUnavailable: tr("The Audible service returned a server error. Try again later.")
        case .timeout: tr("The Audible request timed out. Check your connection or increase Request timeout in Settings > Jobs.")
        case .sourceRejected: tr("The download server refused to send the file. Retry or check that it is still available in Audible.")
        case .downloadResponse: tr("The download server sent an unexpected response instead of the requested file. Try again later.")
        case .widevineConsent: tr("Review the provider details and enable Widevine for this account in Settings > Accounts.")
        case .widevineRegistration: tr("Widevine requires a compatible Android Audible sign-in. Use Android Browser (Advanced) or import a compatible sign-in in Settings > Accounts.")
        case .widevineProvision: tr("The Widevine provider could not provision this Audible account. Try again later.")
        case .widevineLicense: tr("Audible did not supply a usable Widevine license for this title.")
        case .widevineManifest: tr("Audible returned an unsupported Widevine audio manifest.")
        case .widevineAudio: tr("DownAudible could not save the Widevine stereo audio.")
        case .incompleteResponse: tr("The download arrived incomplete. Use Retry in Downloads to resume any valid partial file.")
        case .diskFull: tr("There is not enough space to write the file. Free up space or choose another destination.")
        case .stagingFileAccess: tr("DownAudible could not access its temporary download files. Reconnect the destination disk or choose a writable folder.")
        case .extraUnavailable: tr("Audible did not list this file for the title.")
        }
    }
}

nonisolated struct AudibleClient: Sendable {
    private let vault: AudibleKeychain
    private let helperURL: URL?
    private let profileID: UUID?
    let options: AudibleAPIOptions

    init(profileID: UUID? = nil, options: AudibleAPIOptions = .init(), helperURL: URL? = nil) {
        self.init(profileID: profileID, options: options, helperURL: helperURL, vault: AudibleKeychain())
    }

    private init(profileID: UUID?, options: AudibleAPIOptions, helperURL: URL?, vault: AudibleKeychain) {
        self.profileID = profileID
        self.options = options
        self.helperURL = helperURL
        self.vault = vault
    }

    static var defaultCLIConfig: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configured = ProcessInfo.processInfo.environment["AUDIBLE_CONFIG_DIR"]
        let directory: URL
        if let configured, !configured.isEmpty {
            directory = URL(filePath: (configured as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        } else {
            directory = home.appending(path: ".audible", directoryHint: .isDirectory)
        }
        return directory.appending(path: "config.toml", directoryHint: .notDirectory)
    }

    func scoped(to profileID: UUID?, options: AudibleAPIOptions? = nil) -> AudibleClient {
        AudibleClient(profileID: profileID, options: options ?? self.options, helperURL: helperURL, vault: vault)
    }

    @concurrent func beginSignIn(
        marketplace: AudibleMarketplace, legacyUsername: Bool = false, deviceProfile: AudibleDeviceProfile? = nil
    ) async throws -> AudibleSignIn {
        guard !legacyUsername || marketplace.supportsLegacySignIn else { throw AudibleError.unsupportedLegacySignIn }
        let result: SignInLink = try await run(.init(
            command: .beginSignIn, marketplace: marketplace.rawValue, legacyUsername: legacyUsername,
            deviceProfile: deviceProfile
        ))
        return AudibleSignIn(
            url: result.url, marketplace: marketplace, serial: result.serial, verifier: result.verifier,
            legacyUsername: legacyUsername, deviceProfile: deviceProfile, registrationContext: result.registrationContext
        )
    }

    @concurrent func completeSignIn(
        _ attempt: AudibleSignIn, redirectURL: URL, matching previous: AudibleClient? = nil
    ) async throws {
        let previousSession = try previous?.session()
        let result: Session = try await run(.init(
            command: .completeSignIn,
            marketplace: attempt.marketplace.rawValue,
            redirect: redirectURL.absoluteString,
            serial: attempt.serial,
            verifier: attempt.verifier,
            legacyUsername: attempt.legacyUsername,
            deviceProfile: attempt.deviceProfile,
            registrationContext: attempt.registrationContext,
            previousSession: previousSession
        ))
        try Task.checkCancellation()
        let expected = previous.flatMap { client in
            previousSession.map { AudibleKeychain.VerifiedSession(account: client.sessionAccount,
                data: Data($0.utf8), device: client.widevineAccount) }
        }
        try replaceSession(result.session, matching: expected)
    }

    @concurrent func signInWithCredentials(
        marketplace: AudibleMarketplace, legacyUsername: Bool, username: String, password: String,
        respond: @escaping @Sendable (AudibleSignInChallenge) async throws -> String
    ) async throws {
        guard !legacyUsername || marketplace.supportsLegacySignIn else { throw AudibleError.unsupportedLegacySignIn }
        let result: Session = try await run(.init(
            command: .credentialSignIn, marketplace: marketplace.rawValue, legacyUsername: legacyUsername,
            username: username, password: password
        ), respond: respond)
        try Task.checkCancellation()
        try replaceSession(result.session)
    }

    @concurrent func cliProfiles(config: URL) async throws -> [AudibleCLIProfile] {
        try await run(.init(command: .cliProfiles, file: config.path))
    }

    @concurrent func inspectAuthFile(_ url: URL) async throws -> Bool {
        try await run(.init(command: .inspectAuthFile, file: url.path))
    }

    @concurrent func openAudibleProfiles(_ url: URL) async throws -> [OpenAudibleProfile] {
        try await run(.init(command: .inspectOpenAudible, file: url.path))
    }

    @concurrent func importOpenAudible(_ url: URL, profile: OpenAudibleProfile) async throws -> AudibleMarketplace {
        let result: ImportedSession = try await run(.init(
            command: .importOpenAudible, file: url.path, checkpoint: profile.checkpoint
        ))
        try Task.checkCancellation()
        guard result.marketplace == profile.marketplace else { throw AudibleError.accountMismatch }
        try replaceSession(result.session)
        return result.marketplace
    }

    @concurrent func importAuthFile(
        _ url: URL, password: String?, marketplace: AudibleMarketplace? = nil
    ) async throws -> AudibleMarketplace {
        let result: ImportedSession = try await run(.init(
            command: .importAuthFile, marketplace: marketplace?.rawValue, file: url.path, password: password
        ))
        try Task.checkCancellation()
        try replaceSession(result.session)
        return result.marketplace
    }

    func hasSession() throws -> Bool {
        try vault.load(sessionAccount) != nil
    }

    func signOut() throws {
        try vault.remove(widevineAccount)
        try vault.remove(sessionAccount)
    }

    @concurrent func provisionWidevine() async throws {
        let current = try session()
        if try vault.load(widevineAccount) != nil { return }
        let result: WidevineProvision = try await run(.init(command: .provisionWidevine, session: current, consent: true))
        try Task.checkCancellation()
        guard !result.cdm.isEmpty, try session() == current else { throw AudibleError.widevineProvision }
        try vault.save(Data(result.cdm.utf8), for: widevineAccount)
    }

    private func replaceSession(_ session: String, matching expected: AudibleKeychain.VerifiedSession? = nil) throws {
        try vault.replaceSession(Data(session.utf8), for: sessionAccount, clearing: widevineAccount, matching: expected)
    }

    @concurrent func library() async throws -> [AudibleBook] {
        try await run(.init(command: .library, session: session()))
    }

    @concurrent func wishlist() async throws -> [AudibleBook] {
        try await run(.init(command: .wishlist, session: session()))
    }

    @concurrent func checkTitle(_ asin: String, preferredAudioOnly: Bool = false) async throws -> AudibleTitleCheck {
        var checkedOptions = options
        if preferredAudioOnly, options.format.allowsFallback, options.preferWidevine == true {
            checkedOptions.preferWidevine = try vault.load(widevineAccount) != nil
        }
        return try await run(.init(command: .checkTitle, session: session(), asin: asin,
                                   preferredAudioOnly: preferredAudioOnly, options: checkedOptions))
    }

    @concurrent func listeningStatistics(startYear: Int) async throws -> [AudibleListeningMonth] {
        let report: AudibleListeningStatistics = try await run(.init(
            command: .listeningStats, session: session(), startYear: startYear
        ))
        return report.months.sorted { $0.month < $1.month }
    }

    @concurrent func annotations(for book: AudibleBook) async throws -> [AudibleAnnotation] {
        let report: AudibleAnnotationReport = try await run(.init(command: .annotations, session: session(), asin: book.asin))
        return report.entries
    }

    nonisolated struct DeviceConfirmation: Sendable {
        let registration: AudibleDeviceRegistration
        fileprivate let profileID: UUID?
        fileprivate let sessionHash: SHA256.Digest
    }

    @concurrent func deviceRegistration() async throws -> DeviceConfirmation {
        let saved = try session()
        let registration: AudibleDeviceRegistration = try await run(.init(command: .deviceRegistration, session: saved))
        return DeviceConfirmation(registration: registration, profileID: profileID, sessionHash: SHA256.hash(data: Data(saved.utf8)))
    }

    @concurrent func deregisterDevice(expected: DeviceConfirmation) async throws {
        let saved = try session()
        let data = Data(saved.utf8)
        guard profileID == expected.profileID, SHA256.hash(data: data) == expected.sessionHash else {
            throw AudibleError.deviceDeregistrationConfirmation
        }
        let completed: Bool = try await run(.init(command: .deregisterDevice, session: saved, confirmed: true))
        guard completed else { throw AudibleError.requestRejected }
        try vault.removeSession(matching: data, account: sessionAccount, device: widevineAccount)
    }

    @concurrent func searchCatalog(_ query: String) async throws -> [AudibleBook] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return try await run(.init(command: .catalog, session: session(), query: query))
    }

    @concurrent func addToWishlist(_ asins: [String]) async throws -> [String: AudibleError] {
        try await run(.init(command: .wishlistAdd, session: session(), asins: asins))
    }

    @concurrent func removeFromWishlist(_ asins: [String]) async throws -> [String: AudibleError] {
        try await run(.init(command: .wishlistRemove, session: session(), asins: asins))
    }

    @concurrent func activationBytes(refresh: Bool = false) async throws -> String {
        let snapshot = try session()
        let result: Activation = try await run(.init(
            command: .activation, session: snapshot, refreshActivation: refresh
        ))
        try Task.checkCancellation()
        try vault.updateSession(from: Data(snapshot.utf8), to: Data(result.session.utf8), for: sessionAccount)
        return result.activationBytes
    }

    @concurrent func exportEncryptedAuthFile(to destination: URL, password: String) async throws {
        guard !password.isEmpty else { throw AudibleError.exportPassword }
        let contents: String = try await run(.init(command: .exportAuthFile, session: session(), password: password))
        try Task.checkCancellation()
        do {
            try Data(contents.utf8).write(to: destination, options: .atomic)
        } catch CocoaError.fileWriteOutOfSpace {
            throw AudibleError.diskFull
        } catch {
            throw AudibleError.exportFileAccess
        }
    }

    @concurrent func chapters(for book: AudibleBook) async throws -> [AudibleChapter] {
        try await run(.init(command: .chapters, session: session(), asin: book.asin))
    }

    @concurrent func chapterRepair(asin: String?, file: URL?) async throws -> ChapterRepair {
        let scoped = file?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { file?.stopAccessingSecurityScopedResource() } }
        return try await run(.init(command: .chapterRepair, session: file == nil ? try session() : nil,
                                   file: file?.path, asin: asin))
    }

    @concurrent func download(
        _ book: AudibleBook,
        to stagingDirectory: URL,
        format: AudibleDownloadFormat? = nil,
        progress: @escaping @Sendable (Double) async -> Void
    ) async throws -> AudibleDownload {
        var downloadOptions = options
        downloadOptions.format = format ?? options.format
        let cdm = if downloadOptions.preferWidevine == true, downloadOptions.format.allowsFallback {
            try vault.load(widevineAccount).flatMap { String(data: $0, encoding: .utf8) }
        } else { nil as String? }
        let mediaTool = cdm.flatMap { _ in Bundle.main.resourceURL?.appending(path: "MediaSupport/ffmpeg").path }
        let result: DownloadResponse = try await run(.init(
            command: .download,
            session: session(),
            asin: book.asin,
            directory: stagingDirectory.path,
            widevineCDM: cdm,
            ffmpeg: mediaTool,
            options: downloadOptions
        ), progress: progress)
        let parts = try result.parts.map { part in
            try Task.checkCancellation()
            let audio = try stagedFile(part.file, in: stagingDirectory)
            if let key = part.credentials.contentKey, let iv = part.credentials.contentIV {
                try cacheVoucher(KeyAndIV(key: key, iv: iv), for: audio)
            }
            return AudibleAudioPart(
                audio: audio, credentials: part.credentials, asin: part.asin, originalFilename: part.originalFilename,
                downloadedBytes: part.downloadedBytes, sourceChoice: part.sourceChoice
            )
        }
        return try AudibleDownload(parts: parts)
    }

    @concurrent func downloadExtras(
        _ book: AudibleBook,
        to directory: URL,
        pdf: Bool,
        cover: Bool
    ) async throws -> AudibleExtras {
        let getPDF = pdf && book.hasPDF
        let coverURL = cover ? book.coverURL : nil
        guard getPDF || cover else { return AudibleExtras(covers: [], pdf: nil, failed: [:]) }
        let result: ExtrasResponse = try await run(.init(
            command: .extras,
            session: session(),
            asin: book.asin,
            directory: directory.path,
            cover: cover,
            coverURL: coverURL,
            coverImages: cover ? book.coverImages : nil,
            pdf: getPDF
        ))
        return try AudibleExtras(
            covers: result.covers.map { try stagedFile($0, in: directory) },
            pdf: result.pdf.map { try stagedFile($0, in: directory) },
            failed: result.failed
        )
    }

    @concurrent func downloadJSONExtras(
        _ book: AudibleBook, to directory: URL, chapters: Bool, annotations: Bool
    ) async throws -> AudibleJSONExtras {
        guard chapters || annotations else { return AudibleJSONExtras(chapters: nil, annotations: nil, failed: [:]) }
        let result: JSONExtrasResponse = try await run(.init(
            command: .jsonExtras, session: session(), asin: book.asin, directory: directory.path,
            chapters: chapters, annotations: annotations
        ))
        return try AudibleJSONExtras(
            chapters: result.chapters.map { try stagedFile($0, in: directory) },
            annotations: result.annotations.map { try stagedFile($0, in: directory) },
            failed: result.failed
        )
    }

    @concurrent func conversionCredentials(
        for book: AudibleBook?,
        audio: URL,
        partASIN: String? = nil
    ) async throws -> AudibleConversionCredentials {
        switch audio.pathExtension.lowercased() {
        case "aaxc":
            let keychainKey = try voucherID(for: audio)
            if let data = try vault.load(keychainKey),
               let voucher = try? JSONDecoder().decode(KeyAndIV.self, from: data),
               voucher.isValid {
                return voucher.asCredentials
            }
            let sidecar = audio.deletingPathExtension().appendingPathExtension("voucher")
            if let data = try? Data(contentsOf: sidecar),
               let voucher = try? JSONDecoder().decode(LegacyVoucher.self, from: data),
               voucher.contentLicense.licenseResponse.isValid {
                let key = voucher.contentLicense.licenseResponse
                if let encoded = try? JSONEncoder().encode(key) {
                    try? vault.save(encoded, for: keychainKey)
                }
                return key.asCredentials
            }
            if let asin = partASIN ?? book?.asin, try hasSession() {
                let result: AudibleConversionCredentials = try await run(.init(
                    command: .voucher, session: session(), asin: asin
                ))
                if let key = result.contentKey, let iv = result.contentIV {
                    try cacheVoucher(KeyAndIV(key: key, iv: iv), for: audio)
                    return result
                }
            }
            throw AudibleError.voucherMissing
        case "aax":
            do {
                return AudibleConversionCredentials(activationBytes: try await activationBytes())
            } catch AudibleError.notSignedIn {
                throw AudibleError.activationRequired
            }
        default:
            return AudibleConversionCredentials()
        }
    }

    private var sessionAccount: AudibleKeychain.Account { .session(profileID) }
    private var widevineAccount: AudibleKeychain.Account { .widevine(profileID) }

    private func session() throws -> String {
        #if HELP_SCREENSHOTS
        return "demo-session"
        #else
        guard let data = try vault.load(sessionAccount), let session = String(data: data, encoding: .utf8) else {
            throw AudibleError.notSignedIn
        }
        return session
        #endif
    }

    private func stagedFile(_ name: String, in directory: URL) throws -> URL {
        guard !name.isEmpty, !name.contains("/"), name != ".", name != ".." else { throw AudibleError.service }
        return directory.appending(path: name, directoryHint: .notDirectory)
    }

    private func cacheVoucher(_ voucher: KeyAndIV, for audio: URL) throws {
        guard voucher.isValid else { throw AudibleError.voucherMissing }
        try vault.save(JSONEncoder().encode(voucher), for: voucherID(for: audio))
    }

    private func voucherID(for audio: URL) throws -> AudibleKeychain.Account {
        let handle = try FileHandle(forReadingFrom: audio)
        defer { try? handle.close() }
        var hash = SHA256()
        hash.update(data: try handle.read(upToCount: 64 * 1024) ?? Data())
        let size = try audio.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        hash.update(data: Data(String(size).utf8))
        return .voucher(hash.finalize().map { String($0, radix: 16).leftPaddedHex }.joined())
    }

    @concurrent func archiveService<Input: Encodable & Sendable, Output: Decodable & Sendable>(_ input: Input) async throws -> Output {
        let query = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
        return try await run(Request(command: .archiveService, query: query))
    }

    @concurrent private func run<Result: Decodable & Sendable>(
        _ request: Request,
        respond: (@Sendable (AudibleSignInChallenge) async throws -> String)? = nil,
        progress: @escaping @Sendable (Double) async -> Void = { _ in }
    ) async throws -> Result {
        #if arch(x86_64)
        let helperArchitecture = "x86_64"
        #else
        let helperArchitecture = "arm64"
        #endif
        let executable = helperURL ?? Bundle.main.resourceURL?
            .appending(path: "AudibleSupport/\(helperArchitecture)/audible-helper", directoryHint: .notDirectory)
        guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw AudibleError.helperMissing
        }
        var request = request
        request.options = request.options ?? options
        return try await AudibleProcess().run(executable, request: request, respond: respond, progress: progress)
    }
}

private extension String {
    nonisolated var leftPaddedHex: String { count == 1 ? "0" + self : self }
}

private nonisolated struct Request: Encodable, Sendable {
    enum Command: String, Encodable, Sendable {
        case beginSignIn, completeSignIn, credentialSignIn, library, download, chapters, extras, jsonExtras, activation, voucher
        case cliProfiles, inspectAuthFile, importAuthFile, provisionWidevine
        case inspectOpenAudible, importOpenAudible
        case wishlist, catalog, wishlistAdd, wishlistRemove, exportAuthFile
        case checkTitle, listeningStats, deviceRegistration, deregisterDevice, annotations
        case chapterRepair, archiveService
    }

    let command: Command
    var marketplace: String?
    var session: String?
    var query: String?
    var asins: [String]?
    var refreshActivation: Bool?
    var redirect: String?
    var serial: String?
    var verifier: String?
    var legacyUsername: Bool?
    var deviceProfile: AudibleDeviceProfile?
    var registrationContext: String?
    var previousSession: String?
    var file: String?
    var checkpoint: String?
    var username: String?
    var password: String?
    var asin: String?
    var directory: String?
    var cover: Bool?
    var coverURL: URL?
    var coverImages: [String: URL]?
    var pdf: Bool?
    var chapters: Bool?
    var annotations: Bool?
    var widevineCDM: String?
    var ffmpeg: String?
    var consent: Bool?
    var startYear: Int?
    var confirmed: Bool?
    var preferredAudioOnly: Bool?
    var options: AudibleAPIOptions?
}

private nonisolated struct WidevineProvision: Decodable, Sendable {
    let cdm: String
}

private nonisolated struct SignInLink: Decodable, Sendable {
    let url: URL
    let serial: String
    let verifier: String
    let registrationContext: String?
}

private nonisolated struct Session: Decodable, Sendable {
    let session: String
}

private nonisolated struct ImportedSession: Decodable, Sendable {
    let session: String
    let marketplace: AudibleMarketplace
}

private nonisolated struct Activation: Decodable, Sendable {
    let activationBytes: String
    let session: String
}

private nonisolated struct DownloadResponse: Decodable, Sendable {
    struct Part: Decodable, Sendable {
        let file: String
        let asin: String
        let credentials: AudibleConversionCredentials
        let originalFilename: String?
        let downloadedBytes: Int64?
        let sourceChoice: String?
    }

    let parts: [Part]
}

private nonisolated struct ExtrasResponse: Decodable, Sendable {
    let covers: [String]
    let pdf: String?
    let failed: [String: AudibleError]
}

private nonisolated struct JSONExtrasResponse: Decodable, Sendable {
    let chapters: String?
    let annotations: String?
    let failed: [String: AudibleError]
}

private nonisolated struct KeyAndIV: Codable {
    let key: String
    let iv: String

    var isValid: Bool { [key, iv].allSatisfy { $0.utf8.count == 32 && $0.utf8.allSatisfy(Self.isHex) } }
    var asCredentials: AudibleConversionCredentials { .init(contentKey: key, contentIV: iv) }

    private static func isHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

private nonisolated struct LegacyVoucher: Decodable {
    struct ContentLicense: Decodable {
        let licenseResponse: KeyAndIV

        enum CodingKeys: String, CodingKey {
            case licenseResponse = "license_response"
        }
    }

    let contentLicense: ContentLicense

    enum CodingKeys: String, CodingKey {
        case contentLicense = "content_license"
    }
}

private nonisolated final class AudibleProcess: Sendable {
    private let child = Mutex<Process?>(nil)

    @concurrent func run<Result: Decodable & Sendable>(
        _ executable: URL,
        request: Request,
        respond: (@Sendable (AudibleSignInChallenge) async throws -> String)?,
        progress: @escaping @Sendable (Double) async -> Void
    ) async throws -> Result {
        try await withTaskCancellationHandler {
            let process = Process()
            let exit = ProcessExit()
            let input = Pipe()
            let writer = input.fileHandleForWriting
            let output = Pipe()
            let reader = output.fileHandleForReading
            // The helper can exit during cancellation or startup while the request is being written.
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw AudibleError.service }
            process.executableURL = executable
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in exit.signal() }

            let chunks = AsyncStream<Data> { continuation in
                reader.readabilityHandler = { handle in
                    let data = handle.availableData
                    if data.isEmpty {
                        continuation.finish()
                    } else {
                        continuation.yield(data)
                    }
                }
                continuation.onTermination = { _ in reader.readabilityHandler = nil }
            }

            func finish() async {
                let didLaunch = child.withLock { active in
                    let launched = active != nil
                    if active?.isRunning == true { active?.terminate() }
                    active = nil
                    return launched
                }
                if didLaunch { await exit.wait() }
                reader.readabilityHandler = nil
                try? reader.close()
                try? writer.close()
            }

            func exchange() async throws -> Result {
                do {
                    try child.withLock { active in
                        try Task.checkCancellation()
                        try process.run()
                        active = process
                    }
                } catch {
                    try Task.checkCancellation()
                    throw AudibleError.helperStart
                }
                try writeLine(request, to: writer)
                if respond == nil { try? writer.close() }

                let decoder = JSONDecoder()
                var pending = Data()
                for await chunk in chunks {
                    try Task.checkCancellation()
                    pending.append(chunk)
                    while let lineEnd = pending.firstIndex(of: 0x0A) {
                        let line = pending[..<lineEnd]
                        try Task.checkCancellation()
                        guard let message = try? decoder.decode(WireMessage<Result>.self, from: line) else {
                            throw AudibleError.service
                        }
                        if let error = message.error { throw error }
                        if let result = message.result { return result }
                        if let fraction = message.progress { await progress(fraction) }
                        if let challenge = message.signInChallenge {
                            guard let respond else { throw AudibleError.service }
                            let answer = try await respond(challenge)
                            try writeLine(SignInAnswer(answer: answer), to: writer)
                        }
                        pending.removeSubrange(...lineEnd)
                    }
                }
                try Task.checkCancellation()
                throw AudibleError.service
            }

            // Wait for the child on success, error and cancellation before closing the pipes.
            let outcome: Swift.Result<Result, Error>
            do { outcome = .success(try await exchange()) }
            catch { outcome = .failure(error) }
            await finish()
            return try outcome.get()
        } onCancel: {
            child.withLock { active in
                if active?.isRunning == true { active?.terminate() }
            }
        }
    }

    private func writeLine(_ message: some Encodable, to writer: FileHandle) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        do {
            try Task.checkCancellation()
            var line = try encoder.encode(message)
            line.append(0x0A)
            try writer.write(contentsOf: line)
        } catch {
            try Task.checkCancellation()
            throw AudibleError.service
        }
    }

    private struct SignInAnswer: Encodable {
        let answer: String
    }

    private struct WireMessage<Result: Decodable>: Decodable {
        let progress: Double?
        let result: Result?
        let error: AudibleError?
        let signInChallenge: AudibleSignInChallenge?
    }
}

private nonisolated final class ProcessExit: Sendable {
    private enum State {
        case running
        case waiting(CheckedContinuation<Void, Never>)
        case exited
    }

    private let state = Mutex(State.running)

    func signal() {
        let previous = state.withLock { state in
            let previous = state
            state = .exited
            return previous
        }
        if case .waiting(let continuation) = previous {
            continuation.resume()
        }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let alreadyExited = state.withLock { state in
                if case .exited = state { return true }
                state = .waiting(continuation)
                return false
            }
            if alreadyExited { continuation.resume() }
        }
    }
}

private nonisolated final class AudibleKeychain: Sendable {
    private let mutex = Mutex(())
    private let service = DownAudibleIdentity.audibleKeychainService()

    enum Account {
        case session(UUID?)
        case voucher(String)
        case widevine(UUID?)

        var name: String {
            switch self {
            case .session(let id): id.map { "Audible session " + $0.uuidString } ?? "Audible session"
            case .voucher(let digest): "AAXC voucher " + digest
            case .widevine(let id): id.map { "Widevine CDM " + $0.uuidString } ?? "Widevine CDM"
            }
        }
    }

    struct VerifiedSession {
        let account: Account
        let data: Data
        let device: Account
    }

    func load(_ account: Account) throws -> Data? {
        try mutex.withLock { _ in try read(account) }
    }

    func save(_ data: Data, for account: Account) throws {
        try mutex.withLock { _ in try write(data, account: account) }
    }

    func remove(_ account: Account) throws {
        try mutex.withLock { _ in try delete(account) }
    }

    func removeSession(matching data: Data, account: Account, device: Account) throws {
        try mutex.withLock { _ in
            guard try read(account) == data else { throw AudibleError.deviceDeregistrationConfirmation }
            try delete(device)
            try delete(account)
        }
    }

    func updateSession(from old: Data, to new: Data, for account: Account) throws {
        guard new != old else { return }
        try mutex.withLock { _ in
            if try read(account) == old {
                try write(new, account: account)
            }
        }
    }

    func replaceSession(_ data: Data, for account: Account, clearing device: Account, matching expected: VerifiedSession?) throws {
        try mutex.withLock { _ in
            if let expected, try read(expected.account) != expected.data { throw AudibleError.accountVerification }
            let cachedDevice = try read(device)
            let reusableDevice = try expected.flatMap { try read($0.device) }
            if reusableDevice != cachedDevice { try persist(reusableDevice, account: device) }
            do {
                try write(data, account: account)
            } catch {
                if reusableDevice != cachedDevice { try? persist(cachedDevice, account: device) }
                throw error
            }
        }
    }

    private func persist(_ data: Data?, account: Account) throws {
        if let data { try write(data, account: account) }
        else { try delete(account) }
    }

    private func delete(_ account: Account) throws {
        let status = SecItemDelete(query(for: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AudibleError.keychain }
    }

    private func query(for account: Account) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.name
        ]
    }

    private func read(_ account: Account) throws -> Data? {
        var item = query(for: account)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw AudibleError.keychain }
        return data
    }

    private func write(_ data: Data, account: Account) throws {
        let item = query(for: account)
        let values = [kSecValueData as String: data]
        let updated = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw AudibleError.keychain }
        let added = SecItemAdd(item.merging(values) { _, new in new } as CFDictionary, nil)
        guard added == errSecSuccess else { throw AudibleError.keychain }
    }
}
