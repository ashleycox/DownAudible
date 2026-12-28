import SwiftUI

struct DownloadFileChoices: View {
    @Binding var options: DownloadOptions
    @Binding var conversion: ConversionPreferences
    let requiresAudio: Bool
    @State private var editingConversions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle(tr("Download audio"), isOn: $options.downloadAudio)
                .disabled(requiresAudio)
                .appHelp(tr("Include audiobook audio with these downloads."))
            Toggle(tr("Convert to {0}", conversion.formats), isOn: $options.convert)
                .disabled(!options.downloadAudio)
                .appHelp(tr("Convert downloaded audio using the conversions below."))
            if options.makesConversion {
                Toggle(tr("Keep the original after conversion"), isOn: $options.keepOriginal)
                    .padding(.leading, 20)
                    .appHelp(tr("Keep the original audio alongside the converted files."))
                if conversion.outputs.count > 1 {
                    ForEach(conversion.outputs.indices, id: \.self) { index in
                        Text(conversion.label(at: index))
                    }
                } else {
                    Picker(tr("Output format"), selection: $conversion.format) {
                        ForEach(ConversionFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .padding(.leading, 20)
                    Picker(tr("Chapters"), selection: $conversion.chapterMode) {
                        ForEach(ConversionChapterMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .padding(.leading, 20)
                }
            }
            if options.makesConversion || conversion.presetError != nil {
                UploadConversionPicker(preferences: $conversion)
                Button(tr("Conversion Options…")) { editingConversions = true }
                    .appHelp(tr("Add, edit or remove conversions for these downloads."))
                if let message = conversion.presetError {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(tr("Download companion PDFs when available"), isOn: $options.downloadPDF)
                .appHelp(tr("Save any companion PDFs Audible offers for these books."))
            Toggle(tr("Save cover images as separate files"), isOn: $options.downloadCover)
                .appHelp(tr("Save separate cover image files alongside the other downloads."))
            Toggle(tr("Save chapters as JSON"), isOn: $options.downloadChapters)
                .appHelp(tr("Save an Audible chapter list for each book as a JSON file."))
            Toggle(tr("Save annotations as JSON"), isOn: $options.downloadAnnotations)
                .appHelp(tr("Save Audible notes and bookmarks as JSON files."))
        }
        .toggleStyle(.checkbox)
        .sheet(isPresented: $editingConversions) {
            VStack {
                Form { ConversionPreferencesView(preferences: $conversion) }
                    .formStyle(.grouped)
                Button(tr("Done")) { editingConversions = false }.keyboardShortcut(.defaultAction)
            }.padding().frame(width: 500, height: 570)
        }
    }
}
