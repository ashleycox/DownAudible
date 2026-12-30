import Foundation
import UserNotifications

@main
struct ArchiveChecks {
    static func main() async throws {
        check(AppLanguage.match(["fi", "fr-CA", "de"]) == .french)
        check(AppLanguage.match(["en_GB"]) == .uk)
        check(AppLanguage.match(["en-US"]) == .us)
        check(AppLanguage.match(["fi"]) == .us)
        for language in AppLanguage.allCases where language != .system {
            check(AppLanguage.match([language.rawValue]) == language)
        }
        check(AppLanguage.match(["pt_BR", "pt-PT"]) == .brazilianPortuguese)
        check(AppLanguage.match(["pt-PT", "pt-BR"]) == .europeanPortuguese)
        check(AppLanguage.match(["pt"]) == .brazilianPortuguese)
        check(AppLanguage.match(["pt-AO"]) == .europeanPortuguese)
        check(AppLanguage.match(["ja-JP", "fr"]) == .japanese)
        check(AppLanguage.match(["nl-BE"]) == .dutch)
        check(AppLanguage.match(["pl-PL"]) == .polish)
        check(AppLanguage.match(["sv-FI"]) == .swedish)
        check(AppLanguage.match(["da-DK"]) == .danish)
        check(AppLanguage.match(["nb_NO"]) == .norwegianBokmal)
        check(AppLanguage.match(["no-NO"]) == .norwegianBokmal)
        check(tr("{1} · {0}", "50%", "{0}") == "{0} · 50%")
        let manager = FileManager.default
        let workspace = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: workspace) }
        let root = workspace.appending(path: "Books")
        let outside = workspace.appending(path: "Other")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try manager.createDirectory(at: outside, withIntermediateDirectories: true)
        let title = ArchiveTitle(title: "My Great Book", author: "Me", asin: "B000000001")
        let layout = ArchiveLayout(root: root, template: ArchiveLayout.defaultTemplate)
        check(try layout.directory(for: title, format: "aax").path.hasSuffix("/aax/Me/My Great Book"))
        check(try layout.directory(for: title, format: "m4b").path.hasSuffix("/m4b/Me/My Great Book"))
        check(!ArchiveLayout(root: root, template: "../{title}").isValid)
        check(!ArchiveLayout(root: root, template: "{typo}").isValid)
        try await checkLiveLibrary(in: workspace)
        try checkMediaChapterBounds()
        try checkBookEditing(in: workspace)
        try await checkEditedSourceReplacement(in: workspace)
        try checkSplitChapterTags(in: workspace)
        try checkLosslessChapters()
        try await checkActivationRefresh(in: workspace)
        try await checkBookEditorSourceTiming(in: workspace)
        try await checkDownloadAfterActivationFailure(in: workspace)
        try await checkAAXCleanup(in: workspace)
        let literal = ArchiveTitle(title: "{author}/Book", author: "Name/Name", asin: nil)
        check(try layout.directory(for: literal, format: "m4b").path.hasSuffix("/m4b/Name-Name/{author}-Book"))
        try manager.createSymbolicLink(at: root.appending(path: "aax"), withDestinationURL: outside)
        do {
            _ = try layout.directory(for: title, format: "aax")
            fatalError("Archive path escaped through a symlink")
        } catch ArchiveError.outsideDestination {}
        check(FilenameStyle.asinOnly.name(for: title) == "B000000001")
        check(ArchiveLayout.filename(String(repeating: "é", count: 160), maxBytes: 75).utf8.count == 74)
        try checkOutputNaming(root: root)
        try await checkPortableArchive(in: PortableArchive.normalizedRoot(workspace))
        try await checkBookFileInventory(in: PortableArchive.normalizedRoot(workspace))
        try checkIncompleteStaging(in: workspace)
        try await checkAudibleHelperExit(in: workspace)
        try await checkCredentialSignIn(in: workspace)
        try await checkAndroidSignIn(in: workspace)
        try await checkListeningExports(in: workspace)
        try await checkReadingExports(in: workspace)
        try await checkMediaErrors(in: workspace)

        let previous = Data(#"{"convert":false,"keepOriginal":true,"downloadPDF":false,"downloadCover":true}"#.utf8)
        let options = try JSONDecoder().decode(DownloadOptions.self, from: previous)
        check(options.savesOriginal && options.downloadAudio && options.downloadCover && !options.downloadChapters)
        try checkDownloadPresets(keeping: options)
        checkBundleIdentifierMigration()
        try checkLibraryBrowsing()
        try await checkLibraryCatalog(in: workspace)
        try checkLibraryTitlePreferences()
        try await checkCompanionPDFOnly(in: workspace)
        checkTransferNotifications()
        checkTransferFeedback()

        let file = LocalAudioFile(url: root.appending(path: "Book.aax"), format: "aax", title: "Écho", author: "Me", asin: nil, durationSeconds: 10)
        let echo = try matchingBook("Echo", asin: "B000000001", authors: ["me"])
        check(try LocalAudioIndex(files: [file]).matches(for: [echo]) == [echo.id: [file.url]])
        check(try LocalAudioIndex(files: [file, file]).matches(for: [echo]).isEmpty)
        try await checkFolderMatching(in: workspace)
        let book = try JSONDecoder().decode(AudibleBook.self, from: Data(#"{"asin":"B000000001","title":"One, \"Two\"","authors":["Me"],"narrators":[],"hasPDF":false,"isDownloadable":true}"#.utf8))
        check(book.downloadUnavailableReason == nil)
        checkLibraryAudioCategories()
        let csv = workspace.appending(path: "Library.csv")
        try await LibraryExportFormat.csv.write([book], to: csv)
        check(try String(contentsOf: csv, encoding: .utf8).contains("\"One, \"\"Two\"\"\""))
        try await checkMultilineExport(in: workspace)
        try await checkTransferQueue(in: workspace, book: book, file: file, layout: layout)
        try await checkDownloadPacing(in: workspace)
        try await checkReplacingMissingAudio(in: workspace, book: book)

        var preferences = TransferPreferences()
        preferences.logLevel = .errors
        let logFile = workspace.appending(path: "Transfers.txt")
        preferences.logFile = logFile
        var transfer = Transfer(title: "Me\nTest")
        transfer.status = .failed("Test")
        let log = TransferLog()
        try await log.record(transfer, preferences: preferences)
        try await log.record(transfer, preferences: preferences)
        let contents = try String(contentsOf: logFile, encoding: .utf8)
        check(contents.split(separator: "\n").count == 2 && contents.contains("Me Test\tFailed: Test"))
        try await checkArchiveWatcher(in: workspace, existsAtStart: true)
        try await checkArchiveWatcher(in: workspace, existsAtStart: false)
        print("Archive naming, incomplete transfers, queue persistence, file watching, matching, library status, preference migration, CSV export, logs, AAX activation recovery, AAX cleanup, and notification settings and payloads passed.")
    }

    private static func checkDownloadPresets(keeping options: DownloadOptions) throws {
        let (m4b, defaultConversion) = BuiltInDownloadPreset.m4bOnly.settings(keeping: options)
        check(m4b.downloadAudio && m4b.convert && !m4b.keepOriginal && m4b.downloadCover)
        check(defaultConversion.format == .m4b)
        let (original, _) = BuiltInDownloadPreset.originalAndM4B.settings(keeping: options)
        check(original.keepOriginal && original.convert)
        let (mp3, chapterConversion) = BuiltInDownloadPreset.mp3ByChapter.settings(keeping: options)
        check(mp3.downloadAudio && mp3.convert && !mp3.keepOriginal && mp3.downloadCover)
        check(chapterConversion.format == .mp3 && chapterConversion.chapterMode == .separate)
        let saved = DownloadPreset(name: "For my player", options: mp3, conversion: chapterConversion)
        let restored = try JSONDecoder().decode(DownloadPreset.self, from: JSONEncoder().encode(saved))
        check(restored.id == saved.id && restored.name == saved.name)
        check(restored.options.downloadCover && restored.conversion.chapterMode == .separate)
        check(DownloadPreset.validName("  for my player  ", saved: [restored]) == nil)
        check(DownloadPreset.validName("m4b ONLY", saved: [restored]) == nil)
        check(DownloadPreset.validName("  Companion files ", saved: [restored]) == "Companion files")
        let renamed = restored.renamed(to: "  FOR MY PLAYER  ", saved: [restored])
        check(renamed?.name == "FOR MY PLAYER" && renamed?.id == restored.id)
        check(renamed?.options.downloadCover == true && renamed?.conversion.chapterMode == .separate)
        check(restored.renamed(to: "m4b only", saved: [restored]) == nil)
        let other = DownloadPreset(name: "Another preset", options: options, conversion: defaultConversion)
        check(restored.renamed(to: "Another Preset", saved: [restored, other]) == nil)

        let (both, pair) = BuiltInDownloadPreset.m4bAndMP3.settings(keeping: options)
        check(both.downloadCover && both.makesConversion && !both.keepOriginal)
        check(pair.outputs.map(\.format) == [.m4b, .mp3] && pair.outputs[1].chapterMode == .separate)
        let builtIn = DownloadPresetChoice.builtIn(.m4bAndMP3)
        let conflict = DownloadPreset(name: BuiltInDownloadPreset.m4bAndMP3.name, options: mp3, conversion: chapterConversion)
        let retained = DownloadPreset.preservingCustomNames([conflict])
        check(retained.first?.name == conflict.name + " (1)" && retained.first?.id == conflict.id)
        check(builtIn.matches(both, pair, in: []))
        var custom = pair
        custom.name = "Home"
        custom.outputs[1].name = "Car"
        custom.outputs[1].bitrate = .kbps96
        custom.uploadID = custom.outputs[1].outputID
        check(!builtIn.matches(both, custom, in: []))
        let multi = DownloadPreset(name: "My players", options: both, conversion: custom)
        let choice = DownloadPresetChoice.saved(multi.id)
        let savedList = try JSONDecoder().decode([DownloadPreset].self, from: JSONEncoder().encode([multi]))
        check(choice.matches(both, custom, in: savedList) && choice.name(in: savedList) == multi.name)
        check(savedList[0].conversion.uploadOutput?.name == "Car" && savedList[0].conversion.name == "Home")
        check(!choice.matches(both, pair, in: savedList) && choice.name(in: []) == nil)
        custom.outputs[1].bitrate = .kbps320
        custom.outputs[1].sampleRate = .hz8000
        check(custom.presetError != nil)
        custom.outputs.removeLast()
        check(custom.presetError != nil && custom.configurationError == nil)
        custom.uploadID = custom.outputID
        check(custom.presetError == nil)
        custom.outputs.append(custom.outputs[0])
        check(custom.presetError != nil)
    }

    private static func checkBookFileInventory(in workspace: URL) async throws {
        let manager = FileManager.default
        let root = workspace.appending(component: "Book File Inventory")
        let otherRoot = workspace.appending(component: "One Off Archive")
        let moved = workspace.appending(component: "Moved in Finder")
        let device = workspace.appending(component: "Device")
        for path in [root, otherRoot, moved, device] { try manager.createDirectory(at: path, withIntermediateDirectories: true) }
        let layout = ArchiveLayout(root: root, template: ArchiveLayout.defaultTemplate)
        let otherLayout = ArchiveLayout(root: otherRoot, template: ArchiveLayout.defaultTemplate)
        let account = UUID().uuidString
        let suite = "BookFilesCheck-\(account)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let worker = ArchiveWorker(media: MediaTools(toolDirectory: nil), defaultsSuite: suite)
        let book = try matchingBook("Demo Book", asin: "B00DEMO001", authors: ["Example Author"])
        let m4b = root.appending(component: "Book.m4b")
        let chapterOne = otherRoot.appending(component: "Chapter 01.mp3")
        let chapterTwo = otherRoot.appending(component: "Chapter 02.mp3")
        let excerpt = root.appending(component: "Edited.m4b")
        let bytes = Data("mock audio".utf8)
        for file in [m4b, chapterOne, chapterTwo, excerpt] { try bytes.write(to: file) }
        await worker.recordBookVariant([m4b], for: book.id, account: account, layout: layout, kind: .converted)
        await worker.recordBookVariant([chapterOne, chapterTwo], for: book.id, account: account, layout: otherLayout, kind: .converted)
        await worker.recordBookVariant([excerpt], for: book.id, account: account, layout: layout, kind: .edited)

        let copies = await worker.bookFileCopies(for: book.id, account: account, matched: [])
        check(copies.count == 3 && copies.filter(\.isCompleteAudio).count == 2)
        check(copies.allSatisfy { $0.added != nil })
        check(await worker.bookFileCopies(for: book.id, account: "Unrelated account", matched: []).isEmpty)
        let owners = await worker.bookFileOwners(for: [m4b, chapterOne, excerpt], account: account, matches: [:])
        check(owners[m4b]?.0 == book.id && owners[m4b]?.1 == false)
        check(owners[chapterOne]?.1 == true && owners[excerpt]?.1 == true)
        let chapters = copies.first { $0.files == [chapterOne, chapterTwo] }!
        let plan = try await worker.bookFileDevicePlan(book: book, copy: chapters, destination: device)
        check(plan.copies.map(\.source) == [chapterOne, chapterTwo])

        let relocatedM4B = moved.appending(component: m4b.lastPathComponent)
        try manager.moveItem(at: m4b, to: relocatedM4B)
        let missing = await worker.bookFileCopies(for: book.id, account: account, matched: []).first { $0.files == [m4b] }!
        check(missing.missingFiles == [m4b] && !missing.isCompleteAudio)
        _ = try await worker.replaceBookFiles(missing, with: [relocatedM4B], book: book.id, account: account,
                                             layout: layout, matched: [])
        let linked = await worker.checkLinkedBookCopies(for: [book.id], account: account)
        check(linked.available[book.id] == [relocatedM4B])
        check(try Data(contentsOf: relocatedM4B) == bytes)

        let relocatedChapter = moved.appending(component: chapterTwo.lastPathComponent)
        try manager.moveItem(at: chapterTwo, to: relocatedChapter)
        let broken = await worker.bookFileCopies(for: book.id, account: account, matched: []).first { $0.files == chapters.files }!
        check(broken.missingFiles == [chapterTwo])
        try manager.moveItem(at: relocatedChapter, to: chapterTwo)
        do {
            try await worker.removeMissingBookFileEntries(broken, book: book.id, account: account, layout: layout, matched: [])
            fatalError("Missing reference cleanup changed a copy after its drive returned")
        } catch BookFilesError.stale { }
        try manager.moveItem(at: chapterTwo, to: relocatedChapter)
        try await worker.removeMissingBookFileEntries(broken, book: book.id, account: account, layout: layout, matched: [])
        let reopenedWorker = ArchiveWorker(media: MediaTools(toolDirectory: nil), defaultsSuite: suite)
        let reopened = await reopenedWorker.bookFileCopies(for: book.id, account: account, matched: [])
        check(!reopened.flatMap(\.files).contains(chapterTwo))
        let partial = reopened.first { $0.kind == .incomplete }!
        check(partial.files == [chapterOne] && !partial.isCompleteAudio && !partial.isPlayable)
        check(try Data(contentsOf: chapterOne) == bytes)
        check(try Data(contentsOf: relocatedChapter) == bytes)
        let inventory = await worker.inventory(for: [book.id], account: account, layout: otherLayout)
        check(inventory[book.id]?.files.isEmpty != false)
    }

    private static func checkPortableArchive(in workspace: URL) async throws {
        let manager = FileManager.default
        let backup = workspace.appending(component: "Portable Backup")
        let archive = workspace.appending(component: "Restored Archive")
        let player = workspace.appending(component: "Test Player")
        for directory in [backup, archive, player] {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let first = backup.appending(component: "First.m4b")
        let second = backup.appending(component: "Second.m4b")
        let audio = Data("saved".utf8)
        let changed = Data("other".utf8)
        try audio.write(to: first)
        try audio.write(to: second)
        let members = try [first, second].compactMap {
            try PortableArchiveFile.capture($0, root: backup, expectedBytes: audio.count, checksums: true)
        }
        check(members.count == 2)
        let group = PortableArchiveGroup(kind: .converted, files: members)
        try PortableArchive.write([.init(asin: "B000000001", title: "The First Story", authors: ["Example Author"],
                                         marketplace: "uk", audio: [group], extras: [])], in: backup)
        try PortableArchive.write([.init(asin: "B000000001", title: "The Other Story", authors: ["Example Author"],
                                         marketplace: "us", audio: [group], extras: [])], in: backup)
        check(try PortableArchive.read(in: backup).map(\.marketplace) == ["uk", "us"])

        let restoredFirst = archive.appending(component: "First.m4b")
        let restoredSecond = archive.appending(component: "Second.m4b")
        try changed.write(to: restoredFirst)
        try Data().write(to: restoredSecond)
        let repair = try PortableArchive.repair(from: backup, to: archive)
        check(repair.copies.count == 2)
        check(try PortableArchive.perform(repair) == 2)
        check(try Data(contentsOf: restoredFirst) == audio)
        check(try Data(contentsOf: archive.appending(component: "First.m4b.damaged-1")) == changed)
        check(try Data(contentsOf: archive.appending(component: "Second.m4b.damaged-1")).isEmpty)
        check(try PortableArchive.repair(from: backup, to: archive).copies.isEmpty)

        let book = PortableArchivePlan.PlayerBook(asin: "B000000001", title: "Cafe\u{301}: Story", author: "CON", audio: [first, second])
        let copy = try PortableArchive.player([book], to: player)
        check(copy.copies.map(\.target) == ["_CON/Café_ Story (B000000001)/001 - First.m4b",
                                           "_CON/Café_ Story (B000000001)/002 - Second.m4b"])
        let later = try PortableArchive.file(copy.copies[1].target, in: player)
        try manager.createDirectory(at: later.deletingLastPathComponent(), withIntermediateDirectories: true)
        try changed.write(to: later)
        let conflict = try PortableArchive.player([book], to: player)
        check(conflict.copies.isEmpty && conflict.skipped.count == 1)
        try audio.write(to: later)
        let resumed = try PortableArchive.player([book], to: player)
        check(resumed.copies.count == 1 && resumed.skipped.first?.contains("1 matching file") == true)
        let appeared = try PortableArchive.file(resumed.copies[0].target, in: player)
        try changed.write(to: appeared)
        do {
            _ = try PortableArchive.perform(resumed)
            fatalError("The player copy replaced a file added after preview")
        } catch {
            check(try Data(contentsOf: appeared) == changed)
        }

        let suite = "DownAudible.ArchiveCheck.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let worker = ArchiveWorker(media: MediaTools(toolDirectory: nil), defaultsSuite: suite)
        let backupLayout = ArchiveLayout(root: backup, template: ArchiveLayout.defaultTemplate)
        let entries = try PortableArchive.read(in: backup)
        let linked = try await worker.attachPortableArchive(entries, account: "demo-account", marketplace: "uk", layout: backupLayout)
        check(linked == 1)
        let inventory = await worker.inventory(for: [book.asin], account: "demo-account", layout: backupLayout)
        check(inventory[book.asin]?.files.count == 2)
        try changed.write(to: second)
        do {
            _ = try await worker.attachPortableArchive(entries, account: "second-account", marketplace: "uk", layout: backupLayout)
            fatalError("The portable archive attached an incomplete copy")
        } catch PortableArchiveError.emptyArchive {}
        do {
            _ = try PortableArchive.file("../link.m4b", in: backup)
            fatalError("The portable index accepted an outside path")
        } catch PortableArchiveError.unsafePath {}
        try manager.createSymbolicLink(at: backup.appending(component: "Linked"), withDestinationURL: archive)
        do {
            _ = try PortableArchive.file("Linked/First.m4b", in: backup)
            fatalError("The portable index accepted a linked folder")
        } catch PortableArchiveError.unsafePath {}
        let index = backup.appending(component: PortableArchive.indexName)
        let original = Data(#"""
        {"version":1,"books":[{"asin":"B000000003","title":"Recovered","authors":[],"marketplace":"uk",
          "audio":[{"kind":"converted","files":[{"path":"One.mp3","bytes":5},{"path":"../Outside.mp3","bytes":5}]},
                   {"kind":"converted","files":[{"path":"First.m4b","bytes":5}]}],
          "extras":[{"role":"pdf","label":"pdf","file":{"path":"Why?.pdf","bytes":5}}]}]}
        """#.utf8)
        try original.write(to: index)
        let recovered = try PortableArchive.read(in: backup)
        check(recovered.flatMap(\.files).map(\.path) == ["First.m4b"])
        check(try Data(contentsOf: index) == original)
        try PortableArchive.write(entries, in: backup)
        check(try Set(PortableArchive.read(in: backup).map(\.asin)) == ["B000000001", "B000000003"])
        let saved = try manager.contentsOfDirectory(at: backup, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("DownAudible Archive Before Path Recovery-") }
        check(saved.count == 1)
        check(try Data(contentsOf: saved[0]) == original)
    }

    private static func checkTransferNotifications() {
        let notRequested = TransferNotificationStatus(
            authorization: .notDetermined, notificationCenter: .disabled, alerts: .disabled, style: .none
        )
        check(notRequested.authorization == .notRequested && !notRequested.canSendTest && !notRequested.showsBanners)
        let blocked = TransferNotificationStatus(
            authorization: .denied, notificationCenter: .enabled, alerts: .enabled, style: .banner
        )
        check(blocked.authorization == .blocked && !blocked.canSendTest && !blocked.showsBanners)
        let centerOnly = TransferNotificationStatus(
            authorization: .authorized, notificationCenter: .enabled, alerts: .enabled, style: .none
        )
        check(centerOnly.authorization == .allowed && centerOnly.canSendTest && !centerOnly.showsBanners)
        let bannersOnly = TransferNotificationStatus(
            authorization: .authorized, notificationCenter: .disabled, alerts: .enabled, style: .banner
        )
        check(bannersOnly.authorization == .allowed && !bannersOnly.canSendTest && bannersOnly.showsBanners)
        let provisional = TransferNotificationStatus(
            authorization: .provisional, notificationCenter: .enabled, alerts: .disabled, style: .none
        )
        check(provisional.authorization == .allowed && provisional.canSendTest)

        let first = TransferNotificationJob(id: UUID(), title: "First book")
        let second = TransferNotificationJob(id: UUID(), title: "Second book")
        let single = TransferNotificationContent.batch(.downloadCompleted, jobs: [first])
        check(single?.body == first.title && single?.sound == nil)
        check(TransferNotificationContent.transferIDs(in: single?.userInfo ?? [:]) == [first.id])
        let batch = TransferNotificationContent.batch(.conversionFailed, jobs: [first, second])
        check(batch?.title == TransferFeedbackEvent.conversionFailed.displayName && batch?.sound == nil)
        check(TransferNotificationContent.transferIDs(in: batch?.userInfo ?? [:]) == [first.id, second.id])
        check(TransferNotificationContent.batch(.conversionFailed, jobs: []) == nil)
        var preferences = TransferFeedbackPreferences()
        check(preferences[.bookFinished].delivery == .off)
        preferences[.bookFinished].setDelivery(.soundOnly)
        check(preferences[.bookFinished].sound.source == .builtIn && preferences[.queueFinished].delivery == .off)
        check(TransferNotificationContent.batch(.bookFinished, jobs: [first]) == nil)
        check(TransferNotificationContent.batch(.queueFinished, jobs: [first]) == nil)
        let test = TransferNotificationContent.test()
        check(test.sound == nil && TransferNotificationContent.transferIDs(in: test.userInfo).isEmpty)
        check(TransferNotificationContent.transferIDs(in: [:]).isEmpty)
    }

    private static func checkDownloadPacing(in workspace: URL) async throws {
        let file = workspace.appending(path: "DownloadUsage.json")
        let pacer = DownloadPacer(file: file)
        let start = Date(timeIntervalSince1970: 1_000_000)
        let first = UUID()
        let owned = try await pacer.begin(.init(), job: UUID(), plus: false, now: start)
        try await pacer.complete(owned, bytes: 800_000, now: start)
        let plus = try await pacer.begin(.init(), job: first, plus: true, now: start.addingTimeInterval(30))
        try await pacer.complete(plus, bytes: 1_200_000, now: start.addingTimeInterval(30))
        let retry = try await pacer.begin(.init(), job: first, plus: true, now: start.addingTimeInterval(60))
        try await pacer.complete(retry, bytes: 0, now: start.addingTimeInterval(60))

        let reopened = DownloadPacer(file: file)
        let model = DownloadPacing(scope: .plus, unit: .books, limit: 1)
        do {
            _ = try await reopened.begin(model, job: UUID(), plus: true, now: start.addingTimeInterval(90))
            fatalError("An already used Plus allowance admitted another title")
        } catch let deferred as DownloadPacer.Deferred {
            check(deferred.until == start.addingTimeInterval(86_430))
        }
        let exempt = try await reopened.begin(model, job: UUID(), plus: false, now: start.addingTimeInterval(90))
        await reopened.release(exempt)
        do {
            _ = try await reopened.begin(DownloadPacing(scope: .all, unit: .megabytes, limit: 1), job: UUID(),
                                         plus: false, now: start.addingTimeInterval(90))
            fatalError("The data allowance should delay a new request")
        } catch let deferred as DownloadPacer.Deferred {
            check(deferred.until == start.addingTimeInterval(86_430))
        }
    }

    private static func checkTransferFeedback() {
        let output = URL(filePath: "/fixture.m4b")
        let success = Transfer.Status.done(output, note: nil)
        let failure = Transfer.Status.failed("Fixture failure")
        var progress = TransferFeedbackProgress(isDownload: true)
        check(progress.outcomes(for: success).isEmpty)
        check(progress.outcomes(for: failure) == [.downloadFailed])
        progress.record(.downloaded)
        progress.record(.preparingConversion)
        check(progress.outcomes(for: failure) == [.downloadCompleted, .conversionFailed])
        progress.record(.downloading)
        check(progress.outcomes(for: failure) == [.downloadFailed])
        progress.record(.downloaded)
        progress.record(.preparingConversion)
        progress.record(.converted)
        check(progress.outcomes(for: success) == [.downloadCompleted, .conversionCompleted])
        check(progress.outcomes(for: .cancelled).isEmpty)

        var conversion = TransferFeedbackProgress(isDownload: false)
        check(conversion.outcomes(for: success).isEmpty)
        check(conversion.outcomes(for: failure) == [.conversionFailed])
        conversion.record(.converted)
        check(conversion.outcomes(for: success) == [.conversionCompleted])

        var settings = TransferFeedbackPreferences.Settings()
        settings.sound.source = .custom
        settings.setDelivery(.soundOnly)
        check(settings.sound.source == .builtIn)
    }

    private static func checkAAXCleanup(in workspace: URL) async throws {
        let defaults = UserDefaults.standard
        let originalIndex = defaults.object(forKey: "ArchiveIndex")
        defer { defaults.set(originalIndex, forKey: "ArchiveIndex") }
        let tools = workspace.appending(path: "AAX Cleanup Tools", directoryHint: .isDirectory)
        let trash = workspace.appending(path: "Test Trash", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        let probe = #"""
            #!/bin/sh
            for input do :; done
            case "$input" in
                *.aax)
                    printf '%s\n' '{"streams":[{"index":0,"codec_type":"audio","codec_name":"aac","duration":"2","sample_rate":"44100","channels":1}],"chapters":[{"start_time":"0","end_time":"1","tags":{"title":"One"}},{"start_time":"1","end_time":"2","tags":{"title":"Two"}}],"format":{}}'
                    ;;
                *.mp3)
                    [ "$(cat "$input")" = mp3 ] || exit 1
                    printf '%s\n' '{"streams":[{"index":0,"codec_type":"audio","codec_name":"mp3","duration":"1","sample_rate":"44100","channels":1}],"chapters":[],"format":{}}'
                    ;;
                *) exit 1 ;;
            esac
            """#
        let encoder = #"""
            #!/bin/sh
            set -eu
            start=0
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    -ss) start=$2; shift ;;
                    -i) [ -n "${input:-}" ] || input=$2; shift ;;
                esac
                output=$1
                shift
            done
            case "$input" in
                */Incomplete.aax) [ "$start" = 0 ] || exit 1 ;;
                */Changed.aax) printf '%s' replacement > "$input" ;;
            esac
            printf '%s' mp3 > "$output"
            """#
        for (name, script) in [("ffprobe", probe), ("ffmpeg", encoder)] {
            let url = tools.appending(path: name)
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let retryMarker = trash.appending(path: "Allow Retry")
        let worker = ArchiveWorker(media: MediaTools(toolDirectory: tools)) { source in
            if ["Retry.aax", "DamagedOutput.aax"].contains(source.lastPathComponent),
               !FileManager.default.fileExists(atPath: retryMarker.path) {
                throw CocoaError(.fileWriteNoPermission)
            }
            try FileManager.default.moveItem(at: source, to: trash.appending(path: source.lastPathComponent))
        }
        let layout = ArchiveLayout(root: workspace.appending(path: "Cleanup Outputs"), template: ArchiveLayout.defaultTemplate)
        var defaultsOnly = ConversionPreferences()
        defaultsOnly.format = .mp3
        defaultsOnly.chapterMode = .separate
        var cleanup = defaultsOnly
        cleanup.moveAAXToTrash = true
        check(!defaultsOnly.cleansUpAAX && cleanup.cleansUpAAX)
        check(cleanup.outputRecipe == defaultsOnly.outputRecipe)
        let preferences = try JSONEncoder().encode(cleanup)
        check(try JSONDecoder().decode(ConversionPreferences.self, from: preferences).cleansUpAAX)

        func source(_ title: String) throws -> LocalAudioFile {
            let url = workspace.appending(path: title + ".aax")
            try Data("source".utf8).write(to: url)
            return LocalAudioFile(url: url, format: "aax", title: title, author: nil, asin: nil, durationSeconds: 2)
        }

        func convert(_ file: LocalAudioFile, preferences: ConversionPreferences, requestID: UUID = UUID()) async throws -> ExportReceipt {
            try await worker.convert(
                file, audible: AudibleClient(), layout: layout, activationBytes: "12345678", existingFiles: .reuse,
                conversion: preferences, requestID: requestID, progress: { _, _ in }
            )
        }
        let ready = try source("Complete")
        var multiple = ConversionPreferences()
        multiple.addOutput()
        multiple.uploadID = multiple.outputs[1].outputID
        check(multiple.outputs.count == 2 && multiple.uploadOutput?.format == .mp3)
        check(multiple.outputRecipe == ConversionPreferences())
        let restored = try JSONDecoder().decode(ConversionPreferences.self, from: JSONEncoder().encode(multiple))
        check(restored == multiple && restored.configurationError == nil)
        multiple.outputs.removeLast()
        check(multiple.uploadOutput == nil)

        let written = try await convert(ready, preferences: cleanup)
        check(written.converted.count == 2 && written.converted.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        check(written.removedAAX == [ready.url] && written.note == nil)
        check(!FileManager.default.fileExists(atPath: ready.url.path))
        check(try Data(contentsOf: trash.appending(path: "Complete.aax")) == Data("source".utf8))

        let disabled = try source("Keep")
        let saved = try await convert(disabled, preferences: defaultsOnly)
        let reused = try await convert(disabled, preferences: cleanup)
        check(reused.converted == saved.converted && reused.removedAAX.isEmpty)
        check(FileManager.default.fileExists(atPath: disabled.url.path))

        var local = layout
        var previous = try JSONSerialization.jsonObject(with: JSONEncoder().encode(local.naming)) as! [String: Any]
        previous.removeValue(forKey: "saveBesideSource")
        previous.removeValue(forKey: "keepSourceFilename")
        let oldData = try JSONSerialization.data(withJSONObject: previous)
        check(try JSONDecoder().decode(OutputNaming.self, from: oldData) == local.naming)
        local.naming.saveBesideSource = true
        local.naming.keepSourceFilename = true
        local.naming.chapterFilenameTemplate = "Other - {chapterNumber}"
        let firstChapter = workspace.appending(path: "Keep - 01.mp3")
        try Data("existing".utf8).write(to: firstChapter)
        let beside = try await worker.convert(
            disabled, audible: AudibleClient(), layout: local, activationBytes: "12345678", existingFiles: .reuse,
            conversion: defaultsOnly, requestID: UUID(), progress: { _, _ in }
        )
        check(beside.converted.map(\.lastPathComponent) == ["Keep - 01 (2).mp3", "Keep - 02.mp3"])
        check(beside.converted.allSatisfy { $0.deletingLastPathComponent().path == workspace.resolvingSymlinksInPath().path })
        check(try Data(contentsOf: firstChapter) == Data("existing".utf8))
        check(try Data(contentsOf: disabled.url) == Data("source".utf8))

        let incomplete = try source("Incomplete")
        do {
            _ = try await convert(incomplete, preferences: cleanup)
            fatalError("A failed chapter should fail the job")
        } catch MediaError.conversionFailed {}
        check(FileManager.default.fileExists(atPath: incomplete.url.path))

        let changed = try source("Changed")
        let changedResult = try await convert(changed, preferences: cleanup)
        check(changedResult.removedAAX.isEmpty && changedResult.note?.contains("changed during conversion") == true)
        check(try Data(contentsOf: changed.url) == Data("replacement".utf8))

        let retry = try source("Retry")
        let requestID = UUID()
        let firstAttempt = try await convert(retry, preferences: cleanup, requestID: requestID)
        check(firstAttempt.removedAAX.isEmpty && firstAttempt.note?.contains("MP3 export was saved") == true)
        check(FileManager.default.fileExists(atPath: retry.url.path))

        let damaged = try source("DamagedOutput")
        let damagedRequestID = UUID()
        let beforeDamage = try await convert(damaged, preferences: cleanup, requestID: damagedRequestID)
        check(beforeDamage.removedAAX.isEmpty && beforeDamage.converted.count == 2)
        let damagedChapter = beforeDamage.converted[1]
        let oldBytes = try Data(contentsOf: damagedChapter)
        let date = try damagedChapter.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let outputHandle = try FileHandle(forWritingTo: damagedChapter)
        try outputHandle.write(contentsOf: Data(repeating: 0, count: oldBytes.count))
        try outputHandle.close()
        if let date {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: damagedChapter.path)
        }

        try Data().write(to: retryMarker)
        let secondAttempt = try await convert(retry, preferences: cleanup, requestID: requestID)
        check(secondAttempt.converted == firstAttempt.converted && secondAttempt.removedAAX == [retry.url])
        check(!FileManager.default.fileExists(atPath: retry.url.path))
        let afterDamage = try await convert(damaged, preferences: cleanup, requestID: damagedRequestID)
        check(afterDamage.removedAAX.isEmpty && afterDamage.note?.contains("could not be verified") == true)
        check(FileManager.default.fileExists(atPath: damaged.url.path))
        check(try Data(contentsOf: damagedChapter).count == oldBytes.count)

        let cancelled = try source("Cancelled")
        let (published, signal) = AsyncStream<Void>.makeStream()
        let (waiting, release) = AsyncStream<Void>.makeStream()
        defer { release.finish() }
        let job = Task { [cleanup] in
            defer { signal.finish() }
            return try await worker.convert(
                cancelled, audible: AudibleClient(), layout: layout, activationBytes: "12345678", existingFiles: .reuse,
                conversion: cleanup, requestID: UUID(), progress: { _, fraction in
                    guard fraction == 1 else { return }
                    signal.yield(())
                    for await _ in waiting { break }
                }
            )
        }
        for await _ in published {
            job.cancel()
            break
        }
        do {
            _ = try await job.value
            fatalError("Cancelling after publishing the MP3 files should stop cleanup.")
        } catch is CancellationError {}
        check(FileManager.default.fileExists(atPath: cancelled.url.path))
    }

    private static func checkLosslessChapters() throws {
        let data = Data(#"""
            {"streams":[{"index":0,"codec_type":"audio","codec_name":"aac","profile":"LC",
            "sample_rate":"44100","channels":1,"time_base":"1/44100","start_pts":0,"duration_ts":132300}],
            "chapters":[],"format":{}}
            """#.utf8)
        let probe = try JSONDecoder().decode(AudioProbe.self, from: data)
        let ranges: [Range<Int64>?] = [0..<1_305, 1_305..<2_719, 2_719..<3_599, 3_599..<5_999, 5_999..<6_000]
        let chapters = LosslessChapter.plan(ranges, sources: [probe.audio, probe.audio], enabled: true)
        check(chapters.map { $0?.sourceIndex } == [0, 0, nil, 1, 1])
        check(chapters[0]?.sampleCount == 57_551)
        check(chapters[1]?.sampleCount == 62_357)
        check(chapters[4]?.sampleCount == 44)
        check(LosslessChapter.plan(ranges, sources: [probe.audio], enabled: false).allSatisfy { $0 == nil })

        var preferences = ConversionPreferences()
        preferences.chapterMode = .separate
        let saved = try JSONEncoder().encode(preferences.outputRecipe)
        check(!String(decoding: saved, as: UTF8.self).contains("losslessChapterAudio"))
        check(try !JSONDecoder().decode(ConversionPreferences.self, from: saved).copyChapterAudio)
        preferences.copyChapterAudio = true
        let updated = try JSONEncoder().encode(preferences.outputRecipe)
        check(try JSONDecoder().decode(ConversionPreferences.self, from: updated).copyChapterAudio)
        preferences.sampleRate = .hz44100
        check(!preferences.outputRecipe.copyChapterAudio)
        preferences.sampleRate = .automatic
        preferences.format = .mp3
        check(!preferences.outputRecipe.copyChapterAudio)
    }

    private static func checkFolderMatching(in workspace: URL) async throws {
        let book = try matchingBook("Journey", asin: "B000000011", duration: 60)
        let tracks = try [2, 1].map { number in
            let url = workspace.appending(path: "\(number).mp3")
            try Data("Track \(number)".utf8).write(to: url)
            return LocalAudioFile(url: url, format: "mp3", title: "Track", author: nil, asin: book.id,
                                  durationSeconds: 30, trackNumber: number, trackTotal: 2)
        }
        let suggestions = try AudioImport.matches(tracks, books: [book], existing: [])
        precondition(suggestions.count == 1 && suggestions[0].selected && suggestions[0].files[0].trackNumber == 1)
        let incomplete = try AudioImport.matches([tracks[0]], books: [book], existing: [])
        precondition(incomplete[0].incomplete && !incomplete[0].selected)
        let parts = try [3, 1, 2].map { number in
            let url = workspace.appending(path: "Journey - Part 0\(number) of 3.mp3")
            try Data("Part \(number)".utf8).write(to: url)
            return LocalAudioFile(url: url, format: "mp3", title: "Track", author: nil, asin: book.id, durationSeconds: 20)
        }
        let ordered = try AudioImport.matches(parts, books: [book], existing: [])
        check(ordered.count == 1 && ordered[0].selected && ordered[0].files.compactMap(\.trackNumber) == [1, 2, 3])
        let gap = try AudioImport.matches(Array(parts.prefix(2)), books: [book], existing: [])
        check(gap.count == 1 && gap[0].incomplete && !gap[0].selected)
        let tools = workspace.appending(path: "ScanTools", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: false)
        let probe = tools.appending(path: "ffprobe")
        let script = #"""
            #!/bin/sh
            for file do :; done
            case "$file" in
                */Imported.m4b)
                    tags='{"title":"A Different Name","asin":"Unspecified","com.apple.iTunes:ASIN":"b000000001"}' ;;
                */AnotherName.m4a)
                    tags='{"title":"The Opening","album":"The River: A Story (Unabridged)","artist":"A Narrator","album_artist":"Zoë Bell"}' ;;
                */Chapter.mp3)
                    tags='{"asin":"B000000004","album":"Winter","tracktotal":"12"}' ;;
                */Edited.m4b)
                    tags='{"asin":"B000000009","title":"Edited Fixture","DOWNAUDIBLE_EDITED":"1"}' ;;
                */Spring.aax)
                    tags='{"title":"Spring","album_artist":"Audible Studios"}' ;;
                *) exit 1 ;;
            esac
            printf '{"streams":[{"index":0,"codec_type":"audio","duration":"600"}],"chapters":[],"format":{"tags":%s}}\n' "$tags"
            """#
        try script.write(to: probe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: probe.path)

        let library = workspace.appending(path: "Existing Audio", directoryHint: .isDirectory)
        let layout = ArchiveLayout(root: library, template: ArchiveLayout.defaultTemplate)
        let title = ArchiveTitle(title: "The River", author: "Zoë Bell", asin: "B000000002")
        let archiveFolder = try layout.directory(for: title, format: "aax")
        try FileManager.default.createDirectory(at: archiveFolder, withIntermediateDirectories: true)
        let archived = archiveFolder.appending(path: "Custom File.aax")
        let springFolder = try layout.directory(
            for: ArchiveTitle(title: "Spring", author: "Zoe Bell", asin: nil), format: "aax"
        )
        try FileManager.default.createDirectory(at: springFolder, withIntermediateDirectories: true)
        let conflictingArtist = springFolder.appending(path: "Spring.aax")
        let original = library.appending(path: "Other App Export [B000000001].aax")
        let untagged = library.appending(path: "Other App Export.aaxc")
        let converted = library.appending(path: "Imported.m4b")
        let album = library.appending(path: "AnotherName.m4a")
        let chapter = library.appending(path: "Chapter.mp3")
        let edited = library.appending(path: "Edited.m4b")
        let compact = library.appending(path: "BehindtheClouds_AAX_64_64.aax")
        let nameAndAuthor = library.appending(path: "Jules Verne - The Lighthouse.aaxc")
        let ignored = library.appending(path: "Unsupported.flac")
        let audio = [archived, conflictingArtist, original, untagged, converted, album, chapter, edited, compact, nameAndAuthor]
        for url in audio + [ignored] {
            try Data().write(to: url)
        }

        let files = try await MediaTools(toolDirectory: tools).scan(library)
        check(Set(files.map(\.url)) == Set(audio))
        let index = LocalAudioIndex(files: files)
        let shortened = try matchingBook("Edited Fixture", asin: "B000000009", duration: 600)
        check(files.first { $0.url == edited }?.isSegment == true)
        check(try index.matches(for: [shortened]).isEmpty)
        let imported = try matchingBook("Other App Export", asin: "B000000001", duration: 600)
        check(try index.matches(for: [imported]) == [imported.id: [original]])
        check(try LocalAudioIndex(files: files.filter { $0.url != original })
            .matches(for: [imported]) == [imported.id: [converted]])
        let otherEdition = try matchingBook("Other App Export", asin: "B000000101", duration: 600)
        check(try index.matches(for: [imported, otherEdition]) == [imported.id: [original]])

        let river = try matchingBook("The River", asin: "B000000002", authors: ["Zoe Bell"])
        let compactName = try matchingBook("Behind the Clouds", asin: "B000000005")
        let lighthouse = try matchingBook("The Lighthouse", asin: "B000000006", authors: ["Jules Verne"])
        let spring = try matchingBook("Spring", asin: "B000000007", authors: ["Zoe Bell"], duration: 600)
        check(try index.matches(for: [river, compactName, lighthouse, spring]) == [
            river.id: [archived], compactName.id: [compact], lighthouse.id: [nameAndAuthor], spring.id: [conflictingArtist]
        ])

        let wrongIdentifier = try matchingBook("A Different Name", asin: "B000000003", duration: 600)
        let onlyChapter = try matchingBook("Winter", asin: "B000000004")
        let wrongAuthor = try matchingBook("The River", asin: "B000000008", authors: ["Another Author"])
        let anotherClouds = try matchingBook("Behind the Clouds", asin: "B000000105")
        check(try index.matches(for: [wrongIdentifier, onlyChapter, wrongAuthor, compactName, anotherClouds]).isEmpty)

        let outsideArchive = LocalAudioIndex(files: files.filter { $0.url != archived })
        let sameDuration = try matchingBook(
            "The River", asin: "B000000002", subtitle: "A Story", authors: ["Another Author", "Zoe Bell"], duration: 600
        )
        let differentDuration = try matchingBook(
            "The River", asin: "B000000102", subtitle: "A Story", authors: ["Zoe Bell"], duration: 1_200
        )
        check(try outsideArchive.matches(for: [sameDuration, differentDuration]) == [sameDuration.id: [album]])
    }

    private static func checkMediaErrors(in workspace: URL) async throws {
        let probe = workspace.appending(path: "probe-without-audio")
        let script = """
            #!/bin/sh
            printf '%s\\n' '{"streams":[],"chapters":[],"format":{}}'
            """
        try script.write(to: probe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: probe.path)
        let source = workspace.appending(path: "Empty.m4a")
        do {
            _ = try await MediaTools.probe(source, options: [], ffprobe: probe, directory: workspace)
            fatalError("A missing source should be reported before probing")
        } catch MediaError.sourceMissing {}
        try Data().write(to: source)
        do {
            _ = try await MediaTools.probe(source, options: [], ffprobe: probe, directory: workspace)
            fatalError("A readable container with no audio should have its own error")
        } catch MediaError.noAudioTrack {}
        check(MediaError.conversionFailure(from: Data("Error closing file: No space left on device".utf8)) == .destinationFull)
        check(MediaError.conversionFailure(from: Data("Error opening output files: Permission denied".utf8)) == .destinationPermissionDenied)
        check(MediaError.conversionFailure(from: Data("Unhandled detail in /private/book.m4a".utf8)) == .conversionFailed)
    }

    private static func matchingBook(
        _ title: String, asin: String, subtitle: String? = nil, authors: [String] = [], duration: Int? = nil
    ) throws -> AudibleBook {
        var attributes: [String: Any] = [
            "asin": asin, "title": title, "authors": authors, "narrators": [String](),
            "hasPDF": false, "isDownloadable": true
        ]
        attributes["subtitle"] = subtitle
        attributes["durationSeconds"] = duration
        return try JSONDecoder().decode(AudibleBook.self, from: JSONSerialization.data(withJSONObject: attributes))
    }

    private static func checkLiveLibrary(in workspace: URL) async throws {
        let fixture = URL(filePath: "Windows/tests/portable-catalogue.json")
        let shared = try JSONDecoder().decode(LiveLibrary.self, from: Data(contentsOf: fixture))
        let fixtureRoot = workspace.appending(path: "Shared")
        try shared.write(fixtureRoot, replacing: nil)
        check(try LiveLibrary.read(fixtureRoot) == shared)
        var fixtureUpdate = shared
        fixtureUpdate.revision = UUID()
        fixtureUpdate.profiles[0].tags = [:]
        try fixtureUpdate.write(fixtureRoot, replacing: shared.revision, baseline: shared)
        check(try LiveLibrary.read(fixtureRoot) == fixtureUpdate)
        let fileURL = LiveLibrary.location(fixtureRoot)
        let contents = try FileManager.default.contentsOfDirectory(atPath: fileURL.deletingLastPathComponent().path)
        check(contents == [fileURL.lastPathComponent])
        let root = workspace.appending(path: "Live", directoryHint: .isDirectory)
        let other = workspace.appending(path: "Moved", directoryHint: .isDirectory)
        let lease = try LiveLibrary.Lease(root, creating: true)
        defer { withExtendedLifetime(lease) {} }
        let book = try matchingBook("Journey", asin: "B000000011")
        let file = root.appending(path: "Journey.m4b")
        try Data("audio".utf8).write(to: file)
        let group = LiveLibrary.Group(id: "copy", asin: book.id, kind: .converted,
                                      paths: ["Journey.m4b"], sizes: [5], managed: true, complete: true, recipe: nil)
        let account = UUID()
        let profile = LiveLibrary.Profile(id: account, name: "One", marketplace: .unitedKingdom,
                                          books: [book], groups: [group])
        try checkPathRecovery(in: workspace, profile: profile)
        var filters = LibraryFilters()
        filters[.author] = "Demo"
        filters.listening = .started
        let saved = SavedLibraryView(name: "Started", search: "Travel", sort: LibrarySort(field: .duration), filters: filters)
        var document = LiveLibrary(profiles: [profile])
        document.profiles[0].views = [saved.name: LiveLibrary.View(saved)]
        let legacy = root.appending(path: LiveLibrary.legacy)
        try JSONEncoder().encode(document).write(to: legacy)
        try LiveLibrary.read(root).migrate(in: root)
        check(!FileManager.default.fileExists(atPath: legacy.path))
        check(try LiveLibrary.read(root, expecting: document.libraryID).profiles[0].groups.count == 1)
        // Exercise the actual Windows reader and writer on the same offline catalogue.
        let roundTrip = Process()
        roundTrip.executableURL = URL(filePath: "/usr/bin/env")
        roundTrip.arguments = ["python3", "-c", """
            import sys
            from pathlib import Path
            sys.path.insert(0, "Windows")
            from downaudible_windows.live_library import read, commit, identity
            root = Path(sys.argv[1])
            doc = read(root)
            previous = doc["revision"]
            doc["revision"] = identity()
            doc["profiles"][0]["tags"] = {"B000000011": ["Train"]}
            view = doc["profiles"][0]["views"]["Started"]
            assert view["filters"]["authors"] == "Demo" and view["sort"] == "durationSeconds"
            view["reverse"] = True
            commit(root, doc, previous)
            """, root.path]
        try roundTrip.run()
        roundTrip.waitUntilExit()
        check(roundTrip.terminationStatus == 0)
        let updated = try LiveLibrary.read(root, expecting: document.libraryID)
        let view = updated.profiles[0].views?["Started"]?.saved(name: "Started")
        check(view?.sort.direction == .descending && view?.filters == filters)
        check(updated.revision != document.revision && updated.profiles.first?.tags[book.id] == ["Train"])
        check((try? LiveLibrary.read(root, expecting: UUID())) == nil)
        check((try? LiveLibrary.Lease(root)) == nil)
        check((try? document.write(root, replacing: UUID())) == nil)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let suite = "LibraryChecks-\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let probe = root.appending(path: "ffprobe")
        try "#!/bin/sh\nexit 1\n".write(to: probe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: probe.path)
        let worker = ArchiveWorker(media: MediaTools(toolDirectory: root), defaultsSuite: suite)
        let local = ArchiveLayout(root: root, template: ArchiveLayout.defaultTemplate)
        let legacyPart = root.appending(component: "Why?.mp3")
        let firstPart = root.appending(component: "First.mp3")
        try Data("first".utf8).write(to: firstPart)
        try Data("second".utf8).write(to: legacyPart)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Link"), withDestinationURL: other)
        let record = ArchiveWorker.Record(
            converted: file, history: [[firstPart, legacyPart], [root.appending(path: "NUL/Book.m4b")],
                                       [root.appending(path: "Link/Other.m4b")]],
            cover: root.appending(path: "Image.txt"), pdf: root.appending(path: "Missing.pdf"),
            annotations: root.appending(path: "DownAudible Library/Private.json")
        )
        let key = await worker.recordKey(local, account.uuidString, book.id)
        let defaults = UserDefaults(suiteName: suite)!
        let encoded = try JSONEncoder().encode([key: record])
        defaults.set(encoded, forKey: "ArchiveIndex")
        var snapshot = updated
        snapshot.profiles[0].groups = await worker.libraryGroups(in: root, account: account.uuidString)
        snapshot.revision = UUID()
        try snapshot.write(root, replacing: updated.revision, baseline: updated)
        check(Set(snapshot.profiles[0].groups.flatMap(\.paths)) == ["Journey.m4b", "Missing.pdf"])
        check(try LiveLibrary.read(root) == snapshot)
        check(await worker.libraryGroups(in: root, account: account.uuidString) == snapshot.profiles[0].groups)
        check(await worker.libraryGroups(in: root.appending(path: "./"), account: account.uuidString) == snapshot.profiles[0].groups)
        check(defaults.data(forKey: "ArchiveIndex") == encoded)
        check(try Data(contentsOf: legacyPart) == Data("second".utf8))
        for path in ["Why?.m4b", "NUL/Book.m4b", "Link/Other.m4b", "DownAudible Library/Book.m4b", "../Other.m4b"] {
            var invalid = document
            invalid.profiles[0].groups[0].paths = [path]
            do {
                try invalid.validate(in: root)
                fatalError("Accepted invalid library path")
            } catch PortableArchiveError.unsafePath {}
        }
        let copies = try await worker.stageMove([group], from: root, to: other)
        check(copies.count == 1 && FileRevision(file) != nil)
        check(try Data(contentsOf: copies[0].target) == Data("audio".utf8))
        let layout = ArchiveLayout(root: other, template: ArchiveLayout.defaultTemplate)
        try await worker.installGroups([group], account: account.uuidString, layout: layout)
        let inventory = await worker.inventory(for: [book.id], account: account.uuidString, layout: layout)
        check(inventory[book.id]?.files == [copies[0].target])
        let repeated = try? await worker.stageMove([group], from: root, to: other)
        check(repeated == nil && FileRevision(file) != nil)
        let prior = try await worker.discover(in: other, account: account.uuidString, books: [book], existing: [],
                                              excluded: [], dismissed: [:], automatic: false)
        check(prior.isEmpty)
        let windowsRecipe = #"{"format":"m4b","chapter_mode":"single","audio_mode":"automatic","bitrate":0,"channels":0,"sample_rate":0,"mp3_bitrate_mode":"automatic","mp3_quality":2,"embed_artwork":true,"preserve_metadata":true,"embed_chapters":true,"copy_chapter_audio":false}"#
        let windowsGroup = LiveLibrary.Group(id: "windows", asin: book.id, kind: .converted, paths: ["Journey.m4b"],
                                      sizes: [5], managed: true, complete: true, recipe: windowsRecipe)
        var variants = [windowsGroup]
        for (kind, suffix) in [(BookFileKind.original, "aax"), (.pdf, "pdf"), (.annotations, "json")] {
            for index in 1...2 {
                let path = "Journey-\(index).\(suffix)"
                variants.append(.init(id: path, asin: book.id, kind: kind, paths: [path], sizes: [5],
                                      managed: index == 1, complete: true, recipe: nil))
            }
        }
        try await worker.installGroups(variants, account: account.uuidString, layout: layout)
        let exported = await worker.libraryGroups(in: other, account: account.uuidString)
        check(exported.count == variants.count)
        for item in variants {
            check(exported.contains { $0.kind == item.kind && $0.paths == item.paths && $0.managed == item.managed })
        }
        let selection = await worker.shelfBook(book, account: account.uuidString, layout: layout,
                                                output: ConversionPreferences(), includePDF: false)
        check(selection?.audio == [copies[0].target])
        try await worker.installGroups([group], account: account.uuidString, layout: layout)
        try FileManager.default.moveItem(at: copies[0].target, to: other.appending(path: "Unknown.m4b"))
        let moved = try await worker.discover(in: other, account: account.uuidString, books: [book], existing: [],
                                              excluded: [], dismissed: [:], automatic: false)
        check(moved.count == 1 && moved[0].asin == book.id && !moved[0].selected)
        check(moved[0].reason.contains("another location"))
    }

    private static func checkPathRecovery(in workspace: URL, profile: LiveLibrary.Profile) throws {
        let manager = FileManager.default
        let root = workspace.appending(path: "Recovery")
        let lease = try LiveLibrary.Lease(root, creating: true)
        let file = LiveLibrary.location(root)
        let folder = file.deletingLastPathComponent()
        var broken = LiveLibrary(profiles: [profile])
        broken.profiles[0].groups.append(.init(id: "mixed", asin: "B000000011", kind: .converted,
            paths: ["One.mp3", "../Outside.mp3"], sizes: [5, 5], managed: true, complete: true, recipe: nil))
        try CatalogueDatabase.save(broken, at: file, previous: nil)
        let bytes = try Data(contentsOf: file)
        check((try? LiveLibrary.read(root)) == nil)
        check((try? LiveLibrary.open(root, mediaRoot: root, expecting: UUID(), lease: lease)) == nil)
        let preview = try LiveLibrary.open(root, mediaRoot: root)
        check(preview.profiles == [profile] && preview.revision == broken.revision)
        check(try Data(contentsOf: file) == bytes)
        let restored = try LiveLibrary.open(root, mediaRoot: root, expecting: broken.libraryID, lease: lease)
        check(restored.profiles == [profile] && restored.revision != broken.revision)
        check(try LiveLibrary.read(root) == restored)
        check(try LiveLibrary.open(root, mediaRoot: root, lease: lease) == restored)
        let backups = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("Before Path Recovery-") }
        check(backups.count == 1)
        check(try CatalogueDatabase(backups[0]).load() == broken)

        let old = workspace.appending(path: "Legacy")
        let oldLease = try LiveLibrary.Lease(old, creating: true)
        let json = old.appending(path: LiveLibrary.legacy)
        var malformed = broken
        malformed.profiles[0].groups[1].sizes = []
        try JSONEncoder().encode(malformed).write(to: json)
        check((try? LiveLibrary.open(old, mediaRoot: old, lease: oldLease)) == nil)
        check(!manager.fileExists(atPath: LiveLibrary.location(old).path))
        try JSONEncoder().encode(broken).write(to: json)
        check(try LiveLibrary.open(old, mediaRoot: old, lease: oldLease).profiles == [profile])
        check(try LiveLibrary.read(old).profiles == [profile])
        let preserved = try manager.contentsOfDirectory(at: json.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("Before SQLite-") }
        check(try JSONDecoder().decode(LiveLibrary.self, from: Data(contentsOf: preserved!)) == broken)
    }

    private static func checkMediaChapterBounds() throws {
        let input = Data("""
            {
              "streams": [{"index": 0, "codec_type": "audio", "duration": "2.000"}],
              "chapters": [
                {"start_time": "0.000", "end_time": "5.000", "tags": {"title": "Audio"}},
                {"start_time": "2.500", "end_time": "5.000", "tags": {"title": "Past the Audio"}}
              ],
              "format": {"duration": "5.000"}
            }
            """.utf8)
        let probe = try JSONDecoder().decode(AudioProbe.self, from: input)
        check(probe.durationMilliseconds == 2_000)
        let chapters = MediaTags.markers(probes: [probe, probe], supplied: [], title: nil)
        check(chapters == [
            MediaChapter(startMilliseconds: 0, durationMilliseconds: 2_000, title: "Audio"),
            MediaChapter(startMilliseconds: 2_000, durationMilliseconds: 2_000, title: "Audio")
        ])

        let supplied = [
            MediaChapter(startMilliseconds: 0, durationMilliseconds: 1_000, title: "Opening"),
            MediaChapter(startMilliseconds: 1_000, durationMilliseconds: 4_000, title: "Closing")
        ]
        let catalogChapters = MediaTags.markers(probes: [probe], supplied: supplied, title: nil)
        check(catalogChapters == [
            supplied[0], MediaChapter(startMilliseconds: 1_000, durationMilliseconds: 1_000, title: "Closing")
        ])
    }

    private static func checkSplitChapterTags(in workspace: URL) throws {
        let metadata = workspace.appending(path: "Chapter.ffmetadata")
        let tags = ["album": "Book", "title": "Book", "track": "7/8"]
        let cases: [(String?, String)] = [
            ("The Opening", "Chapter 1 - The Opening"),
            ("Chapter 2: A Later Chapter", "Chapter 2: A Later Chapter"),
            (nil, "Chapter 1"),
        ]
        for (sourceTitle, expectedTitle) in cases {
            let output = ConversionOutput(chapterNumber: 1, chapterTitle: sourceTitle)
            try MediaTags.file(metadata, tags: tags, chapters: [], output: output, outputCount: 2)
            let contents = try String(contentsOf: metadata, encoding: .utf8)
            check(contents == ";FFMETADATA1\nalbum=Book\ntitle=\(expectedTitle)\ntrack=1/2\n")
        }
        let output = ConversionOutput(chapterNumber: 1, chapterTitle: "The Opening")
        try MediaTags.file(metadata, tags: [:], chapters: [], output: output, outputCount: 2)
        check(try String(contentsOf: metadata, encoding: .utf8) == ";FFMETADATA1\n")
        try MediaTags.file(metadata, tags: [:], chapters: [], output: output, outputCount: 2, editedBookFormat: .m4b)
        check(try String(contentsOf: metadata, encoding: .utf8) == ";FFMETADATA1\ncom.apple.iTunes:DOWNAUDIBLE_EDITED=1\n")
    }

    private static func checkBookEditing(in workspace: URL) throws {
        let data = Data(#"{"streams":[{"index":0,"codec_type":"audio","duration":"2.000"}],"chapters":[],"format":{}}"#.utf8)
        let probe = try JSONDecoder().decode(AudioProbe.self, from: data)
        let chapters = [
            MediaChapter(startMilliseconds: 250, durationMilliseconds: 500, title: "First"),
            MediaChapter(startMilliseconds: 900, durationMilliseconds: 1_600, title: "Middle"),
            MediaChapter(startMilliseconds: 2_700, durationMilliseconds: 800, title: "Last")
        ]
        let layout = try BookEditingLayout(probes: [probe, probe], chapters: chapters)
        check(layout.sourceCount == 2)
        check(layout.sections.map(\.sourceIndex) == [0, 0, 0, 0, 1, 1, 1, 1])
        check(layout.sections.map(\.title) == [
            "Opening audio", "First", "Audio between chapters", "Middle",
            "Middle", "Audio between chapters", "Last", "Closing audio"
        ])
        check(layout.sections.map(\.range) == [
            0..<250, 250..<750, 750..<900, 900..<2_000, 0..<500, 500..<700, 700..<1_500, 1_500..<2_000
        ])
        let partPreview = BookEditSection.partPreview(layout.sections.filter { $0.sourceIndex == 1 })
        check(partPreview?.title == "Part 2" && partPreview?.range == 0..<2_000)
        check(partPreview?.previewRange(at: .start) == 0..<2_000 && partPreview?.previewRange(at: .end) == 0..<2_000)
        check(layout.sections[1].previewRange(at: .start) == 250..<750)
        check(layout.sections[1].previewRange(at: .end) == 250..<750)

        let longProbe = try JSONDecoder().decode(AudioProbe.self, from: Data(
            #"{"streams":[{"index":0,"codec_type":"audio","duration":"26.000"}],"chapters":[],"format":{}}"#.utf8
        ))
        let longLayout = try BookEditingLayout(probes: [longProbe], chapters: [
            MediaChapter(startMilliseconds: 2_000, durationMilliseconds: 22_000, title: "Long chapter")
        ])
        check(longLayout.sections[1].previewRange(at: .start) == 2_000..<12_000)
        check(longLayout.sections[1].previewRange(at: .end) == 14_000..<24_000)
        let longPart = BookEditSection.partPreview(longLayout.sections)
        check(longPart?.previewRange(at: .start) == 0..<10_000 && longPart?.previewRange(at: .end) == 16_000..<26_000)

        let original = BookEdit(layout: layout, excludedSections: [])
        let all = try BookEditSelection(edit: original, layout: layout)
        check(all.segments.map(\.range) == [0..<2_000, 0..<2_000] && all.chapters == chapters)

        let edited = BookEdit(layout: layout, excludedSections: [0, 3, 4, 7])
        let retained = try BookEditSelection(edit: edited, layout: layout)
        check(retained.segments.map(\.sourceIndex) == [0, 1])
        check(retained.segments.map(\.range) == [250..<900, 500..<1_500])
        check(retained.durationMilliseconds == 1_650)
        check(retained.chapters == [
            MediaChapter(startMilliseconds: 0, durationMilliseconds: 500, title: "First"),
            MediaChapter(startMilliseconds: 850, durationMilliseconds: 800, title: "Last")
        ])
        let empty = BookEdit(layout: layout, excludedSections: Set(layout.sections.map(\.id)))
        do {
            _ = try BookEditSelection(edit: empty, layout: layout)
            fatalError("An edited book needs at least one included section")
        } catch BookEditError.emptySelection {}
        let changed = try BookEditingLayout(probes: [probe, probe], chapters: [])
        do {
            _ = try BookEditSelection(edit: edited, layout: changed)
            fatalError("An edit should apply only to the layout used to make it")
        } catch BookEditError.sourceChanged {}

        let sources = try (0..<layout.sourceCount).map { index in
            let source = workspace.appending(path: "Edit source \(index).aax")
            try Data("Audio fixture".utf8).write(to: source)
            guard let revision = FileRevision(source) else { fatalError("Source has no file revision") }
            return BookEditSource(audio: StoredAudio(url: source, asin: nil), revision: revision)
        }
        let title = ArchiveTitle(title: "Edited fixture", author: "Fixture author", asin: nil)
        let work = TransferWork.editedBook(BookEditWork(
            origin: .local(title), sources: sources, audibleChapters: chapters, edit: edited
        ))
        let saved = try JSONDecoder().decode(TransferWork.self, from: JSONEncoder().encode(work))
        guard case .editedBook(let restored) = saved else { fatalError("Edited queue item changed on reload") }
        check(saved.title == title.title && !saved.isDownload && saved.acceptsEnteredActivation)
        check(restored.edit == edited && restored.audibleChapters == chapters)
        check(restored.sources.map(\.audio.url) == sources.map(\.audio.url))
        check(restored.sources.map(\.revision) == sources.map(\.revision))
    }

    private static func checkEditedSourceReplacement(in workspace: URL) async throws {
        let manager = FileManager.default
        let directory = workspace.appending(path: "Replaced edit source", directoryHint: .isDirectory)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        let probe = #"""
            #!/bin/sh
            printf '%s\n' '{"streams":[{"index":0,"codec_type":"audio","codec_name":"aac","duration":"6"}],"chapters":[],"format":{}}'
            """#
        let encode = #"""
            #!/bin/sh
            set -eu
            input=''
            while [ "$#" -gt 1 ]; do
                if [ "$1" = -i ]; then
                    input=$2
                    shift
                fi
                shift
            done
            output=$1
            printf 'encoded audio fixture' > "$output"
            case "$output" in
                */section-0.flac)
                    printf 'replacement source' > "$input.replacement"
                    mv "$input.replacement" "$input"
                    ;;
                */section-1.flac) ;;
                *.m4b) touch "${output%/*}/../rendered" ;;
                *) exit 1 ;;
            esac
            """#
        for (name, script) in [("ffprobe", probe), ("ffmpeg", encode)] {
            let tool = directory.appending(path: name)
            try script.write(to: tool, atomically: true, encoding: .utf8)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        }

        let source = directory.appending(path: "Original.m4a")
        try Data("first source".utf8).write(to: source)
        guard let revision = FileRevision(source) else { fatalError("Source has no file revision") }
        let input = MediaInput(url: source, expectedRevision: revision)
        let media = MediaTools(toolDirectory: directory)
        let metadata = MediaMetadata(chapters: [
            MediaChapter(startMilliseconds: 0, durationMilliseconds: 2_000, title: "Opening"),
            MediaChapter(startMilliseconds: 2_000, durationMilliseconds: 2_000, title: "Omit"),
            MediaChapter(startMilliseconds: 4_000, durationMilliseconds: 2_000, title: "Closing")
        ])
        let layout = try await media.bookEditingLayout([input], metadata: metadata)
        let edit = BookEdit(layout: layout, excludedSections: [layout.sections[1].id])
        let outputDirectory = directory.appending(path: "Output", directoryHint: .isDirectory)
        let destination = outputDirectory.appending(path: "Edited.m4b")
        do {
            _ = try await media.convert([input], preferences: .init(), metadata: metadata, bookEdit: edit) { _ in [destination] }
            fatalError("An edit with a replaced source should not publish a result")
        } catch BookEditError.sourceChanged {}
        check(try Data(contentsOf: source) == Data("replacement source".utf8))
        check(manager.fileExists(atPath: directory.appending(path: "rendered").path))
        check(try manager.contentsOfDirectory(atPath: outputDirectory.path).isEmpty)
    }

    private static func checkActivationRefresh(in workspace: URL) async throws {
        let manager = FileManager.default
        let tools = workspace.appending(path: "ActivationTools", directoryHint: .isDirectory)
        try manager.createDirectory(at: tools, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: tools.appending(path: "ffmpeg"), withDestinationURL: URL(filePath: "/usr/bin/true"))
        let probe = tools.appending(path: "ffprobe")
        let validCode = "11223344"
        let script = #"""
            #!/bin/sh
            while [ "$#" -gt 0 ]; do
                case "$1" in
                    -/activation_bytes) bytes=$(cat "$2"); shift ;;
                    -i) source=$2; shift ;;
                esac
                shift
            done
            if [ "${source##*/}" = Damaged.aax ]; then exit 1; fi
            if [ "$bytes" != \#(validCode) ]; then
                echo '[aax] mismatch in checksums' >&2
                exit 1
            fi
            printf '%s\n' '{"streams":[{"index":0,"codec_type":"audio","codec_name":"aac","duration":"2"}],"chapters":[],"format":{}}'
            """#
        try script.write(to: probe, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: probe.path)

        let media = MediaTools(toolDirectory: tools)
        let wrongCode = "55667788"
        let aax = workspace.appending(path: "Book.aax")
        let stale = MediaInput(url: aax, credentials: MediaCredentials(activationBytes: wrongCode))
        let second = MediaInput(url: workspace.appending(path: "Part Two.aax"), credentials: stale.credentials)
        let missing = MediaInput(url: aax)
        let valid = MediaInput(url: aax, credentials: MediaCredentials(activationBytes: validCode))
        let damaged = MediaInput(url: workspace.appending(path: "Damaged.aax"), credentials: valid.credentials)
        let mp3 = MediaInput(url: workspace.appending(path: "Book.mp3"))
        for source in [stale, second, damaged, mp3] {
            try Data().write(to: source.url)
        }

        func expect(
            _ outcome: ActivationCheckOutcome, from inputs: [MediaInput],
            refresh: Result<String, ActivationCheckOutcome>?, requests: Int, line: UInt = #line
        ) async {
            let fixture = refresh.map(ActivationRefreshFixture.init)
            let callback: (@Sendable () async throws -> String)?
            if let fixture {
                callback = { try await fixture.refresh() }
            } else {
                callback = nil
            }
            do {
                _ = try await media.convert(inputs, preferences: .init(), refreshActivation: callback) { _ in
                    // Stop after all source files are ready, before rendering audio.
                    throw ActivationCheckOutcome.sourcesPrepared
                }
                fatalError("Conversion should stop before rendering audio")
            } catch let error as MediaError {
                check(.mediaError(error) == outcome, line: line)
            } catch {
                check(error as? ActivationCheckOutcome == outcome, line: line)
            }
            check(await fixture?.requests ?? 0 == requests, line: line)
        }

        await expect(.sourcesPrepared, from: [stale, second], refresh: .success(validCode), requests: 1)
        await expect(.sourcesPrepared, from: [missing], refresh: .success(validCode), requests: 1)
        await expect(.sourcesPrepared, from: [valid], refresh: .success(validCode), requests: 0)
        await expect(.mediaError(.activationRequired), from: [stale], refresh: .success(wrongCode), requests: 1)
        await expect(.mediaError(.activationRequired), from: [stale], refresh: nil, requests: 0)
        await expect(.mediaError(.activationRequired), from: [mp3], refresh: .success(validCode), requests: 0)
        await expect(.mediaError(.unreadableAudio), from: [damaged], refresh: .success(validCode), requests: 0)
        await expect(.refreshFailed, from: [stale], refresh: .failure(.refreshFailed), requests: 1)
    }

    private enum ActivationCheckOutcome: Error, Equatable {
        case sourcesPrepared
        case mediaError(MediaError)
        case refreshFailed
    }

    private actor ActivationRefreshFixture {
        let result: Result<String, ActivationCheckOutcome>
        private(set) var requests = 0

        init(_ result: Result<String, ActivationCheckOutcome>) {
            self.result = result
        }

        func refresh() throws -> String {
            requests += 1
            return try result.get()
        }
    }

    private actor TransferFeedbackFixture {
        private var progress = TransferFeedbackProgress(isDownload: true)

        func record(_ milestone: ArchiveWorker.FeedbackMilestone) {
            progress.record(milestone)
        }

        func outcomes(for status: Transfer.Status) -> [TransferFeedbackEvent] {
            progress.outcomes(for: status)
        }
    }

    private static func checkBookEditorSourceTiming(in workspace: URL) async throws {
        let manager = FileManager.default
        let tools = workspace.appending(path: "Book Editor Timing Tools", directoryHint: .isDirectory)
        try manager.createDirectory(at: tools, withIntermediateDirectories: false)
        let helper = tools.appending(path: "audible-helper")
        let helperScript = #"""
            #!/bin/sh
            set -eu
            request=$(cat)
            field() { printf '%s' "$request" | /usr/bin/plutil -extract "$1" raw -o - -; }
            case "$(field command)" in
                importAuthFile)
                    printf '%s\n' '{"result":{"session":"fixture","marketplace":"uk"}}' ;;
                chapters)
                    printf '%s' '{"result":[' \
                        '{"startMilliseconds":0,"durationMilliseconds":250,"title":"Catalogue Opening"},' \
                        '{"startMilliseconds":250,"durationMilliseconds":750,"title":"Catalogue Preface"},' \
                        '{"startMilliseconds":1000,"durationMilliseconds":1000,"title":"Catalogue Chapter"}'
                    printf '%s\n' ']}' ;;
                chapterRepair)
                    printf '%s' '{"result":{"asin":"B000000008","runtimeMilliseconds":1975,' \
                      '"chapters":[{"startMilliseconds":0,"durationMilliseconds":1975,"title":"Rebuilt Chapter"}],' \
                      '"separatedChapters":[{"startMilliseconds":0,"durationMilliseconds":250,"title":"Audible Intro"},' \
                      '{"startMilliseconds":250,"durationMilliseconds":1500,"title":"Rebuilt Chapter"},' \
                      '{"startMilliseconds":1750,"durationMilliseconds":225,"title":"Audible Outro"}]}}'
                    printf '\n' ;;
                download)
                    printf 'Original audio fixture' > "$(field directory)/Book.mp3"
                    printf '%s\n' '{"result":{"parts":[{"file":"Book.mp3","asin":"B000000008","credentials":{}}]}}' ;;
                *) exit 1 ;;
            esac
            """#
        let probeScript = #"""
            #!/bin/sh
            for input do :; done
            case "$input:$(cat "$input")" in
                *.mp3:Converted*)
                    printf '%s\n' '{"streams":[{"index":0,"codec_type":"audio","codec_name":"mp3","duration":"1","sample_rate":"44100","channels":1}],"chapters":[],"format":{}}'
                    exit 0 ;;
            esac
            cat <<'PROBE'
            {"streams":[{"index":0,"codec_type":"audio","codec_name":"aac","duration":"2","sample_rate":"44100","channels":1}],
             "chapters":[{"start_time":"0","end_time":"0.5","tags":{"title":"Opening"}},
                         {"start_time":"0.5","end_time":"2","tags":{"title":"Chapter"}}],"format":{}}
            PROBE
            """#
        let encoderScript = #"""
            #!/bin/sh
            for output do :; done
            printf 'Converted audio fixture' > "$output"
            """#
        for (url, script) in [(helper, helperScript), (tools.appending(path: "ffprobe"), probeScript),
                              (tools.appending(path: "ffmpeg"), encoderScript)] {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        let client = AudibleClient(profileID: UUID(), helperURL: helper)
        _ = try await client.importAuthFile(tools.appending(path: "fixture.json"), password: nil)
        defer { try? client.signOut() }
        let defaults = UserDefaults.standard
        let originalIndex = defaults.object(forKey: "ArchiveIndex")
        defer { defaults.set(originalIndex, forKey: "ArchiveIndex") }

        let archive = ArchiveWorker(media: MediaTools(toolDirectory: tools))
        let book = try matchingBook("Book Editor Timing", asin: "B000000008")
        let origin = BookEditOrigin.library(book)
        let account = "Book editor timing fixture"
        let root = workspace.appending(path: "Book Editor Timing Archive", directoryHint: .isDirectory)
        let layout = ArchiveLayout(root: root, template: ArchiveLayout.defaultTemplate)
        let matched = workspace.appending(path: "Matched book.m4a")
        try Data("Matched audio fixture".utf8).write(to: matched)
        let source = StoredAudio(url: matched, asin: nil)

        func checkSourceTiming(_ prepared: PreparedBookEdit?) {
            check(prepared?.audibleChapters == [])
            check(prepared?.layout.sections.map(\.title) == ["Opening", "Chapter"])
            check(prepared?.layout.sections.map(\.range) == [0..<500, 500..<2_000])
        }

        let matchedEdit = try await archive.prepareBookEdit(
            origin, localAudio: [source], account: account, audible: client, layout: layout, activationBytes: nil
        )
        checkSourceTiming(matchedEdit)

        var options = DownloadOptions()
        options.convert = true
        options.keepOriginal = false
        let converted = try await archive.download(
            book, account: account, audible: client, matches: [matched], layout: layout, options: options,
            existingFiles: .reuse, progress: { _, _ in }
        )
        var multiple = ConversionPreferences()
        multiple.addOutput()
        let both = try await archive.download(
            book, account: account, audible: client, matches: [matched], layout: layout, options: options,
            existingFiles: .reuse, conversion: multiple, progress: { _, _ in }
        )
        check(both.groups.count == 2 && both.groups[0] == converted.converted)
        check(both.groups[1].count == 3 && both.groups[1].allSatisfy { $0.pathExtension == "mp3" })
        let shelf = await archive.shelfBook(book, account: account, layout: layout,
                                            output: multiple.outputs[1], includePDF: false)
        check(shelf?.audio == both.groups[1])
        try FileManager.default.removeItem(at: both.groups[1][0])
        check(await archive.shelfBook(book, account: account, layout: layout,
                                      output: multiple.outputs[1], includePDF: false) == nil)
        let savedEdit = try await archive.prepareBookEdit(
            origin, localAudio: [], account: account, audible: client, layout: layout, activationBytes: nil
        )
        check(savedEdit?.sources.map(\.audio.url) == converted.converted)
        checkSourceTiming(savedEdit)

        let downloaded = try await archive.download(
            book, account: account, audible: client, matches: [], layout: layout, options: DownloadOptions(),
            existingFiles: .reuse, progress: { _, _ in }
        )
        let originalEdit = try await archive.prepareBookEdit(
            origin, localAudio: [], account: account, audible: client, layout: layout, activationBytes: nil
        )
        check(originalEdit?.sources.map(\.audio.url) == downloaded.original)
        check(originalEdit?.audibleChapters.count == 3)
        check(originalEdit?.layout.sections.map(\.range) == [0..<250, 250..<1_000, 1_000..<2_000])

        guard let matchedEdit else { throw ArchiveError.noAudio }
        let repair = try await client.chapterRepair(asin: book.asin, file: nil)
        let repaired = try await archive.repairBookEdit(
            matchedEdit, origin: origin, audible: client, activationBytes: nil,
            selection: repair.selection(separatingAnnouncements: true)
        )
        check(repaired.layout.sections.map(\.title) == ["Audible Intro", "Rebuilt Chapter", "Audible Outro"])
        check(repaired.layout.sections.map(\.range) == [0..<250, 250..<1_750, 1_750..<2_000])
        let work = BookEditWork(
            origin: origin, sources: repaired.sources, audibleChapters: [],
            edit: BookEdit(layout: repaired.layout, excludedSections: [], chapterRepair: repaired.chapterRepair)
        )
        let output = try await archive.convertEditedBook(
            work, audible: client, layout: layout, activationBytes: nil, conversion: ConversionPreferences(),
            requestID: UUID(), feedback: { _ in }, progress: { _, _ in }
        )
        check(output.url.lastPathComponent.hasSuffix(" - Chapters Repaired.m4b"))
        check(try String(contentsOf: matched, encoding: .utf8) == "Matched audio fixture")
    }

    private static func checkDownloadAfterActivationFailure(in workspace: URL) async throws {
        let manager = FileManager.default
        let tools = workspace.appending(path: "FallbackTools", directoryHint: .isDirectory)
        try manager.createDirectory(at: tools, withIntermediateDirectories: false)
        let helper = tools.appending(path: "audible-helper")
        let helperScript = #"""
            #!/bin/sh
            set -eu
            request=$(cat)
            field() { printf '%s' "$request" | /usr/bin/plutil -extract "$1" raw -o - -; }
            log="$(dirname "$0")/requests"
            case "$(field command)" in
                importAuthFile)
                    printf '%s\n' '{"result":{"session":"fixture","marketplace":"uk"}}' ;;
                activation)
                    [ "$(field session)" = fixture ]
                    printf 'activation %s\n' "$(field refreshActivation)" >> "$log"
                    if [ -f "$(dirname "$0")/use-aax" ]; then
                        printf '%s\n' '{"result":{"activationBytes":"12345678","session":"fixture"}}'
                    else
                        printf '%s\n' '{"error":"activation"}'
                    fi ;;
                download)
                    [ "$(field session)" = fixture ]
                    format=$(field options.format)
                    printf 'download %s\n' "$format" >> "$log"
                    case "$format" in
                        auto) file=Book.aax ;;
                        aaxcOnly)
                            if [ -f "$(dirname "$0")/fail-aaxc" ]; then
                                printf '%s\n' '{"error":"aaxcUnavailable"}'
                                exit 0
                            fi
                            file=Book.mp3 ;;
                        *) exit 1 ;;
                    esac
                    printf '%s' "$file" > "$(field directory)/$file"
                    printf '{"result":{"parts":[{"file":"%s","asin":"B000000001","credentials":{}}]}}\n' "$file" ;;
                *) exit 1 ;;
            esac
            """#
        let mediaScript = #"""
            #!/bin/sh
            set -eu
            if [ "${0##*/}" = ffprobe ]; then
                for file do :; done
                case "$(cat "$file")" in
                    Book.aax) codec=aac ;;
                    Book.mp3) codec=mp3 ;;
                    converted) codec=aac ;;
                    converted-mp3) codec=mp3 ;;
                    *) exit 1 ;;
                esac
                printf '{"streams":[{"index":0,"codec_type":"audio","codec_name":"%s","duration":"2","sample_rate":"44100","channels":1}],"chapters":[],"format":{}}\n' "$codec"
            else
                while [ "$1" != -i ]; do shift; done
                input=$(cat "$2")
                for output do :; done
                case "$input:$output" in
                    Book.mp3:-|converted:-|converted-mp3:-) exit 0 ;;
                    Book.aax:*.mp3) printf '%s' converted-mp3 > "$output" ;;
                    Book.mp3:*) printf '%s' converted > "$output" ;;
                    *) exit 1 ;;
                esac
            fi
            """#
        for (url, script) in [(helper, helperScript), (tools.appending(path: "ffprobe"), mediaScript),
                              (tools.appending(path: "ffmpeg"), mediaScript)] {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }

        let profile = UUID()
        let client = AudibleClient(profileID: profile, helperURL: helper)
        _ = try await client.importAuthFile(tools.appending(path: "fixture.json"), password: nil)
        defer { try? client.signOut() }
        let defaults = UserDefaults.standard
        let originalIndex = defaults.object(forKey: "ArchiveIndex")
        defer { defaults.set(originalIndex, forKey: "ArchiveIndex") }

        let trash = workspace.appending(path: "Archive Test Trash", directoryHint: .isDirectory)
        try manager.createDirectory(at: trash, withIntermediateDirectories: false)
        let archive = ArchiveWorker(media: MediaTools(toolDirectory: tools)) { source in
            try FileManager.default.moveItem(at: source, to: trash.appending(path: source.lastPathComponent))
        }
        let book = try matchingBook("Fallback fixture", asin: "B000000001")
        let root = workspace.appending(path: "Fallback Archive", directoryHint: .isDirectory)
        let layout = ArchiveLayout(root: root, template: ArchiveLayout.defaultTemplate)
        var options = DownloadOptions()
        options.convert = true
        var conversion = ConversionPreferences()
        conversion.embedArtwork = false
        conversion.embedChapters = false
        let fallbackFeedback = TransferFeedbackFixture()
        let receipt = try await archive.download(
            book, account: profile.uuidString, audible: client, matches: [], layout: layout, options: options,
            existingFiles: .reuse, conversion: conversion, feedback: { await fallbackFeedback.record($0) }, progress: { _, _ in }
        )
        let completedEvents = await fallbackFeedback.outcomes(for: .done(receipt.url, note: nil))
        check(completedEvents == [.downloadCompleted, .conversionCompleted])
        let requests = try String(contentsOf: tools.appending(path: "requests"), encoding: .utf8)
        check(requests.split(separator: "\n") == ["download auto", "activation false", "activation true", "download aaxcOnly"])
        check(receipt.original.count == 1 && receipt.original[0].pathExtension == "aax")
        check(try Data(contentsOf: receipt.original[0]) == Data("Book.aax".utf8))
        check(receipt.converted == [receipt.url] && receipt.url.pathExtension == "m4b")
        check(try Data(contentsOf: receipt.url) == Data("converted".utf8))
        check(!IncompleteDownloads.containsAudio(for: book.id, account: profile.uuidString, root: root))

        let fallbackFailure = TransferFeedbackFixture()
        let failureFlag = tools.appending(path: "fail-aaxc")
        let failedBook = try matchingBook("Unavailable fallback fixture", asin: "B000000007")
        try Data().write(to: failureFlag)
        do {
            _ = try await archive.download(
                failedBook, account: profile.uuidString, audible: client, matches: [], layout: layout, options: options,
                existingFiles: .saveNewCopy, conversion: conversion,
                feedback: { await fallbackFailure.record($0) }, progress: { _, _ in }
            )
            fatalError("The fallback download should fail")
        } catch AudibleError.aaxcUnavailable {
            let events = await fallbackFailure.outcomes(for: .failed("Fixture failure"))
            check(events == [.downloadFailed])
        }
        try manager.removeItem(at: failureFlag)

        try Data().write(to: tools.appending(path: "use-aax"))
        options.keepOriginal = false
        conversion.format = .mp3
        conversion.moveAAXToTrash = true
        let cleaned = try await archive.download(
            book, account: profile.uuidString, audible: client, matches: [], layout: layout, options: options,
            existingFiles: .reuse, conversion: conversion, progress: { _, _ in }
        )
        check(cleaned.removedAAX == Set(receipt.original))
        let following = await archive.inventory(for: [book.id], account: profile.uuidString, layout: layout)
        check(following[book.id]?.originals.isEmpty == true)
        check(following[book.id]?.missingFiles.isEmpty == true)
        check(following[book.id]?.files.contains(cleaned.url) == true)

        let other = try matchingBook("Matched fixture", asin: "B000000002")
        let matched = workspace.appending(path: "Matched.aax")
        try Data("Book.aax".utf8).write(to: matched)
        let matchedReceipt = try await archive.download(
            other, account: profile.uuidString, audible: client, matches: [matched], layout: layout, options: options,
            existingFiles: .reuse, conversion: conversion, progress: { _, _ in }
        )
        check(matchedReceipt.removedAAX.isEmpty && manager.fileExists(atPath: matched.path))

        let missing = try matchingBook("Missing audio fixture", asin: "B000000003")
        let incomplete = try matchingBook("Incomplete audio fixture", asin: "B000000004")
        let partial = try IncompleteDownloads.audioFolder(
            for: incomplete.id, account: profile.uuidString, root: root, restart: false
        )
        try Data("partial audio".utf8).write(to: partial.appending(path: "Book.aax.partial"))
        try manager.removeItem(at: receipt.url)
        let damage = Data(repeating: 0, count: try Data(contentsOf: cleaned.url).count)
        try damage.write(to: cleaned.url, options: .atomic)
        let verification = try await archive.verifyArchive(
            books: [book, other, missing, incomplete], account: profile.uuidString, layout: layout,
            matches: [other.id: [matched]], progress: { _, _ in }
        )
        let issues = Dictionary(uniqueKeysWithValues: verification.map { ($0.id, $0) })
        check(issues[book.id]?.kind == .unreadable && issues[book.id]?.files.contains(cleaned.url) == true)
        check(issues[other.id] == nil)
        check(issues[missing.id]?.kind == .missing && issues[incomplete.id]?.kind == .incomplete)
        check(try Data(contentsOf: cleaned.url) == damage)

        let repaired = try await archive.download(
            book, account: profile.uuidString, audible: client, matches: [], layout: layout, options: options,
            existingFiles: .reuse, conversion: conversion, repairAudio: true, progress: { _, _ in }
        )
        check(repaired.url != cleaned.url && repaired.addedConverted == [repaired.url] && repaired.removedAAX.isEmpty)
        check(try Data(contentsOf: cleaned.url) == damage)
        let verifiedRepair = try await archive.verifyArchive(
            books: [book], account: profile.uuidString, layout: layout, matches: [:], progress: { _, _ in }
        )
        check(verifiedRepair.isEmpty)
        let repairedInventory = await archive.inventory(for: [book.id], account: profile.uuidString, layout: layout)
        check(repairedInventory[book.id]?.missingFiles.isEmpty == true)
    }

    private static func checkAudibleHelperExit(in workspace: URL) async throws {
        let helper = workspace.appending(path: "exit-before-reading")
        try "#!/bin/sh\nexit 1\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

        let client = AudibleClient(helperURL: helper)
        // A request larger than the pipe buffer forces the write to observe the helper's exit.
        let config = workspace.appending(path: String(repeating: "x", count: 1024 * 1024))
        do {
            _ = try await client.cliProfiles(config: config)
            fatalError("An early Audible helper exit should fail the request.")
        } catch AudibleError.service {}
    }

    private static func checkCredentialSignIn(in workspace: URL) async throws {
        let helper = workspace.appending(path: "credential-sign-in-helper")
        let script = #"""
        #!/bin/bash
        [[ $# == 0 ]] || exit 1
        IFS= read -r -t 10 request || exit 1
        [[ $request == *'"command":"credentialSignIn"'* &&
           $request == *'"username":"tester@example.test"'* &&
           $request == *'"password":"synthetic-password"'* ]] || exit 1
        printf '%s\n' '{"signInChallenge":{"kind":"otp"}}'
        IFS= read -r -t 10 answer || exit 1
        [[ $answer == '{"answer":"123456"}' ]] || exit 1
        printf '%s\n' '{"signInChallenge":{"kind":"approval"}}'
        IFS= read -r -t 10 answer || exit 1
        [[ $answer == '{"answer":""}' ]] || exit 1
        printf '%s\n' '{"result":{"session":"synthetic-session"}}'
        """#
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)

        let client = AudibleClient(profileID: UUID(), helperURL: helper)
        defer { try? client.signOut() }
        try await client.signInWithCredentials(
            marketplace: .unitedKingdom, legacyUsername: false, username: "tester@example.test",
            password: "synthetic-password"
        ) { challenge in
            switch challenge.kind {
            case .otp: return "123456"
            case .approval: return ""
            default: throw AudibleError.service
            }
        }
        check(try client.hasSession())
        try client.signOut()

        do {
            try await client.signInWithCredentials(
                marketplace: .unitedKingdom, legacyUsername: false, username: "tester@example.test",
                password: "synthetic-password"
            ) { challenge in
                check(challenge.kind == .otp)
                throw CancellationError()
            }
            fatalError("Cancelling a verification prompt should cancel sign-in.")
        } catch is CancellationError {}
        check(try !client.hasSession())
    }

    private static func checkAndroidSignIn(in workspace: URL) async throws {
        let helper = workspace.appending(path: "android-sign-in-helper")
        let script = #"""
        #!/bin/sh
        IFS= read -r request || exit 1
        field() { printf '%s' "$request" | /usr/bin/plutil -extract "$1" raw -o - -; }
        case "$(field command)" in
            importAuthFile)
                echo '{"result":{"session":"standard-fixture","marketplace":"uk"}}' ;;
            beginSignIn)
                [ "$(field deviceProfile)" = android ] && [ "$(field marketplace)" = uk ] || exit 1
                echo '{"result":{"url":"https://example.test/sign-in","serial":"fixture","verifier":"proof","registrationContext":"opaque"}}' ;;
            completeSignIn)
                [ "$(field deviceProfile)" = android ] && [ "$(field marketplace)" = uk ] &&
                [ "$(field registrationContext)" = opaque ] && [ "$(field previousSession)" = standard-fixture ] || exit 1
                case "$(field redirect)" in
                    */different) echo '{"error":"accountMismatch"}' ;;
                    */same) echo '{"result":{"session":"android-fixture"}}' ;;
                    *) exit 1 ;;
                esac ;;
            activation)
                case "$(field session)" in
                    standard-fixture) echo '{"result":{"session":"standard-fixture","activationBytes":"12345678"}}' ;;
                    android-fixture) echo '{"result":{"session":"android-fixture","activationBytes":"87654321"}}' ;;
                    *) exit 1 ;;
                esac ;;
            provisionWidevine)
                [ "$(field session)" = standard-fixture ] || exit 1
                echo '{"result":{"cdm":"Zml4dHVyZQ=="}}' ;;
            *) exit 1 ;;
        esac
        """#
        try script.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let original = AudibleClient(profileID: UUID(), helperURL: helper)
        let separate = original.scoped(to: UUID())
        defer {
            try? original.signOut()
            try? separate.signOut()
        }
        _ = try await original.importAuthFile(workspace.appending(path: "fixture.json"), password: nil)
        try await original.provisionWidevine()
        let first = try await original.beginSignIn(marketplace: .unitedKingdom, deviceProfile: .android)
        do {
            try await original.completeSignIn(first, redirectURL: URL(string: "https://example.test/different")!, matching: original)
            fatalError("A different Audible account should not replace the previous sign-in.")
        } catch AudibleError.accountMismatch {}
        let afterMismatch = try await original.activationBytes()
        check(afterMismatch == "12345678")

        let same = URL(string: "https://example.test/same")!
        let second = try await separate.beginSignIn(marketplace: .unitedKingdom, deviceProfile: .android)
        try await separate.completeSignIn(second, redirectURL: same, matching: original)
        let separateActivation = try await separate.activationBytes()
        let originalActivation = try await original.activationBytes()
        check(separateActivation == "87654321" && originalActivation == "12345678")
        try await separate.provisionWidevine()

        let third = try await original.beginSignIn(marketplace: .unitedKingdom, deviceProfile: .android)
        try await original.completeSignIn(third, redirectURL: same, matching: original)
        let replacementActivation = try await original.activationBytes()
        check(replacementActivation == "87654321")
        try await original.provisionWidevine()
    }

    private static func checkListeningExports(in workspace: URL) async throws {
        let month = AudibleListeningMonth(month: "2026-10", durationMilliseconds: 183_605_123)
        check(month.year == 2026 && month.monthNumber == 10)
        for format in LibraryExportFormat.allCases {
            let output = workspace.appending(path: "listening-stats." + format.rawValue)
            try await AudibleListeningMonth.export([month], as: format, to: output)
            let bytes = try Data(contentsOf: output)
            switch format {
            case .json:
                let data = try JSONDecoder().decode([String: [String: Int64]].self, from: bytes)
                check(data[month.month] == ["hours": 51, "minutes": 0, "seconds": 5, "durationMilliseconds": 183_605_123])
            case .csv, .tsv:
                let text = String(decoding: bytes, as: UTF8.self)
                check(text.contains("Duration (Milliseconds)") && text.contains("183605123") && text.contains(month.month))
            case .xlsx:
                check(bytes.starts(with: [0x50, 0x4b, 0x03, 0x04]))
                check(bytes.range(of: Data("<v>183605123</v>".utf8)) != nil)
            }
        }
    }

    private static func checkReadingExports(in workspace: URL) async throws {
        let original = Data(#"{"asin":"B000000001","title":"A Café, After Dark","authors":["Ada Moss"],"narrators":[],"isbn":"978-0-306-40615-7","dateAdded":"2025-03-09T18:00:00Z","isFinished":true,"hasPDF":false,"isDownloadable":true}"#.utf8)
        let book = try JSONDecoder().decode(AudibleBook.self, from: original)
        let started = try JSONDecoder().decode(AudibleBook.self, from: Data(#"{"asin":"B000000002","title":"Author's Notes","authors":[],"narrators":[],"isbn":"978-0-306-40615-8","percentComplete":32,"hasPDF":false,"isDownloadable":true}"#.utf8))
        let unresolved = try matchingBook("Unmatched copy", asin: "INVALID")
        let export = GoodreadsExport([book, started, book, unresolved])
        check(export.entries.map(\.status) == ["Ready", "Ready", "Duplicate edition", "No valid ISBN or ASIN"] && export.readyCount == 2)
        let goodreads = workspace.appending(path: "Goodreads.csv")
        try await export.write(to: goodreads)
        let csv = try String(contentsOf: goodreads, encoding: .utf8)
        check(csv == "Title,Author,ISBN,ASIN,Exclusive Shelf,Date Added,Date Read\r\n"
            + "\"A Café, After Dark\",Ada Moss,9780306406157,,read,2025/03/09,\r\n"
            + "Author's Notes,,,B000000002,currently-reading,,\r\n")

        let note = AudibleAnnotation(kind: .note, positionMilliseconds: 183_605_123,
                                     text: "=A1\n<café> and \"a quote\"")
        let bookmark = AudibleAnnotation(kind: .bookmark, positionMilliseconds: nil, text: "")
        check(note.timestamp == "51:00:05" && note.matches("CAFÉ") && !bookmark.matches("CAFÉ"))
        let notes = workspace.appending(path: "annotations.csv")
        try await AudibleAnnotation.export([note, bookmark], book: book, as: .csv, to: notes)
        let text = try String(contentsOf: notes, encoding: .utf8)
        check(text == "Type,Position,Text\r\nNote,51:00:05,\"'=A1\n<café> and \"\"a quote\"\"\"\r\nBookmark,,\r\n")
        let markdown = workspace.appending(path: "annotations.md")
        try await AudibleAnnotation.export([note, bookmark], book: book, as: .markdown, to: markdown)
        let contents = try String(contentsOf: markdown, encoding: .utf8)
        check(contents.contains("## Note · 51:00:05\n\n    =A1\n    <café> and \"a quote\""))
        check(contents.contains("## Bookmark · Unknown position"))
    }

    private static func checkLibraryBrowsing() throws {
        let previous = Data(#"{"id":"1D25B1E2-F9AC-4D68-9043-E5468118B94A","name":"First","marketplace":"uk","usesLegacySession":false}"#.utf8)
        var first = try JSONDecoder().decode(SavedAudibleAccount.self, from: previous)
        check(first.librarySort == nil)
        first.librarySort = LibrarySort(field: .purchaseDate, direction: .descending)
        let second = SavedAudibleAccount(id: UUID(), name: "Second", marketplace: .unitedKingdom)
        let accounts = try JSONEncoder().encode([first, second])
        let saved = try JSONDecoder().decode([SavedAudibleAccount].self, from: accounts)
        check(saved[0].librarySort == LibrarySort(field: .purchaseDate, direction: .descending))
        check(saved[1].librarySort == nil)

        let futurePreference = Data(#"{"id":"1D25B1E2-F9AC-4D68-9043-E5468118B94A","name":"First","marketplace":"uk","usesLegacySession":false,"librarySort":{"field":"futureField","direction":"descending"}}"#.utf8)
        let futureAccount = try JSONDecoder().decode(SavedAudibleAccount.self, from: futurePreference)
        check(futureAccount.librarySort == LibrarySort(field: .title, direction: .descending))

        let cafe = try matchingBook("Café Window", asin: "B000000001", authors: ["Ada Moss"])
        let river = try matchingBook("Across the River", asin: "B000000002", authors: ["Ada Moss", "Moss James"])
        let forest = try matchingBook("The Forest", asin: "B000000003", authors: ["Alba Lee"])
        let authors = LibraryFilterSuggestions(field: .author, books: [cafe, river])
        check(authors.matching("moss") == ["Moss James", "Ada Moss"])
        check(authors.matching("moss ada") == ["Ada Moss"])
        check(authors.matching("alba").isEmpty)
        check(LibraryFilterSuggestions(field: .author, books: [forest]).matching("alba") == ["Alba Lee"])
        let titles = LibraryFilterSuggestions(field: .title, books: [cafe, river])
        check(titles.matching("CAFE WINDOW") == ["Café Window"])
        check(titles.matching("Café Window").isEmpty)
        check(titles.matching(" ").isEmpty)

        let bookList = [cafe, river, forest]
        var filters = LibraryFilters()
        filters[.title] = "river"
        filters[.author] = "Ada"
        filters.status = .downloaded
        let status: (AudibleBook) -> LibraryDownloadStatus = { $0.id == river.id ? .notDownloaded : .downloaded }
        check(filters.rows(in: bookList, search: "", statusFor: status).isEmpty)
        let matching = filters.rows(in: bookList, search: " cAFE ", excluding: .title, statusFor: status)
        check(matching.map(\.id) == [cafe.id])
        check(LibraryFilterSuggestions(field: .title, books: matching.map(\.book)).matching("win") == [cafe.title])
        check(filters.rows(in: bookList, search: "forest", excluding: .title, statusFor: status).isEmpty)
        check(filters.rows(in: bookList, search: "river", excluding: .title, statusFor: status).isEmpty)
    }

    private static func checkLibraryTitlePreferences() throws {
        check(LibraryTitlePreferences.Rule.hidden.enableLabel(for: 1) == "Hide Book")
        check(LibraryTitlePreferences.Rule.hidden.enableLabel(for: 3) == "Hide 3 Books")
        check(LibraryTitlePreferences.Rule.ignored.enableLabel(for: 1) == "Ignore Downloads")
        check(LibraryTitlePreferences.Rule.ignored.enableLabel(for: 3) == "Ignore 3 Books")
        check(LibraryTitlePreferences.Rule.hidden.undoLabel(for: 1) == "Unhide")
        check(LibraryTitlePreferences.Rule.hidden.undoLabel(for: 3) == "Unhide 3 Books")
        let original = UUID()
        let other = UUID()
        let book = try matchingBook("The Second Catalogue", asin: "B000000042", authors: ["Demo Author"])
        let title = LibraryTitlePreferences.Title(book)
        var preferences = LibraryTitlePreferences()
        preferences.set(.hidden, for: [title], account: original, enabled: true)
        preferences.set(.ignored, for: [title], account: original, enabled: true)
        preferences.markNew([book, book], account: original)
        preferences.markNew([book], account: other)
        preferences.suppressConfirmation(for: .hidden)
        let data = try JSONEncoder().encode(preferences)
        var restored = try JSONDecoder().decode(LibraryTitlePreferences.self, from: data)
        check(restored.contains(book.id, rule: .hidden, account: original))
        check(restored.contains(book.id, rule: .ignored, account: original))
        check(!restored.contains(book.id, rule: .hidden, account: other))
        check(!restored.contains(book.id, rule: .ignored, account: other))
        let ignoredOnly = try matchingBook("An Ignored Title", asin: "B000000043", authors: ["Demo Author"])
        let hiddenOnly = try matchingBook("A Hidden Title", asin: "B000000044", authors: ["Demo Author"])
        restored.set(.ignored, for: [.init(ignoredOnly)], account: original, enabled: true)
        restored.set(.hidden, for: [.init(hiddenOnly)], account: original, enabled: true)
        let books = [book, ignoredOnly, hiddenOnly]
        var filters = LibraryFilters()
        func rows() -> [LibraryRow] {
            filters.rows(in: books, search: "", statusFor: { _ in .downloaded }, hasTitleRule: { rule, book in
                restored.contains(book.id, rule: rule, account: original)
            })
        }
        check(rows().map(\.id) == [ignoredOnly.id])
        check(rows().first?.statusLabel == "Ignored")
        check(rows().first?.spokenStatus.contains("Downloaded") == true)
        filters.visibility = .hidden
        check(rows().map(\.id) == [book.id, hiddenOnly.id])
        filters.visibility = .ignored
        check(rows().map(\.id) == [book.id, ignoredOnly.id])
        check(restored.pendingTitles(for: original) == [title])
        check(restored.pendingTitles(for: other) == [title])
        check(!restored.requiresConfirmation(for: .hidden) && restored.requiresConfirmation(for: .ignored))
        restored.set(.hidden, for: [title], account: original, enabled: false)
        check(!restored.contains(book.id, rule: .hidden, account: original))
        check(restored.contains(book.id, rule: .ignored, account: original))
        restored.clearPending([book.id], account: original)
        check(restored.pendingTitles(for: original).isEmpty)
        check(restored.pendingTitles(for: other) == [title])
        restored.removeAccount(original)
        check(!restored.contains(book.id, rule: .ignored, account: original))
        restored.resetConfirmations()
        check(restored.requiresConfirmation(for: .hidden) && restored.requiresConfirmation(for: .ignored))
    }

    private static func checkLibraryAudioCategories() {
        for status in [LibraryDownloadStatus.partial, .missing, .notDownloaded] {
            check(LibraryAudioCategory(status: status, isDownloadable: true) == .toDownload)
            check(LibraryAudioCategory(status: status, isDownloadable: false) == .unavailable)
        }
        for isDownloadable in [true, false] {
            check(LibraryAudioCategory(status: .downloaded, isDownloadable: isDownloadable) == .downloaded)
            check(LibraryAudioCategory(status: .matched, isDownloadable: isDownloadable) == .matched)
        }
        check(LibraryAudioCategory(status: .unavailable, isDownloadable: false) == .unavailable)
    }

    private static func checkLibraryCatalog(in workspace: URL) async throws {
        let account = UUID()
        let other = UUID()
        let plus = try JSONDecoder().decode(AudibleBook.self, from: Data(
            #"{"asin":"B000000001","title":"Plus Book","authors":[],"narrators":[],"hasPDF":false,"isDownloadable":true,"isAudiblePlus":true,"isIndefinite":false,"percentComplete":47}"#.utf8
        ))
        let retained = try JSONDecoder().decode(AudibleBook.self, from: Data(
            #"{"asin":"B000000002","title":"Owned Book","authors":[],"narrators":[],"hasPDF":true,"isDownloadable":true,"isAudiblePlus":false,"isIndefinite":true,"isFinished":true}"#.utf8
        ))
        var organization = LibraryOrganization()
        organization.changeTags(["To Listen", "to listen", " "], for: [plus.asin], account: account, adding: true)
        var filters = LibraryFilters()
        filters.access = .plus
        filters.listening = .started
        filters.tag = "To Listen"
        let view = SavedLibraryView(name: "Next", search: "Book", sort: LibrarySort(field: .author), filters: filters)
        organization.save(view, for: account)
        let restored = try JSONDecoder().decode(LibraryOrganization.self, from: JSONEncoder().encode(organization))
        check(restored.tags(for: account) == ["To Listen"] && restored.savedViews(for: other).isEmpty)
        let views = restored.savedViews(for: account)
        check(views.first?.filters == filters && views.first?.search == "Book" && views.first?.sort.field == .author)
        let filtered = filters.rows(in: [plus, retained], search: "Book", statusFor: { _ in .notDownloaded },
                                    tagsFor: { restored.tags(for: $0.asin, account: account) })
        check(filtered.map(\.id) == [plus.id] && LibraryFilters.Access.status(for: retained) == .owned)
        organization.changeTags(["TO LISTEN"], for: [plus.asin], account: account, adding: false)
        check(organization.tags(for: account).isEmpty)

        let query = LibraryCatalog.Query(AudibleAPIOptions())
        let old = LibraryCatalog(books: [plus], query: query, previous: nil)
        let refreshed = Date(timeIntervalSince1970: 100)
        let updated = LibraryCatalog(books: [retained], query: query, previous: old, refreshed: refreshed)
        let store = LibraryCatalogStore(file: workspace.appending(path: "LibraryCatalog.json"))
        try await store.save([account: updated])
        let cached = try await store.load()
        check(cached[account]?.changes?.added == [retained] && cached[account]?.changes?.removed == [plus])
        check(cached[account]?.refreshed == refreshed && cached[other] == nil)
        var modified = updated
        modified.books.append(plus)
        try await store.save([account: modified, other: old])
        var edited = modified
        edited.books[1].title = "Edited title"
        try await store.save([account: edited])
        let reopened = try await store.load()
        check(reopened[account]?.books == edited.books && reopened[other] == nil)
        try FileManager.default.removeItem(at: workspace.appending(path: "LibraryCatalog.sqlite"))
        try await store.save([account: edited])
        let recreated = try await store.load()
        check(recreated[account]?.books == edited.books)
        check(AudibleRetryDelay(error: AudibleError.rateLimited, now: refreshed)?.until.timeIntervalSince(refreshed) == 900)
        check(AudibleRetryDelay(error: AudibleError.licenseThrottled, now: refreshed)?.until.timeIntervalSince(refreshed) == 3_600)
        check(AudibleRetryDelay(error: AudibleError.licenseEntitlement, now: refreshed) == nil)
    }

    private static func checkCompanionPDFOnly(in workspace: URL) async throws {
        let suite = "org.downaudible.library-pdf-check.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let helper = workspace.appending(path: "pdf-fixture")
        try Data(#"""
        #!/usr/bin/python3
        import json, pathlib, sys
        request = json.loads(sys.stdin.readline())
        if request['command'] == 'beginSignIn':
            result = {'url': 'https://example.com/sign-in', 'serial': 'fixture', 'verifier': 'fixture'}
        elif request['command'] == 'completeSignIn':
            result = {'session': '{}'}
        else:
            assert request['command'] == 'extras' and request['pdf'] and not request['cover']
            if request['asin'] == 'B000000009':
                result = {'pdf': None, 'covers': [], 'failed': {'PDF': 'rateLimited'}}
            else:
                pathlib.Path(request['directory'], 'fixture.pdf').write_bytes(b'%PDF-1.4\nfixture')
                result = {'pdf': 'fixture.pdf', 'covers': [], 'failed': {}}
        print(json.dumps({'result': result}))
        """#.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        let client = AudibleClient(helperURL: helper).scoped(to: UUID())
        defer { try? client.signOut() }
        let signIn = try await client.beginSignIn(marketplace: .unitedKingdom)
        try await client.completeSignIn(signIn, redirectURL: URL(string: "https://example.com/finish")!)
        let book = try JSONDecoder().decode(AudibleBook.self, from: Data(
            #"{"asin":"B000000001","title":"PDF Book","authors":[],"narrators":[],"hasPDF":true,"isDownloadable":true}"#.utf8
        ))
        let throttled = try JSONDecoder().decode(AudibleBook.self, from: Data(
            #"{"asin":"B000000009","title":"Later","authors":[],"narrators":[],"hasPDF":true,"isDownloadable":true}"#.utf8
        ))
        let archive = ArchiveWorker(media: MediaTools(toolDirectory: nil), defaultsSuite: suite)
        let layout = ArchiveLayout(root: workspace.appending(path: "PDF Archive"), template: ArchiveLayout.defaultTemplate)
        let existing = workspace.appending(path: "PDF Book.mp3")
        let audio = Data("Previously saved audiobook".utf8)
        try audio.write(to: existing)
        let saved = try await archive.download(book, account: "pdf", audible: client, matches: [existing], layout: layout,
                                               options: DownloadOptions(), existingFiles: .saveNewCopy, progress: { _, _ in })
        var options = DownloadOptions()
        options.downloadAudio = false
        options.downloadPDF = true
        _ = try await archive.download(book, account: "pdf", audible: client, matches: [], layout: layout,
                                       options: options, existingFiles: .reuse, progress: { _, _ in })
        let inventory = await archive.inventory(for: [book.asin], account: "pdf", layout: layout)
        check(inventory[book.asin]?.hasPDF == true && inventory[book.asin]?.files == [saved.url])
        check(try Data(contentsOf: saved.url) == audio)
        do {
            _ = try await archive.download(throttled, account: "pdf", audible: client, matches: [], layout: layout,
                                           options: options, existingFiles: .reuse, progress: { _, _ in })
            fatalError("Expected a typed companion PDF limit")
        } catch AudibleError.rateLimited {}
    }

    private static func checkBundleIdentifierMigration() {
        let oldBundle = "DownAudible.ArchiveChecks.\(UUID()).old"
        let newBundle = "DownAudible.ArchiveChecks.\(UUID()).new"
        let defaults = UserDefaults.standard
        defer {
            defaults.removePersistentDomain(forName: oldBundle)
            defaults.removePersistentDomain(forName: newBundle)
        }

        let accounts = Data("saved accounts fixture".utf8)
        defaults.setPersistentDomain(["Accounts": accounts, "HasFinishedOnboarding": true], forName: oldBundle)
        defaults.setPersistentDomain(["HasFinishedOnboarding": false], forName: newBundle)

        DownAudibleIdentity.migratePreferences(for: "OtherBundle", from: oldBundle, to: newBundle)
        check(defaults.persistentDomain(forName: newBundle)?["Accounts"] == nil)
        DownAudibleIdentity.migratePreferences(for: newBundle, from: oldBundle, to: newBundle)
        let migrated = defaults.persistentDomain(forName: newBundle) ?? [:]
        check(migrated["Accounts"] as? Data == accounts && migrated["HasFinishedOnboarding"] as? Bool == false)
        check(defaults.persistentDomain(forName: oldBundle)?["Accounts"] as? Data == accounts)

        var afterRemoval = migrated
        afterRemoval.removeValue(forKey: "Accounts")
        defaults.setPersistentDomain(afterRemoval, forName: newBundle)
        DownAudibleIdentity.migratePreferences(for: newBundle, from: oldBundle, to: newBundle)
        check(defaults.persistentDomain(forName: newBundle)?["Accounts"] == nil)

        check(DownAudibleIdentity.audibleKeychainService(for: "com.tbmw.downaudible") == "uk.co.ashleycox.DownAudible.audible")
        check(DownAudibleIdentity.audibleKeychainService(for: oldBundle) == oldBundle + ".audible")
        check(DownAudibleIdentity.audibleKeychainService(for: nil) == "DownAudible.audible")
    }

    private static func checkOutputNaming(root: URL) throws {
        let title = ArchiveTitle(title: "My Great Book", author: "Me", asin: "B000000001")
        let previous = ArchiveLayout(root: root, template: ArchiveLayout.defaultTemplate, filenameStyle: .asinUnicode)
        check(previous.filenameStem(for: title, format: "aax") == "B000000001 - My Great Book")
        check(previous.filenameStem(for: title, format: "aax", partNumber: 2) == "B000000001 - My Great Book - Part 2")
        check(previous.filenameStem(for: title, format: "m4b", chapterNumber: 1, chapterTitle: "Opening")
              == "My Great Book - 01 - Opening")
        check(previous.originalAAXFilename("AudibleTitle.AAX") == nil)
        let punctuation = ArchiveTitle(title: #"Who? "Me" <I>|*"#, author: "CON", asin: nil)
        let directory = try previous.directory(for: punctuation, format: "mp3")
        check(directory.path.hasSuffix("/mp3/_CON/Who- -Me- -I---"))
        let filename = try previous.candidateName(base: punctuation.title, title: punctuation, suffix: "",
                                                  extensionPart: ".mp3", original: nil, number: 0)
        check(try PortableArchive.file("mp3/_CON/Who- -Me- -I---/" + filename, in: root).lastPathComponent == filename)
        check(ArchiveLayout.filename("com¹.txt", maxBytes: 8) == "_com¹.t")
        check(ArchiveLayout.filename("LPT9 more", maxBytes: 5) == "_LPT9")
        let reserved = ArchiveLayout(root: root, template: "{author}/{title}")
        let reservedTitle = ArchiveTitle(title: "Story", author: "DownAudible Library", asin: nil)
        check(try reserved.directory(for: reservedTitle, format: "mp3").path.hasSuffix("/_DownAudible Library/Story"))

        let savedNaming = Data(#"{"filenameTemplate":"{title}","chapterFilenameTemplate":"{chapter}","whitespace":"underscores","letterCase":"uppercase","transliterate":true}"#.utf8)
        let migratedNaming = try JSONDecoder().decode(OutputNaming.self, from: savedNaming)
        check(!migratedNaming.keepOriginalAAXFilename && migratedNaming.filenameTemplate == "{title}")
        check(migratedNaming.whitespace == .underscores && migratedNaming.letterCase == .uppercase)

        let named = ArchiveTitle(
            title: "Écho du Monde", author: "Zoë  Bell", asin: "B000000002",
            metadata: ["seriesNumber": "2", "year": "2025"]
        )
        var options = OutputNaming()
        options.filenameTemplate = "{seriesNumber} {title} {partNumber}"
        options.chapterFilenameTemplate = "{chapterNumber} - {chapter} - {format}"
        options.whitespace = .underscores
        options.letterCase = .uppercase
        options.transliterate = true
        var custom = ArchiveLayout(
            root: root, template: "{format}/{author}/{year}/part {partNumber}/{chapterNumber} {chapter}", naming: options
        )
        let path = try custom.directory(
            for: named, format: "mp3", chapterNumber: 4, chapterTitle: "First/Chapter", partNumber: 3
        )
        check(path.path.hasSuffix("/MP3/ZOE_BELL/2025/PART_03/04_FIRST-CHAPTER"))
        check(custom.filenameStem(for: named, format: "aax", partNumber: 3) == "2_ECHO_DU_MONDE_03")
        let chapter = custom.filenameStem(
            for: named, format: "mp3", chapterNumber: 4, chapterTitle: "First/Chapter"
        )
        check(ArchiveLayout.filename(chapter) == "04_-_FIRST-CHAPTER_-_MP3")
        custom.naming.keepOriginalAAXFilename = true
        check(custom.originalAAXFilename("Écho du Monde.AAX") == "Écho du Monde.AAX")
        for invalid in ["../Book.aax", "folder\\Book.aax", ".Book.aax", " \n.aax", "Book.mp3", "Why?.aax", "AUX.aax"] {
            check(custom.originalAAXFilename(invalid) == nil)
        }
        check(custom.originalAAXFilename(String(repeating: "é", count: 120) + ".aax") == nil)
        check(custom.filenameStem(for: named, format: "aax", partNumber: 3) == "2_ECHO_DU_MONDE_03")
        check(try JSONDecoder().decode(ArchiveLayout.self, from: JSONEncoder().encode(custom)) == custom)
        custom.naming.chapterFilenameTemplate = "{chapter}/{chapterNumber}"
        check(!custom.isValid)
        custom.naming.chapterFilenameTemplate = "{unrecognised}"
        check(!custom.isValid)
    }

    private static func checkIncompleteStaging(in workspace: URL) throws {
        let manager = FileManager.default
        let root = workspace.appending(path: "Resume")
        let outside = workspace.appending(path: "Other")
        let asin = "B000000001"
        let first = "account/one"
        let second = "account/two"
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let userFile = root.appending(path: "Keep.m4b")
        let sentinel = outside.appending(path: "Keep.aax.partial")
        let bytes = Data("preserve".utf8)
        try bytes.write(to: userFile)
        try bytes.write(to: sentinel)

        let firstJob = IncompleteDownloads.folder(for: asin, account: first, root: root)
        let secondJob = IncompleteDownloads.folder(for: asin, account: second, root: root)
        let recreated = IncompleteDownloads.folder(for: asin, account: first, root: root.standardizedFileURL)
        check(firstJob == recreated && firstJob != secondJob)
        check(firstJob.deletingLastPathComponent().lastPathComponent == ".downaudible-incomplete")
        check(firstJob.lastPathComponent.count == 64)
        let audio = try IncompleteDownloads.audioFolder(for: asin, account: first, root: root, restart: false)
        let otherAudio = try IncompleteDownloads.audioFolder(for: asin, account: second, root: root, restart: false)
        let partial = audio.appending(path: "book.aax.partial")
        let otherPartial = otherAudio.appending(path: "book.aax.partial")
        let receipt = firstJob.appending(path: "receipt.json")
        try bytes.write(to: partial)
        try bytes.write(to: otherPartial)
        try bytes.write(to: receipt)
        check(IncompleteDownloads.containsAudio(for: asin, account: first, root: root))
        check(try IncompleteDownloads.audioFolder(for: asin, account: first, root: root, restart: false) == audio)
        check(try Data(contentsOf: partial) == bytes)

        check(try IncompleteDownloads.audioFolder(for: asin, account: first, root: root, restart: true) == audio)
        check(!IncompleteDownloads.containsAudio(for: asin, account: first, root: root))
        check(try Data(contentsOf: receipt) == bytes)
        check(try Data(contentsOf: userFile) == bytes)
        check(try Data(contentsOf: otherPartial) == bytes)
        try manager.createSymbolicLink(at: partial, withDestinationURL: sentinel)
        check(!IncompleteDownloads.containsAudio(in: firstJob))
        try manager.removeItem(at: audio)
        try manager.createSymbolicLink(at: audio, withDestinationURL: outside)
        check(!IncompleteDownloads.containsAudio(in: firstJob))
        do {
            _ = try IncompleteDownloads.audioFolder(for: asin, account: first, root: root, restart: true)
            fatalError("Restart followed an audio staging symlink")
        } catch ArchiveError.unsafeStaging {}
        try IncompleteDownloads.clear(for: asin, account: first, root: root)
        check(try Data(contentsOf: sentinel) == bytes)
        check(try Data(contentsOf: otherPartial) == bytes)

        try manager.createSymbolicLink(at: firstJob, withDestinationURL: outside)
        check(!IncompleteDownloads.containsAudio(in: firstJob))
        do {
            try IncompleteDownloads.clear(for: asin, account: first, root: root)
            fatalError("Clearing followed a job staging symlink")
        } catch ArchiveError.unsafeStaging {}
        let linkedRoot = workspace.appending(path: "Link")
        try manager.createDirectory(at: linkedRoot, withIntermediateDirectories: true)
        let container = IncompleteDownloads.folder(for: asin, account: first, root: linkedRoot)
            .deletingLastPathComponent()
        try manager.createSymbolicLink(at: container, withDestinationURL: outside)
        check(IncompleteDownloads.folders(in: linkedRoot).isEmpty)
        do {
            _ = try IncompleteDownloads.audioFolder(for: asin, account: first, root: linkedRoot, restart: true)
            fatalError("Restart followed a staging container symlink")
        } catch ArchiveError.unsafeStaging {}
        check(try Data(contentsOf: sentinel) == bytes)
    }

    private static func checkReplacingMissingAudio(in workspace: URL, book: AudibleBook) async throws {
        let defaults = UserDefaults.standard
        let originalIndex = defaults.object(forKey: "ArchiveIndex")
        defer { defaults.set(originalIndex, forKey: "ArchiveIndex") }
        let source = workspace.appending(path: "Matched.mp3")
        let layout = ArchiveLayout(root: workspace.appending(path: "Restored"), template: ArchiveLayout.defaultTemplate)
        let archive = ArchiveWorker(media: MediaTools(toolDirectory: nil))
        let account = "archive-check"
        try Data("First source".utf8).write(to: source)
        let initial = try await archive.download(
            book, account: account, audible: AudibleClient(), matches: [source], layout: layout,
            options: DownloadOptions(), existingFiles: .saveNewCopy, progress: { _, _ in }
        )
        try FileManager.default.removeItem(at: initial.url)
        let missing = await archive.inventory(for: [book.id], account: account, layout: layout)
        check(missing[book.id]?.missingFiles == [initial.url])

        let replacement = Data("A longer replacement source".utf8)
        try replacement.write(to: source)
        let restored = try await archive.download(
            book, account: account, audible: AudibleClient(), matches: [source], layout: layout,
            options: DownloadOptions(), existingFiles: .saveNewCopy, progress: { _, _ in }
        )
        check(restored.url == initial.url)
        check(try Data(contentsOf: restored.url) == replacement)
        let current = await archive.inventory(for: [book.id], account: account, layout: layout)
        check(current[book.id]?.files == [restored.url])
        check(current[book.id]?.missingFiles.isEmpty == true)
    }

    private static func checkMultilineExport(in workspace: URL) async throws {
        let book = try JSONDecoder().decode(AudibleBook.self, from: Data(
            #"{"asin":"B000000002","title":"Multiline","description":"Line one\r\nLine two","authors":[],"narrators":[],"hasPDF":false,"isDownloadable":true}"#.utf8
        ))
        for format in [LibraryExportFormat.csv, .tsv] {
            let path = workspace.appending(path: "Multiline.\(format.rawValue)")
            try await format.write([book], to: path)
            let contents = try String(contentsOf: path, encoding: .utf8)
            check(contents.contains("\"Line one\r\nLine two\""))
        }
    }

    private static func checkQueuedPreorder(in saved: TransferBatch) throws {
        guard let account = saved.account, case .library(let original, let matches) = saved.work[0] else {
            fatalError("Missing queued library book")
        }
        var preorder = original
        preorder.isDownloadable = false
        preorder.downloadUnavailableReason = .unpublished
        var batch = saved
        batch.work[0] = .library(preorder, matches: matches)

        func catalog(_ book: AudibleBook) -> LibraryCatalog {
            LibraryCatalog(books: [book], query: .init(batch.apiOptions), previous: nil)
        }
        func resolved(_ catalogs: [UUID: LibraryCatalog]) -> AudibleBook {
            guard case .library(let book, let files) = batch.resolvedWork(at: 0, in: catalogs) else {
                fatalError("Queued preorder changed transfer type")
            }
            check(files == matches)
            return book
        }

        let released = try matchingBook("New catalogue title", asin: original.asin)
        let other = try matchingBook(original.title, asin: "B000000002")
        check(resolved([UUID(): catalog(released), account.id: catalog(other)]) == preorder)
        check(resolved([account.id: catalog(released)]) == original)
        var restricted = preorder
        restricted.downloadUnavailableReason = .offlineRestricted
        check(resolved([account.id: catalog(restricted)]) == restricted)
        check(resolved([:]) == preorder)
    }

    private static func checkTransferQueue(
        in workspace: URL, book: AudibleBook, file: LocalAudioFile, layout: ArchiveLayout
    ) async throws {
        let path = workspace.appending(path: "Support/Transfers.json")
        let store = TransferQueueStore(path: path)
        check(try await store.load() == nil)
        let account = SavedAudibleAccount(id: UUID(), name: "Personal library", marketplace: .unitedKingdom)
        var options = DownloadOptions()
        options.convert = true
        options.downloadCover = true
        var conversion = ConversionPreferences()
        conversion.format = .mp3
        conversion.chapterMode = .separate
        let activation = "A1B2C3D4"
        var apiOptions = AudibleAPIOptions()
        check(apiOptions.prefersWholeBookDownloads)
        apiOptions.prefersWholeBookDownloads = false
        var batch = TransferBatch(
            work: [.library(book, matches: [file.url]), .local(file)], account: account,
            apiOptions: apiOptions, layout: layout, options: options, conversion: conversion,
            appleBooks: .off, preferences: TransferPreferences(), jobLimit: 2
        )
        var auto = batch
        auto.automated = true
        var controls = AutomationPreferences()
        check(!controls.permits(auto.work[0], in: auto))
        controls.purchases = true
        controls.plus = true
        check(controls.permits(auto.work[0], in: auto))
        auto.requirements = [book.id: .init(options: options, conversion: conversion, newTitle: false)]
        check(!controls.permits(auto.work[0], in: auto))
        controls.convert = true
        controls.purchases = false
        check(controls.permits(auto.work[0], in: auto))
        controls.convert = false
        check(controls.permits(batch.work[0], in: batch))
        batch.activation = activation
        let partialRoot = workspace.appending(path: "Queued")
        let partial = IncompleteDownloads.folder(for: book.id, account: account.id.uuidString, root: partialRoot)
        let audioFolder = try IncompleteDownloads.audioFolder(
            for: book.id, account: account.id.uuidString, root: partialRoot, restart: false
        )
        let partialFile = audioFolder.appending(path: "book.aax.partial")
        try Data("partial".utf8).write(to: partialFile)
        let downloading = Transfer(
            title: book.title, status: .active("Downloading audio", 0.25),
            partialFolder: partial, restartPending: true, booksImportPending: true
        )
        let failed = Transfer(title: file.title, status: .failed("Fixture failed"))
        let snapshot = TransferQueueSnapshot(batch: batch, transfers: [downloading, failed])
        let empty = TransferQueueSnapshot(batch: nil, transfers: [])

        try await store.save(snapshot, revision: 4)
        try await store.save(empty, revision: 2)
        try await store.save(empty, revision: 4)
        let raw = try Data(contentsOf: path)
        let json = String(decoding: raw, as: UTF8.self)
        check(!json.contains(activation))
        for key in ["activation", "password", "session", "accessToken", "refreshToken", "adpToken"] {
            check(!json.contains("\"\(key)\""))
        }

        let reopened = TransferQueueStore(path: path)
        guard let saved = try await reopened.load(), let savedBatch = saved.batch else {
            fatalError("Transfer queue did not reopen")
        }
        check(savedBatch.account == account && savedBatch.activation == nil)
        try checkQueuedPreorder(in: savedBatch)
        check(!savedBatch.apiOptions.prefersWholeBookDownloads)
        check(savedBatch.layout == layout && savedBatch.options.downloadCover && savedBatch.options.makesConversion)
        check(savedBatch.conversion == conversion && savedBatch.jobLimit == 2)
        check(saved.transfers.map(\.id) == [downloading.id, failed.id])
        check(saved.transfers[0].partialFolder == partial && !saved.transfers[0].canRestart)
        check(saved.transfers[0].restartPending == true && saved.transfers[1].restartPending == nil)
        check(saved.transfers[0].booksImportPending == true && saved.transfers[1].booksImportPending == nil)
        check(saved.transfers[1].canRetry && saved.transfers[1].isFinished)
        var interrupted = saved.transfers[0]
        interrupted.status = .interrupted
        check(interrupted.canRestart)

        var retryBatch = savedBatch
        retryBatch.layout = layout.moved(to: partialRoot)
        retryBatch.work.append(.library(book, matches: []))
        let other = Transfer(title: book.title, status: .failed("Interrupted"))
        var items = [interrupted, failed, other]
        let destination = workspace.appending(path: "Redirected")
        let target = try IncompleteDownloads.audioFolder(
            for: book.id, account: account.id.uuidString, root: destination, restart: false
        ).appending(path: "book.aax.partial")
        try Data("target".utf8).write(to: target)
        check(retryBatch.downloadGroups(items, indices: [0, 1]) == [partialRoot: [0]])
        retryBatch.prepareRetry(&items, indices: [0, 1], redirect: [0], to: destination, restart: true)
        check(items[0].partialFolder == nil && items[0].restartPending == false)
        check(items[1].downloadDestination == nil && items[2].downloadDestination == nil)
        check(retryBatch.layout(for: items[0]).moved(to: layout.root) == layout)
        check(retryBatch.layout(for: items[2]).root == partialRoot)
        let retrySnapshot = TransferQueueSnapshot(batch: retryBatch, transfers: items)
        let decoded = try JSONDecoder().decode(TransferQueueSnapshot.self, from: JSONEncoder().encode(retrySnapshot))
        check(retryBatch.downloadGroups(decoded.transfers, indices: [0, 1, 2]) == [destination: [0], partialRoot: [2]])
        _ = try IncompleteDownloads.audioFolder(for: book.id, account: account.id.uuidString,
            root: retryBatch.layout(for: decoded.transfers[0]).root, restart: decoded.transfers[0].restartPending == true)
        check(try Data(contentsOf: target) == Data("target".utf8))
        check(try Data(contentsOf: partialFile) == Data("partial".utf8))
        let moved = workspace.appending(path: "Moved")
        try retryBatch.relocate(from: destination, to: moved, files: [:], transfers: &items)
        check(retryBatch.layout(for: items[0]).root == moved && retryBatch.layout.root == partialRoot)
        retryBatch.prepareRetry(&items, indices: [0], redirect: [], to: destination, restart: true)
        check(items[0].restartPending == true && items[0].downloadDestination == moved)

        try FileManager.default.removeItem(at: partialFile)
        check(!interrupted.canRestart)
        guard case .library(let savedBook, let matches) = savedBatch.work[0],
              case .local(let savedFile) = savedBatch.work[1],
              case .active(let label, let progress) = saved.transfers[0].status else {
            fatalError("Transfer queue items changed on reload")
        }
        check(savedBook == book && matches == [file.url] && savedFile == file)
        check(label == "Downloading audio" && progress == 0.25)

        var legacyJSON = try JSONSerialization.jsonObject(with: raw) as? [String: Any] ?? [:]
        legacyJSON.removeValue(forKey: "history")
        guard var legacyBatch = legacyJSON["batch"] as? [String: Any],
              var legacyAPIOptions = legacyBatch["apiOptions"] as? [String: Any] else {
            fatalError("Transfer queue did not save Audible options")
        }
        check(legacyAPIOptions.removeValue(forKey: "preferWholeBookDownloads") as? Bool == false)
        legacyBatch["apiOptions"] = legacyAPIOptions
        legacyJSON["batch"] = legacyBatch
        let legacySnapshot = try JSONDecoder().decode(
            TransferQueueSnapshot.self, from: JSONSerialization.data(withJSONObject: legacyJSON)
        )
        check(legacySnapshot.history.isEmpty && legacySnapshot.batch?.repairsArchive == nil)
        check(legacySnapshot.batch?.apiOptions.prefersWholeBookDownloads == true)
        check(legacySnapshot.transfers.map(\.id) == [downloading.id, failed.id])

        var repairBatch = batch
        repairBatch.repairsArchive = true
        let history = (0..<(TransferQueueSnapshot.historyLimit + 2)).map { index in
            TransferHistoryBatch(
                date: Date(timeIntervalSinceReferenceDate: Double(100 - index)), batch: repairBatch,
                transfers: [Transfer(title: book.title, status: .done(file.url, note: nil)), Transfer(title: file.title)]
            )
        }
        try await store.save(TransferQueueSnapshot(batch: nil, transfers: [], history: history), revision: 5)
        guard let withHistory = try await reopened.load() else { fatalError("Transfer history did not reopen") }
        check(withHistory.batch == nil && withHistory.transfers.isEmpty)
        check(withHistory.history.map(\.id) == history.prefix(TransferQueueSnapshot.historyLimit).map(\.id))
        check(withHistory.history[0].transfers.map(\.id) == history[0].transfers.map(\.id))
        check(withHistory.history[0].batch.repairsArchive == true && withHistory.history[0].batch.activation == nil)

        try await store.save(empty, revision: 6)
        let replaced = try await reopened.load()
        check(replaced?.batch == nil && replaced?.transfers.isEmpty == true && replaced?.history.isEmpty == true)

        let blockedFolder = workspace.appending(path: "Unavailable Queue Support")
        let blockedStore = TransferQueueStore(path: blockedFolder.appending(path: "Transfers.json"))
        try Data().write(to: blockedFolder)
        do {
            try await blockedStore.save(snapshot, revision: 1)
            fatalError("A failed queue write must be reported")
        } catch {
            check(error.localizedDescription.contains("couldn’t save its download queue"))
        }
        try FileManager.default.removeItem(at: blockedFolder)
        try await blockedStore.save(snapshot, revision: 1)
        check(try await blockedStore.load()?.transfers.map(\.id) == [downloading.id, failed.id])
    }

    @MainActor
    private static func checkArchiveWatcher(in workspace: URL, existsAtStart: Bool) async throws {
        let folder = workspace.appending(path: existsAtStart ? "Watched" : "New/Watched")
        if existsAtStart { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let file = folder.appending(path: "Deleted.m4b")
        let (events, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        guard let watcher = ArchiveWatcher(root: folder, changed: {
            continuation.yield(FileManager.default.fileExists(atPath: file.path))
        }) else {
            throw WatcherError.couldNotStart
        }
        defer {
            continuation.finish()
            withExtendedLifetime(watcher) {}
        }
        if !existsAtStart { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data("audio".utf8).write(to: file)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                var removed = false
                for await exists in events {
                    if removed && !exists { return }
                    if !removed && exists {
                        try FileManager.default.removeItem(at: file)
                        removed = true
                    }
                }
                throw CancellationError()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                throw WatcherError.noRemovalEvent
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private enum WatcherError: Error {
        case couldNotStart, noRemovalEvent
    }

    static func check(_ condition: Bool, line: UInt = #line) {
        precondition(condition, "Verification failed at line \(line)")
    }
}
