import SwiftUI

struct DownloadFileChoices: View {
    @Binding var options: DownloadOptions
    @Binding var conversion: ConversionPreferences
    let requiresAudio: Bool
    @State private var editingConversions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Download audio", isOn: $options.downloadAudio)
                .disabled(requiresAudio)
                .appHelp("Include audiobook audio with these downloads.")
            Toggle("Convert to \(conversion.formats)", isOn: $options.convert)
                .disabled(!options.downloadAudio)
                .appHelp("Convert downloaded audio using the conversions below.")
            if options.makesConversion {
                Toggle("Keep the original after conversion", isOn: $options.keepOriginal)
                    .padding(.leading, 20)
                    .appHelp("Keep the original audio alongside the converted files.")
                if conversion.outputs.count > 1 {
                    ForEach(conversion.outputs.indices, id: \.self) { index in
                        Text(conversion.label(at: index))
                    }
                } else {
                    Picker("Output format", selection: $conversion.format) {
                        ForEach(ConversionFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .padding(.leading, 20)
                    Picker("Chapters", selection: $conversion.chapterMode) {
                        ForEach(ConversionChapterMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .padding(.leading, 20)
                }
            }
            if options.makesConversion || conversion.presetError != nil {
                UploadConversionPicker(preferences: $conversion)
                Button("Conversion Options…") { editingConversions = true }
                    .appHelp("Add, edit or remove conversions for these downloads.")
                if let message = conversion.presetError {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle("Download companion PDFs when available", isOn: $options.downloadPDF)
                .appHelp("Save any companion PDFs Audible offers for these books.")
            Toggle("Save cover images as separate files", isOn: $options.downloadCover)
                .appHelp("Save separate cover image files alongside the other downloads.")
            Toggle("Save chapters as JSON", isOn: $options.downloadChapters)
                .appHelp("Save an Audible chapter list for each book as a JSON file.")
            Toggle("Save annotations as JSON", isOn: $options.downloadAnnotations)
                .appHelp("Save Audible notes and bookmarks as JSON files.")
        }
        .toggleStyle(.checkbox)
        .sheet(isPresented: $editingConversions) {
            VStack {
                Form { ConversionPreferencesView(preferences: $conversion) }
                    .formStyle(.grouped)
                Button("Done") { editingConversions = false }.keyboardShortcut(.defaultAction)
            }.padding().frame(width: 500, height: 570)
        }
    }
}
