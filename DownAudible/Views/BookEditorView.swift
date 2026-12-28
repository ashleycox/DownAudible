import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct BookEditorView: View {
    private enum PreviewRow: Equatable {
        case part(Int)
        case section(Int)
    }

    private struct PreviewRequest: Identifiable {
        let id = UUID()
        let row: PreviewRow
        let section: BookEditSection
        let position: BookPreviewPosition
    }

    private struct RepairRequest: Identifiable {
        enum Source {
            case audible
            case file(URL)
            case changeAnnouncements(Bool)
        }

        let id = UUID()
        let source: Source
    }

    let model: WorkspaceModel
    let request: BookEditRequest

    @Environment(\.dismiss) private var dismiss
    @State private var prepared: PreparedBookEdit?
    @State private var excluded: Set<Int> = []
    @State private var isReading = true
    @State private var readError: String?
    @State private var readingAttempt = 0
    @State private var downloadID: UUID?
    @State private var preview: PreviewRequest?
    @State private var previewIsPlaying = false
    @State private var previewError: String?
    @State private var chapterRepair: ChapterRepair?
    @State private var originalLayout: PreparedBookEdit?
    @State private var repairRequest: RepairRequest?
    @State private var repairError: String?
    @State private var choosingChapterFile = false
    @State private var separatesAnnouncements = false

    #if HELP_SCREENSHOTS
    private let helpChapterRepair: ChapterRepair?

    init(model: WorkspaceModel, request: BookEditRequest, excludedSections: Set<Int> = [], chapterRepair: ChapterRepair? = nil) {
        self.model = model
        self.request = request
        _excluded = State(initialValue: excludedSections)
        helpChapterRepair = chapterRepair
    }
    #endif

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Edit Book")).font(.headline)
                Text(request.origin.title).font(.title3)
                Text(tr("DownAudible keeps the original AAX and other source files intact. Your edits apply only to the converted M4B."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if prepared != nil { chapterRepairControls }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)

            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if let repairError {
                    Label(repairError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                if let previewError {
                    Label(previewError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                HStack {
                    if let prepared {
                        let count = prepared.layout.sections.count - excluded.count
                        Text(count == 0 ? tr("Include at least one section.") : tr("{0} of {1} included", count, prepared.layout.sections.count))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(tr("Cancel")) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button(tr("Convert to M4B")) {
                        guard let prepared else { return }
                        preview = nil
                        if model.convertEditedBook(request, prepared: prepared, excludedSections: excluded) { dismiss() }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConvert)
                }
            }
            .padding(16)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 440, idealHeight: 520)
        .task(id: readingAttempt) { await readAudio() }
        .task(id: preview?.id) { await playPreview() }
        .task(id: repairRequest?.id) {
            if let repairRequest { await rebuildChapters(from: repairRequest.source) }
        }
        .fileImporter(isPresented: $choosingChapterFile, allowedContentTypes: [.json]) { result in
            do { beginRepair(.file(try result.get())) }
            catch { repairError = error.localizedDescription }
        }
        .onChange(of: didDownload) { _, done in
            if done { readingAttempt += 1 }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let prepared {
            sectionList(prepared)
                .disabled(repairRequest != nil)
        } else if isReading {
            ProgressView(tr("Reading audio…"))
        } else if let readError {
            ContentUnavailableView {
                Label(tr("Couldn’t Read the Audio"), systemImage: "waveform.badge.exclamationmark")
            } description: {
                Text(readError)
            } actions: {
                Button(tr("Try Again")) { readingAttempt += 1 }
            }
        } else if case .active(let name, let fraction) = downloadStatus {
            if let fraction {
                ProgressView(name, value: fraction)
                    .frame(maxWidth: 280)
            } else {
                ProgressView(name)
            }
        } else if case .waiting = downloadStatus {
            ProgressView(tr("Preparing download…"))
        } else {
            ContentUnavailableView {
                Label(tr("Audio Needed"), systemImage: "waveform")
            } description: {
                Text(downloadMessage)
            } actions: {
                if request.origin.book?.isDownloadable == true {
                    Button(downloadID == nil ? tr("Download Original") : tr("Retry Download")) {
                        downloadID = model.downloadOriginalForBookEdit(request)
                    }
                    .disabled(!model.canStartDownloads || !request.destination.isValid || ignoresDownloads)
                }
            }
        }
    }

    private var downloadStatus: Transfer.Status? {
        model.transfers.first { $0.id == downloadID }?.status
    }

    private var didDownload: Bool {
        if case .done = downloadStatus { return true }
        return false
    }

    private var downloadMessage: String {
        if ignoresDownloads { return tr("Untick Ignore Downloads for this title in the Library to download its audio.") }
        if case .failed(let message) = downloadStatus { return message }
        return if request.origin.book?.isDownloadable == true {
            tr("Download the original audio to preview and edit this book.")
        } else {
            tr("Match this book to an audio file in Library to open it in the editor.")
        }
    }

    private var ignoresDownloads: Bool {
        guard let book = request.origin.book, let account = request.account else { return false }
        return model.hasTitleRule(.ignored, for: book.id, account: account.id)
    }

    private var canConvert: Bool {
        guard let prepared else { return false }
        return repairRequest == nil && !model.isTransferring && request.destination.isValid
            && excluded.count < prepared.layout.sections.count
    }

    private var chapterRepairControls: some View {
        HStack(spacing: 12) {
            Menu(tr("Repair Chapters…")) {
                if request.chapterASIN != nil, request.account?.id == model.activeAccountID, model.signedIn {
                    Button(tr("Get Chapters from Audible")) { beginRepair(.audible) }
                }
                Button(tr("Choose Chapter JSON…")) { choosingChapterFile = true }
                if originalLayout != nil {
                    Divider()
                    Button(tr("Use Existing Chapters"), action: restoreChapters)
                }
            }
            .appHelp(tr("Rebuild chapter markers from Audible metadata for this recording."))

            if chapterRepair?.separatedChapters != nil {
                Toggle(tr("Separate Audible Intro and Outro"), isOn: Binding(
                    get: { separatesAnnouncements },
                    set: { beginRepair(.changeAnnouncements($0)) }
                ))
                .toggleStyle(.checkbox)
            }
            if repairRequest != nil {
                ProgressView(tr("Checking chapter data…")).controlSize(.small)
            } else if chapterRepair != nil {
                Text(tr("Rebuilt Chapters")).foregroundStyle(.secondary)
            }
        }
        .disabled(repairRequest != nil)
        .padding(.top, 4)
    }

    private func beginRepair(_ source: RepairRequest.Source) {
        guard prepared != nil, repairRequest == nil else { return }
        repairError = nil
        preview = nil
        repairRequest = RepairRequest(source: source)
    }

    private func rebuildChapters(from source: RepairRequest.Source) async {
        defer { repairRequest = nil }
        guard let prepared else { return }
        do {
            let data: ChapterRepair
            let separate: Bool
            switch source {
            case .audible:
                data = try await model.chapterRepair(for: request, file: nil)
                separate = false
            case .file(let url):
                data = try await model.chapterRepair(for: request, file: url)
                separate = false
            case .changeAnnouncements(let value):
                guard let chapterRepair else { return }
                data = chapterRepair
                separate = value
            }
            try await applyRepair(data, to: prepared, separate: separate)
        } catch {
            if !Task.isCancelled { repairError = error.localizedDescription }
        }
    }

    private func applyRepair(_ data: ChapterRepair, to base: PreparedBookEdit, separate: Bool) async throws {
        let repaired = try await model.repairBookEdit(
            base, request: request, selection: data.selection(separatingAnnouncements: separate)
        )
        try Task.checkCancellation()
        originalLayout = originalLayout ?? base
        prepared = repaired
        chapterRepair = data
        separatesAnnouncements = separate
        excluded = []
    }

    private func restoreChapters() {
        guard let originalLayout else { return }
        prepared = originalLayout
        self.originalLayout = nil
        chapterRepair = nil
        repairError = nil
        separatesAnnouncements = false
        preview = nil
        excluded = []
    }

    private func sectionList(_ prepared: PreparedBookEdit) -> some View {
        let groups = Dictionary(grouping: prepared.layout.sections, by: \.sourceIndex)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(prepared.sources.indices, id: \.self) { sourceIndex in
                    let sections = groups[sourceIndex, default: []]
                    if prepared.sources.count > 1, sections.count > 1, let part = BookEditSection.partPreview(sections) {
                        partRow(part, sections: sections)
                            .appHelp(prepared.sources[sourceIndex].audio.url.lastPathComponent)
                        ForEach(sections) { sectionRow($0).padding(.leading, 20) }
                    } else {
                        ForEach(sections) { section in
                            let partName = tr("Part {0}", sourceIndex + 1)
                            let label = prepared.sources.count > 1 && section.title != partName
                                ? "\(partName) · \(section.title)" : section.title
                            sectionRow(section, label: label)
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Book sections"))
    }

    private func partRow(_ part: BookEditSection, sections: [BookEditSection]) -> some View {
        let ids = Set(sections.map(\.id))
        let count = ids.subtracting(excluded).count
        return HStack(spacing: 12) {
            Toggle(part.title, isOn: included(ids))
                .toggleStyle(.checkbox)
                .font(.headline)
                .accessibilityLabel(tr("Include {0}", part.title))
                .accessibilityValue(tr("{0} of {1} sections included", count, ids.count))
            if count > 0 && count < ids.count {
                Text(tr("{0} of {1} included", count, ids.count)).foregroundStyle(.secondary)
            }
            Spacer()
            previewButtons(.part(part.sourceIndex), section: part, label: part.title)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private func sectionRow(_ section: BookEditSection, label: String? = nil) -> some View {
        let title = label ?? section.title
        return HStack(spacing: 12) {
            Toggle(title, isOn: included([section.id]))
                .toggleStyle(.checkbox)
                .accessibilityLabel(tr("Include {0}", title))
            Spacer(minLength: 8)
            let duration = Duration.milliseconds(section.durationMilliseconds)
            Text(duration, format: .time(pattern: section.durationMilliseconds >= 3_600_000 ? .hourMinuteSecond : .minuteSecond))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            previewButtons(.section(section.id), section: section, label: title)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func included(_ ids: Set<Int>) -> Binding<Bool> {
        Binding {
            !ids.isSubset(of: excluded)
        } set: { keep in
            if keep {
                excluded.subtract(ids)
            } else {
                excluded.formUnion(ids)
            }
        }
    }

    private func previewButtons(_ row: PreviewRow, section: BookEditSection, label: String) -> some View {
        HStack(spacing: 8) {
            previewButton(row, section: section, label: label, position: .start)
            previewButton(row, section: section, label: label, position: .end)
        }
    }

    private func previewButton(
        _ row: PreviewRow, section: BookEditSection, label: String, position: BookPreviewPosition
    ) -> some View {
        let active = preview?.row == row && preview?.position == position
        let title = position == .start ? tr("Preview Start") : tr("Preview End")
        let target = position == .start ? tr("start of {0}", label) : tr("end of {0}", label)
        let help = position == .start
            ? tr("Play up to ten seconds from the start of this section.")
            : tr("Play up to ten seconds from the end of this section.")
        return Button(active ? tr("Stop Preview") : title, systemImage: active ? "stop.fill" : "play.fill") {
            previewIsPlaying = false
            previewError = nil
            preview = active ? nil : PreviewRequest(row: row, section: section, position: position)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel(active ? tr("Stop preview of the {0}", target) : tr("Preview {0}", target))
        .accessibilityValue(active && !previewIsPlaying ? tr("Preparing audio") : "")
        .appHelp(active ? tr("Stop this preview.") : help)
        .frame(minWidth: 104, alignment: .trailing)
    }

    private func readAudio() async {
        isReading = true
        readError = nil
        defer { isReading = false }
        do {
            let result = try await model.prepareBookEdit(request)
            try Task.checkCancellation()
            prepared = result
            #if HELP_SCREENSHOTS
            if let result, let helpChapterRepair {
                try await applyRepair(helpChapterRepair, to: result, separate: true)
            }
            #endif
        } catch {
            if !Task.isCancelled { readError = error.localizedDescription }
        }
    }

    private func playPreview() async {
        guard let preview, let prepared, prepared.sources.indices.contains(preview.section.sourceIndex) else { return }
        defer {
            if self.preview?.id == preview.id {
                self.preview = nil
                previewIsPlaying = false
            }
        }
        do {
            let directory = try MediaTools.workspace()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appending(path: "Preview.m4a")
            try await model.previewBookSection(
                preview.section, at: preview.position, source: prepared.sources[preview.section.sourceIndex],
                request: request, to: url
            )
            try Task.checkCancellation()
            guard self.preview?.id == preview.id else { return }
            let player = try AVAudioPlayer(contentsOf: url)
            guard player.play() else { throw MediaError.unreadableAudio }
            previewIsPlaying = true
            defer { player.stop() }
            try await Task.sleep(for: .seconds(player.duration))
        } catch {
            if !Task.isCancelled, self.preview?.id == preview.id { previewError = error.localizedDescription }
        }
    }
}
