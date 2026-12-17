import SwiftUI

struct AudioImportView: View {
    let model: WorkspaceModel
    @State var request: AudioImport
    @State private var action: AudioImport.Action = .copy
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review Audiobooks").font(.title2.bold())
            Text(request.directory.path).textSelection(.enabled)
            Picker("Selected files", selection: $action) {
                ForEach(AudioImport.Action.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Text(action == .move ? "Verified source files go to the Trash after import." :
                "Files already in the destination folder stay in place.")
            List($request.choices) { $choice in
                VStack(alignment: .leading) {
                    Toggle(choice.files.count == 1 ? choice.id.lastPathComponent :
                           "\(choice.id.lastPathComponent) (\(choice.files.count) files)", isOn: $choice.selected)
                        .disabled(choice.asin == nil)
                    Text(choice.id.deletingLastPathComponent().path).foregroundStyle(.secondary)
                    Text(choice.reason)
                    Picker("Match", selection: $choice.asin) {
                        Text("Skip").tag(String?.none)
                        ForEach(model.books) { book in
                            Text("\(book.title) — \(book.authors.joined(separator: ", ")) (\(book.asin))").tag(Optional(book.id))
                        }
                    }.disabled(choice.incomplete)
                        .onChange(of: choice.asin) { _, value in choice.selected = value != nil }
                    if action != .link, let book = model.books.first(where: { $0.id == choice.asin }),
                       let directory = try? request.layout.directory(for: ArchiveTitle(book), format: choice.files[0].format) {
                        Text("Destination  \(directory.path)").foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 5)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import Selected") {
                    dismiss()
                    Task { await model.applyImport(request, action: action) }
                }.keyboardShortcut(.defaultAction).disabled(!request.choices.contains(where: \.selected))
            }
        }.padding(20).frame(minWidth: 600, idealWidth: 720, minHeight: 440, idealHeight: 560)
    }
}
