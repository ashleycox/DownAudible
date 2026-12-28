import SwiftUI

struct AudioImportView: View {
    let model: WorkspaceModel
    @State var request: AudioImport
    @State private var action: AudioImport.Action = .copy
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Review Audiobooks")).font(.title2.bold())
            Text(request.directory.path).textSelection(.enabled)
            Picker(tr("Selected files"), selection: $action) {
                ForEach(AudioImport.Action.allCases) { Text(tr($0.rawValue)).tag($0) }
            }.pickerStyle(.segmented)
            Text(action == .move ? tr("Verified source files go to the Trash after import.") :
                tr("Files already in the destination folder stay in place."))
            List($request.choices) { $choice in
                VStack(alignment: .leading) {
                    Toggle(choice.files.count == 1 ? choice.id.lastPathComponent :
                           tr("{0} ({1} files)", choice.id.lastPathComponent, choice.files.count), isOn: $choice.selected)
                        .disabled(choice.asin == nil)
                    Text(choice.id.deletingLastPathComponent().path).foregroundStyle(.secondary)
                    Text(choice.reason)
                    Picker(tr("Match"), selection: $choice.asin) {
                        Text(tr("Skip")).tag(String?.none)
                        ForEach(model.books) { book in
                            Text("\(book.title) — \(book.authors.joined(separator: ", ")) (\(book.asin))").tag(Optional(book.id))
                        }
                    }.disabled(choice.incomplete)
                        .onChange(of: choice.asin) { _, value in choice.selected = value != nil }
                    if action != .link, let book = model.books.first(where: { $0.id == choice.asin }),
                       let directory = try? request.layout.directory(for: ArchiveTitle(book), format: choice.files[0].format) {
                        Text(tr("Destination  {0}", directory.path)).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 5)
            }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Import Selected")) {
                    dismiss()
                    Task { await model.applyImport(request, action: action) }
                }.keyboardShortcut(.defaultAction).disabled(!request.choices.contains(where: \.selected))
            }
        }.padding(20).frame(minWidth: 600, idealWidth: 720, minHeight: 440, idealHeight: 560)
    }
}
