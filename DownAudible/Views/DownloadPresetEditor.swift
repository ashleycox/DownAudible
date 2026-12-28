import SwiftUI

struct DownloadPresetEditor: View {
    @Environment(\.dismiss) private var dismiss
    let model: WorkspaceModel
    let preset: DownloadPreset
    let save: (DownloadPreset) -> Void
    @State private var options: DownloadOptions
    @State private var conversion: ConversionPreferences

    init(model: WorkspaceModel, preset: DownloadPreset, save: @escaping (DownloadPreset) -> Void) {
        self.model = model
        self.preset = preset
        self.save = save
        _options = State(initialValue: preset.options)
        _conversion = State(initialValue: preset.conversion)
    }

    private var error: String? {
        guard options.hasSelection else { return tr("Choose audio or at least one companion file.") }
        return conversion.presetError
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Edit Preset “{0}”", preset.name))
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if model.defaultDownloadPreset == .saved(preset.id) {
                Text(tr("This is your default preset. Saving changes also updates future downloads."))
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                DownloadFileChoices(options: $options, conversion: $conversion, requiresAudio: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
            if let error, !options.hasSelection {
                Text(error).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save")) {
                    save(DownloadPreset(id: preset.id, name: preset.name, options: options, conversion: conversion))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(error != nil)
            }
        }
        .padding(24)
        .frame(width: 560, height: 480)
    }
}
