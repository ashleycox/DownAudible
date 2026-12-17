import AppKit
import AVFoundation

struct AutomationPreferences: Codable, Sendable {
    var purchases = false
    var plus = false
    var convert = false
    var start = 0
    var end = 0
    var reserve = 2
    var age = 30
    var partials = true
    var duplicates = false
    var spoken = 0

    var enabled: Bool { purchases || convert }

    func pauseReason(at root: URL, hour: Int = Calendar.current.component(.hour, from: .now)) -> String? {
        if !enabled { return "Automatic jobs paused in Settings." }
        if start != end, !(start < end ? (start..<end).contains(hour) : hour >= start || hour < end) {
            return "Waiting for scheduled hours."
        }
        let volume = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
        guard let free = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else {
            return "Waiting for library drive."
        }
        return free < reserve * 1_000_000_000 ? "Waiting for \(reserve) GB of free space." : nil
    }
}

@MainActor final class ProgressSpeaker {
    private let synthesizer = AVSpeechSynthesizer()
    private var last = Date.distantPast

    func announce(_ title: String, phase: String, fraction: Double?, every interval: Int) {
        guard interval > 0, Date.now.timeIntervalSince(last) >= Double(interval), !synthesizer.isSpeaking else { return }
        last = .now
        let percent = fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? ""
        synthesizer.speak(AVSpeechUtterance(string: "\(title). \(phase). \(percent)"))
    }
}

struct ArchiveRow: Identifiable, Decodable, Sendable {
    let asin, title: String
    let original, needOriginal, pdf, hasPDF, needPDF, retired, plus, ignored: Bool
    let removedOn: String?
    let missing, audio: [String]
    let choices: [String: [String]]
    let estimatedBytes: Int
    var id: String { asin }
    var incomplete: Bool { needOriginal || needPDF || !missing.isEmpty }

    static let rules = ["Purchased", "Audible Plus", "No Longer Listed", "Missing original",
                        "Missing PDF", "Missing conversions", "Saved locally"]
    func matches(_ rule: String) -> Bool {
        switch rule {
        case "Purchased": !plus
        case "Audible Plus": plus
        case "No Longer Listed": retired
        case "Missing original": !original
        case "Missing PDF": hasPDF && !pdf
        case "Missing conversions": !missing.isEmpty
        case "Saved locally": !audio.isEmpty
        default: missing.contains(rule)
        }
    }
}

struct ArchiveChange: Identifiable, Codable, Sendable {
    let path: String
    let size: Int
    var destination: String?
    var kind, stamp, keep, targetStamp, checksum: String?
    var safe, chapter: Bool?
    var revision: FileRevision?
    var id: String { (kind ?? "") + "/" + path }
}

struct ArchiveReport: Decodable, Sendable {
    var problem, recovery: String?
    var rows: [ArchiveRow]?
    var items: [ArchiveChange]?
    var totals: [String: Int]?
    var free: Int?
}

struct ArchiveRequest: Encodable, Sendable {
    struct Output: Encodable, Sendable {
        let id, label: String
        let recipe: ConversionPreferences
    }
    let action, root: String
    var profile: LiveLibrary.Profile?
    var outputs: [Output]?
    var keepOriginal, includePDF: Bool?
    var profiles: [LiveLibrary.Profile]?
    var protected: [String]?
    var cache: String?
    var age: Int?
    var duplicates: Bool?
    var changes: [ArchiveChange]?
    var encoder: String?
    var metadata: [String: String]?
}

extension WorkspaceModel {
    func estimate(at date: Date) -> String {
        guard let batch = lastBatch, batch.work.count == transfers.count else { return "" }
        var source = 0, output = 0
        var progress = Double(finishedCount)
        for (work, transfer) in zip(batch.work, transfers) where !transfer.isFinished {
            if case .active(_, let fraction) = transfer.status, let fraction, fraction.isFinite {
                progress += min(max(fraction, 0), 1)
            }
            guard case .library(let book, let matches) = work, let seconds = book.durationSeconds else { continue }
            let requirement = batch.requirements?[book.id]
            let options = requirement?.options ?? batch.options
            guard options.downloadAudio else { continue }
            let size = max(0, min(seconds, 8640000)) * 125
            if matches.isEmpty { source += size * 96 }
            if options.savesOriginal && matches.isEmpty { output += size * 96 }
            if options.convert {
                for profile in (requirement?.conversion ?? batch.conversion).outputs {
                    output += size * (profile.bitrate.rawValue == 0 ? 96 : profile.bitrate.rawValue)
                }
            }
        }
        var parts = [String]()
        if progress >= 0.01, let started = batch.startedAt {
            let seconds = date.timeIntervalSince(started) * (Double(transfers.count) / progress - 1)
            if seconds > 2 { parts.append("About \(Int(seconds / 60))m \(Int(seconds) % 60)s left") }
        }
        if source > 0 { parts.append("~\(Int64(source).formatted(.byteCount(style: .file))) source") }
        if output > 0 { parts.append("~\(Int64(output).formatted(.byteCount(style: .file))) output") }
        return parts.joined(separator: " · ")
    }

    var backgroundStatus: String {
        if isTransferring {
            let active = transfers.contains { if case .active = $0.status { true } else { false } }
            if !active, lastBatch?.automated == true, let reason = automation.pauseReason(at: outputDirectory) { return reason }
            return "Downloads and conversions. \(finishedCount) of \(transfers.count) finished."
        }
        if maintenanceBusy { return "Updating archive…" }
        if isRefreshing { return "Refreshing library…" }
        if readOnlyLibrary { return "Library open read only" }
        return automationSummary
    }

