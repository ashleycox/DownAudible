import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GoodreadsExportView: View {
    let export: GoodreadsExport
    @Environment(\.dismiss) private var dismiss
    @State private var issue: String?
    @State private var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Export to Goodreads")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(tr("Review the titles, then save a CSV to import in Goodreads."))
                .foregroundStyle(.secondary)
            Table(export.entries) {
                TableColumn(tr("Title")) { Text($0.book.title) }.width(min: 140, ideal: 200)
                TableColumn(tr("Edition")) { Text($0.identifier?.displayName ?? "—") }.width(min: 150, ideal: 170)
                TableColumn(tr("Listening")) { Text(tr($0.listening.rawValue)) }.width(min: 94, ideal: 110)
                TableColumn(tr("Status"), value: \.status).width(min: 100, ideal: 115)
            }
            .accessibilityLabel(tr("Titles to export to Goodreads"))
            if let issue { Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) }
            HStack {
                Text(tr("{0} ready · {1} skipped", export.readyCount.formatted(), (export.entries.count - export.readyCount).formatted()))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(tr("Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Export CSV…"), action: write)
                    .keyboardShortcut(.defaultAction)
                    .disabled(export.readyCount == 0 || writing)
            }
        }
        .padding(20)
        .frame(minWidth: 680, minHeight: 390)
    }

    private func write() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Goodreads Library.csv"
        panel.prompt = tr("Export")
        guard panel.runModal() == .OK, let path = panel.url else { return }
        issue = nil
        writing = true
        Task {
            defer { writing = false }
            do {
                try await export.write(to: path)
                dismiss()
            } catch {
                issue = error.localizedDescription
            }
        }
    }
}
