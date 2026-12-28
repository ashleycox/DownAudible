import SwiftUI

struct BookFileConversionView: View {
    let model: WorkspaceModel
    let request: BookFilesRequest
    let copy: BookFileCopy
    @Environment(\.dismiss) private var dismiss
    @State private var format: ConversionFormat
    @State private var chapters: ConversionChapterMode
    @State private var configured = true
    @State private var error: String?

    init(model: WorkspaceModel, request: BookFilesRequest, copy: BookFileCopy) {
        self.model = model
        self.request = request
        self.copy = copy
        _format = State(initialValue: model.conversionPreferences.format)
        _chapters = State(initialValue: model.conversionPreferences.chapterMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Convert Book Copy")).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(tr("The new files appear under this book in Manage Book Files."))
                .foregroundStyle(.secondary)
            Form {
                if model.conversionPreferences.outputs.count > 1 {
                    Toggle(tr("Use all configured conversions"), isOn: $configured)
                    if configured { Text(model.conversionPreferences.formats) }
                }
                if !configured || model.conversionPreferences.outputs.count == 1 {
                    Picker(tr("Output format"), selection: $format) {
                        ForEach(ConversionFormat.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker(tr("Chapters"), selection: $chapters) {
                        ForEach(ConversionChapterMode.allCases) { Text($0.displayName).tag($0) }
                    }
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Convert")) { start() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 430)
    }

    private func start() {
        do {
            try model.queueBookFileConversion(copy, request: request, format: format, chapters: chapters,
                                              useConfigured: configured && model.conversionPreferences.outputs.count > 1)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