    var canMaintain: Bool {
        canRemoveAccounts && !readOnlyLibrary && !changingLibrary && shelfTask == nil && !isPreparingFiles
    }

    var outputs: [ArchiveRequest.Output] {
        conversionPreferences.outputs.enumerated().map { index, output in
            .init(id: output.outputID, label: conversionPreferences.label(at: index), recipe: output.outputRecipe)
        }
    }

    func inspectArchive(_ request: ArchiveRequest) async throws -> ArchiveReport {
        let report: ArchiveReport = try await audible.archiveService(request)
        if let problem = report.problem { throw LiveLibrary.Failure(problem) }
        return report
    }

    func audit() async throws -> [ArchiveRow] {
        guard let id = activeAccountID else { throw AudibleError.notSignedIn }
        let document = try await snapshot()
        guard var profile = document.profiles.first(where: { $0.id == (profileIDs[id] ?? id) }) else {
            throw BookFilesError.stale
        }
        profile.books = books
        profile.retired = profile.retired?.map { edited($0, for: id) }
        let request = ArchiveRequest(action: "audit", root: outputDirectory.path, profile: profile, outputs: outputs,
                                     keepOriginal: downloadOptions.keepOriginal || !downloadOptions.convert,
                                     includePDF: downloadOptions.downloadPDF)
        let result = try await inspectArchive(request)
        guard id == activeAccountID, libraryID == document.libraryID else { throw BookFilesError.stale }
        return result.rows ?? []
    }

    func startAutomation() {
        automationTask?.cancel()
        automationTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard let self else { return }
                await checkAutomation()
            }
        }
    }

    func checkAutomation() async {
        guard automation.enabled, canMaintain, signedIn, nextAutomation <= .now else { return }
        if let reason = automation.pauseReason(at: outputDirectory) {
            automationSummary = reason
            return
        }
        nextAutomation = Date.now.addingTimeInterval(1800)
        do {
            let settings = conversionPreferences
            let rows = try await audit()
            guard canMaintain, automation.enabled, signedIn, settings == conversionPreferences, libraryAvailable else { return }
            let count = complete(rows, automatic: true)
            automationSummary = count == 0 ? "Automatic backup checked. No jobs needed." : "Queued \(count) automatic jobs."
        } catch { automationSummary = error.localizedDescription }
    }

    @discardableResult func complete(_ rows: [ArchiveRow], automatic: Bool = false) -> Int {
        guard canMaintain, let account = activeAccount, libraryAvailable else { return 0 }
        let pending = titlePreferences.pendingIDs(for: account.id)
        let catalog = Dictionary(books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var work: [TransferWork] = []
        var requirements: [String: TransferBatch.Requirement] = [:]
        for row in rows where !row.retired && !row.ignored && row.incomplete {
            guard let book = catalog[row.id] else { continue }
            let new = automation.purchases && pending.contains(row.id) && (!row.plus || automation.plus)
            let local = row.audio.isEmpty ? availableLocalAudio(for: book) : row.audio.map { outputDirectory.appending(path: $0) }
            if automatic && !new && (!automation.convert || local.isEmpty) { continue }
            let canFetch = signedIn && book.isDownloadable && (!automatic || new)
            let canConvert = !automatic || automation.convert || (new && downloadOptions.convert)
            let missing = conversionPreferences.outputs.filter { row.missing.contains($0.outputID) && canConvert }
            var options = automatic && new ? downloadOptions : DownloadOptions()
            options.keepOriginal = canFetch && row.needOriginal
            options.convert = !missing.isEmpty && (canFetch || !local.isEmpty)
            options.downloadAudio = options.keepOriginal || options.convert
            options.downloadPDF = row.needPDF && canFetch
            guard options.downloadAudio || options.downloadPDF else { continue }
            var conversion = conversionPreferences
            if options.convert {
                conversion.outputs = missing.map { output in
                    var safe = output
                    safe.moveAAXToTrash = false
                    return safe
                }
            }
            requirements[row.id] = .init(options: options, conversion: conversion)
            work.append(.library(book, matches: options.keepOriginal ? [] : local))
        }
        guard !work.isEmpty else { return 0 }
        var preferences = transferPreferences
        preferences.existingFiles = .reuse
        run(TransferBatch(work: work, account: account, apiOptions: apiOptions, layout: layout, options: downloadOptions,
                          conversion: conversionPreferences, appleBooks: .off, preferences: preferences,
                          jobLimit: min(preferences.jobLimit, preferences.conversionJobLimit),
                          requirements: requirements, automated: automatic))
        return isTransferring ? work.count : 0
    }

    func edited(_ book: AudibleBook, for id: UUID) -> AudibleBook {
        let fields = metadataEdits[id]?[book.id] ?? [:]
        var copy = book
        copy.title = fields["title"] ?? book.title
        copy.authors = fields["authors"].map(Self.names) ?? book.authors
        copy.narrators = fields["narrators"].map(Self.names) ?? book.narrators
        copy.series = fields["series"] ?? book.series
        copy.seriesSequence = fields["seriesSequence"] ?? book.seriesSequence
        return copy
    }

    nonisolated static func names(_ text: String) -> [String] {
        text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var archiveBooks: [AudibleBook] {
        guard let id = activeAccountID else { return [] }
        return books + (catalogSnapshots[id]?.retired ?? []).map { edited($0, for: id) }
    }
}
