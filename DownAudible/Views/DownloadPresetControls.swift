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
            Menu(resetBatch == nil ? tr("Set Default Preset") : tr("Apply Preset")) {
                ForEach(BuiltInDownloadPreset.allCases) { preset in
                    Button(tr(preset.name)) {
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
            .appHelp(resetBatch == nil ? tr("Choose the audio, companion files and conversions for future downloads.")
                     : tr("Apply a preset to this batch."))

            Menu(tr("Manage Presets")) {
                Button(tr("Save as Preset…")) {
                    renaming = nil
                    name = ""
                    naming = true
                }
                .disabled(!options.hasSelection || conversion.presetError != nil)
                if !model.downloadPresets.isEmpty {
                    Menu(tr("Edit Preset…")) {
                        ForEach(model.downloadPresets) { preset in
                            Button(preset.name) { editing = preset }
                        }
                    }
                    Menu(tr("Rename Preset…")) {
                        ForEach(model.downloadPresets) { preset in
                            Button(preset.name) {
                                renaming = preset
                                name = preset.name
                                naming = true
                            }
                        }
                    }
                    Menu(tr("Remove Preset")) {
                        ForEach(model.downloadPresets) { preset in
                            Button(preset.name) { removing = preset }
                        }
                    }
                }
                Divider()
                Button(tr("Restore Defaults…"), action: restoreDefaults)
            }
            if let resetBatch {
                Button(tr("Apply Defaults")) {
                    apply(model.downloadOptions, model.conversionPreferences, preset: model.defaultDownloadPreset)
                    resetBatch()
                }
                .appHelp(tr("Use your current download settings, destination and folder template for this batch."))
            }
        }
        .sheet(item: $editing) { preset in
            DownloadPresetEditor(model: model, preset: preset, save: update)
        }
        .sheet(isPresented: $naming) {
            VStack(alignment: .leading, spacing: 14) {
                Text(renaming == nil ? tr("Save Download Preset") : tr("Rename Download Preset"))
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(tr("Enter a unique name for these download options, conversions and Audiobookshelf choice."))
                    .foregroundStyle(.secondary)
                TextField(tr("Preset name"), text: $name).focused($nameFocused)
                if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, validName == nil {
                    Text(tr("Use a unique name with up to 80 characters.")).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button(tr("Cancel")) { naming = false }.keyboardShortcut(.cancelAction)
                    Button(renaming == nil ? tr("Save") : tr("Rename"), action: saveName)
                        .keyboardShortcut(.defaultAction)
                        .disabled(validName == nil)
                }
            }
            .padding(24)
            .frame(width: 400)
            .onAppear { nameFocused = true }
        }
        .alert(tr("Remove Download Preset?"), isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), presenting: removing) { preset in
            Button(tr("Cancel"), role: .cancel) {}
            Button(tr("Remove"), role: .destructive) {
                model.downloadPresets.removeAll { $0.id == preset.id }
                if model.defaultDownloadPreset == .saved(preset.id) { model.defaultDownloadPreset = nil }
                if selection == .saved(preset.id) { selection = nil }
            }
        } message: { preset in
            Text(tr("Remove “{0}” from your presets? Your current download settings and files will stay in place.", preset.name))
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
        alert.messageText = tr("Restore Download Defaults?")
        let scope = batch ? tr("this batch and future downloads") : tr("future downloads")
        alert.informativeText = tr("Reset the audio, companion files, and conversion options for {0}. Your saved presets, destination, and folder template will stay in place.", scope)
        alert.addButton(withTitle: tr("Cancel"))
        alert.addButton(withTitle: tr("Restore Defaults")).hasDestructiveAction = true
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
