import AppKit
import SwiftUI

struct DownloadPresetControls: View {
    @Bindable var model: WorkspaceModel
    @Binding var options: DownloadOptions
    @Binding var conversion: ConversionPreferences
    @Binding var selection: DownloadPresetChoice?
    let requiresAudio: Bool
    var resetBatch: (() -> Void)?

    @State private var editing: DownloadPreset?

    @State private var naming = false
    @State private var renaming: DownloadPreset?
    @State private var name = ""
    @State private var removing: DownloadPreset?
    @FocusState private var nameFocused: Bool

    private var validName: String? {
        DownloadPreset.validName(name, saved: model.downloadPresets, excluding: renaming?.id)
    }

    var body: some View {
        HStack {
            Menu(resetBatch == nil ? "Set Default Preset" : "Apply Preset") {
                ForEach(BuiltInDownloadPreset.allCases) { preset in
                    Button(preset.name) {
                        (options, conversion) = preset.settings(keeping: options)
                        selection = .builtIn(preset)
                    }
                }
                if !model.downloadPresets.isEmpty {
                    Divider()
                    ForEach(model.downloadPresets) { preset in
                        Button(preset.name) {
                            apply(preset.options, preset.conversion, preset: .saved(preset.id))
                        }
                    }
                }
            }
            .appHelp(resetBatch == nil ? "Choose the audio, companion files and conversions for future downloads."
                     : "Apply a preset to this batch.")

            Menu("Manage Presets") {
                Button("Save as Preset…") {
                    renaming = nil
                    name = ""
                    naming = true
                }
                .disabled(!options.hasSelection || conversion.presetError != nil)
                if !model.downloadPresets.isEmpty {
                    Menu("Edit Preset…") {
                        ForEach(model.downloadPresets) { preset in
                            Button(preset.name) { editing = preset }
                        }
                    }
                    Menu("Rename Preset…") {
                        ForEach(model.downloadPresets) { preset in
                            Button(preset.name) {
                                renaming = preset
                                name = preset.name
                                naming = true
                            }
                        }
                    }
                    Menu("Remove Preset") {
                        ForEach(model.downloadPresets) { preset in
                            Button(preset.name) { removing = preset }
                        }
                    }
                }
                Divider()
                Button("Restore Defaults…", action: restoreDefaults)
            }
            if let resetBatch {
                Button("Apply Defaults") {
                    apply(model.downloadOptions, model.conversionPreferences, preset: model.defaultDownloadPreset)
                    resetBatch()
                }
                .appHelp("Use your current download settings, destination and folder template for this batch.")
            }
        }
        .sheet(item: $editing) { preset in
            DownloadPresetEditor(model: model, preset: preset, save: update)
        }
        .sheet(isPresented: $naming) {
            VStack(alignment: .leading, spacing: 14) {
                Text(renaming == nil ? "Save Download Preset" : "Rename Download Preset")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Enter a unique name for these download options, conversions and Audiobookshelf choice.")
                    .foregroundStyle(.secondary)
                TextField("Preset name", text: $name).focused($nameFocused)
                if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, validName == nil {
                    Text("Use a unique name with up to 80 characters.").foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                    Button(renaming == nil ? "Save" : "Rename", action: saveName)
                        .keyboardShortcut(.defaultAction)
                        .disabled(validName == nil)
                }
            }
            .padding(24)
            .frame(width: 400)
            .onAppear { nameFocused = true }
        }
        .alert("Remove Download Preset?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), presenting: removing) { preset in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                model.downloadPresets.removeAll { $0.id == preset.id }
                if model.defaultDownloadPreset == .saved(preset.id) { model.defaultDownloadPreset = nil }
                if selection == .saved(preset.id) { selection = nil }
            }
        } message: { preset in
            Text("Remove “\(preset.name)” from your presets? Your current download settings and files will stay in place.")
        }
    }

    private func apply(_ download: DownloadOptions, _ profile: ConversionPreferences, preset: DownloadPresetChoice?) {
        options = download
        if requiresAudio { options.downloadAudio = true }
        conversion = profile
        selection = preset
    }

    private func update(_ changed: DownloadPreset) {
        guard let index = model.downloadPresets.firstIndex(where: { $0.id == changed.id }) else { return }
        let choice = DownloadPresetChoice.saved(changed.id)
        let active = model.defaultDownloadPreset == choice
        let applied = selection == choice && choice.matches(options, conversion, in: model.downloadPresets)
        model.downloadPresets[index] = changed
        if active { model.setDownloadDefaults(changed.options, changed.conversion, preset: choice) }
        if applied && resetBatch != nil { apply(changed.options, changed.conversion, preset: choice) }
    }

    private func saveName() {
        if let renaming {
            guard let index = model.downloadPresets.firstIndex(where: { $0.id == renaming.id }),
                  let updated = model.downloadPresets[index].renamed(to: name, saved: model.downloadPresets) else { return }
            model.downloadPresets[index] = updated
        } else {
            guard let validName else { return }
            let preset = DownloadPreset(name: validName, options: options, conversion: conversion)
            model.downloadPresets.append(preset)
            if resetBatch != nil { selection = .saved(preset.id) }
        }
        naming = false
    }

    @MainActor static func restoreDefaultsAlert(batch: Bool = true) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Restore Download Defaults?"
        let scope = batch ? "this batch and future downloads" : "future downloads"
        alert.informativeText = "Reset the audio, companion files, and conversion options for \(scope). Your saved presets, destination, and folder template will stay in place."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Restore Defaults").hasDestructiveAction = true
        return alert
    }

    private func restoreDefaults() {
        guard Self.restoreDefaultsAlert(batch: resetBatch != nil).runModal() == .alertSecondButtonReturn else { return }
        let download = DownloadOptions()
        let defaults = ConversionPreferences()
        model.setDownloadDefaults(download, defaults, preset: nil)
        if resetBatch != nil { apply(download, defaults, preset: nil) }
    }
}
