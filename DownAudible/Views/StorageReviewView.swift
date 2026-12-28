import SwiftUI

struct StorageReviewView: View {
    @Bindable var model: WorkspaceModel
    var organising = false
    @Environment(\.dismiss) private var dismiss
    @State private var items: [ArchiveChange] = []
    @State private var selected = Set<String>()
    @State private var details = ""
    @State private var message = ""
    @State private var busy = true
    @State private var confirm = false

    private var title: String {
        if organising { return model.organiseUndo ? tr("Undo Reorganisation") : tr("Reorganise Library") }
        return tr("Storage and Cleanup")
    }

    private var chosen: [ArchiveChange] { items.filter { selected.contains($0.id) && $0.safe == true } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.bold())
            if busy { ProgressView(tr("Checking files…")) }
            Text(details).textSelection(.enabled)
            List(items) { item in
                Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { enabled in
                    if enabled { selected.insert(item.id) } else { selected.remove(item.id) }
                })) {
                    VStack(alignment: .leading) {
                        Text("\(tr(item.kind ?? "Move")) · \(bytes(item.size)) · \(item.path)")
                        if let target = item.destination { Text(tr("To {0}", target)) }
                        if let keep = item.keep { Text(tr("Keep {0}", keep)) }
                        if item.safe != true { Text(organising ? tr("Destination conflict") : tr("Protected")).foregroundStyle(.secondary) }
                    }
                }
                .disabled(item.safe != true || busy)
            }
            .accessibilityLabel(organising ? tr("Proposed moves") : tr("Cleanup candidates"))
            if !message.isEmpty { Text(message).textSelection(.enabled) }
            HStack {
                Button(tr("Select All Eligible")) { selected = Set(items.filter { $0.safe == true }.map(\.id)) }
                Button(tr("Deselect All")) { selected.removeAll() }
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(organising ? tr("Move Files…") : tr("Review Cleanup…")) { confirm = true }.disabled(chosen.isEmpty)
            }.disabled(busy)
        }
        .padding(20).frame(minWidth: 740, idealWidth: 840, minHeight: 440, idealHeight: 550)
        .interactiveDismissDisabled(busy)
        .task { await scan() }
        .confirmationDialog(organising ? tr("Move the selected files?") : tr("Move the selected files to the Trash?"), isPresented: $confirm) {
            Button(organising ? tr("Move Files") : tr("Move to Trash"), role: .destructive) { Task { await apply() } }
        } message: {
            Text(tr("{0} files, {1}. {2}", chosen.count, bytes(chosen.reduce(0) { $0 + $1.size }),
                    organising ? tr("DownAudible verifies each copy before trashing its source.")
                        : tr("Staged downloads may restart. Tag backups contain the original audio.")))
        }
    }

    private func bytes(_ value: Int) -> String { Int64(value).formatted(.byteCount(style: .file)) }

    private func scan() async {
        busy = true
        defer { busy = false }
        do {
            if organising {
                let plan = try await model.organisationPlan(undo: model.organiseUndo)
                let all = Dictionary(grouping: plan, by: { $0.destination?.lowercased() })
                items = plan.map { item in
                    var copy = item
                    if let target = item.destination {
                        copy.safe = all[target.lowercased()]?.count == 1 &&
                            !FileManager.default.fileExists(atPath: model.outputDirectory.appending(path: target).path)
                    }
                    return copy
                }
                selected = Set(items.filter { $0.safe == true }.map(\.id))
                details = tr("{0} moves, {1} conflicts. Linked files stay in place.", selected.count, items.count - selected.count)
            } else {
                let report = try await model.storageReport()
                let totals = report.totals ?? [:]
                details = tr("{0} used by library files. {1} free.\n", bytes(totals.values.reduce(0, +)), bytes(report.free ?? 0))
                    + totals.keys.sorted().map { "\(tr($0)) \(bytes(totals[$0] ?? 0))" }.joined(separator: "   ")
                items = (report.items ?? []).filter { model.automation.partials || $0.kind != "Partial" }
                if items.isEmpty { details += tr("\nNo cleanup candidates or unmatched audio found.") }
            }
        } catch { message = error.localizedDescription }
    }

    private func apply() async {
        busy = true
        defer { busy = false }
        do {
            if organising { try await model.reorganise(chosen) } else { try await model.cleanup(chosen) }
            dismiss()
        } catch {
            message = error.localizedDescription
            selected.removeAll()
            await scan()
        }
    }
}

struct MetadataView: View {
    let model: WorkspaceModel
    let book: AudibleBook
    @Environment(\.dismiss) private var dismiss
    @State private var values = [String: String]()
    @State private var update = false
    @State private var saving = false
    @State private var message = ""

    var body: some View {
        VStack {
            Form {
                Section(tr("Edit Metadata")) {
                    TextField(tr("Title"), text: field("title"))
                    TextField(tr("Authors"), text: field("authors"))
                    TextField(tr("Narrators"), text: field("narrators"))
                    Text(tr("Separate names with a semicolon.")).foregroundStyle(.secondary)
                    TextField(tr("Series"), text: field("series"))
                    TextField(tr("Series number"), text: field("seriesSequence"))
                    HStack {
                        if let encoded = values["artwork"], let data = Data(base64Encoded: encoded), let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFit().frame(width: 64, height: 64)
                        }
                        Button(tr("Choose Artwork…"), action: chooseArtwork)
                    }
                }
                Toggle(tr("Also update saved conversions and keep the original files for recovery"), isOn: $update)
            }.formStyle(.grouped)
            if !message.isEmpty { Text(message) }
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save")) {
                    saving = true
                    Task {
                        do {
                            try await model.saveMetadata(book, fields: values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }, update: update)
                            dismiss()
                        } catch { message = error.localizedDescription }
                        saving = false
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(values["title", default: ""].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding()
        }
        .frame(width: 560, height: 530).disabled(saving).interactiveDismissDisabled(saving)
        .onAppear {
            values = ["title": book.title, "authors": book.authors.joined(separator: "; "),
                      "narrators": book.narrators.joined(separator: "; "), "series": book.series ?? "",
                      "seriesSequence": book.seriesSequence ?? ""]
            if let account = model.activeAccountID { values["artwork"] = model.metadataEdits[account]?[book.id]?["artwork"] }
        }
    }

    private func field(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func chooseArtwork() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.jpeg, .png]
        guard picker.runModal() == .OK, let url = picker.url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceThumbnailMaxPixelSize: 1200,
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: thumbnail).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        else { return }
        values["artwork"] = data.base64EncodedString()
    }
}
