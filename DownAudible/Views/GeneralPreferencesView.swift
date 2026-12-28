import SwiftUI

struct GeneralPreferencesView: View {
    let model: WorkspaceModel
    @Bindable var softwareUpdater: SoftwareUpdater
    @AppStorage(HelpTags.preferenceKey) private var showsHelpTags = true

    @State private var language = AppLanguage.preference
    @State private var resetCount = 0
    @State private var resetMessage = ""

    var body: some View {
        Form {
            Section(tr("Language")) {
                Picker(tr("App language"), selection: $language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.name).tag(language)
                    }
                }
                .onChange(of: language) { _, value in AppLanguage.preference = value }
                Text(tr("Quit and reopen DownAudible to apply the language change."))
                    .foregroundStyle(.secondary)
            }
            Section(tr("Software Update")) {
                Toggle(tr("Check for updates automatically"), isOn: $softwareUpdater.automaticallyChecksForUpdates)
                    .appHelp(tr("Periodically check for a new version of DownAudible."))
                Toggle(tr("Install updates automatically"), isOn: $softwareUpdater.automaticallyDownloadsUpdates)
                    .disabled(!softwareUpdater.allowsAutomaticUpdates)
                    .appHelp(tr("Download updates in the background and install them when you quit DownAudible."))
                Button(tr("Check for Updates…"), action: softwareUpdater.checkForUpdates)
                    .disabled(!softwareUpdater.canCheckForUpdates)
                    .appHelp(tr("Check for a new version now."))
            }

            BackgroundPreferences(model: model).id(resetCount)
            Section(tr("Interface")) {
                Toggle(tr("Show Tooltips"), isOn: $showsHelpTags)
                    .appHelp(tr("Show descriptions when you point to DownAudible controls."))
                Button(tr("Reset Confirmations"), action: model.resetLibraryConfirmations)
                    .disabled(!model.titlePreferences.hasSuppressedConfirmations)
                    .appHelp(tr("Ask for confirmation again when hiding books or ignoring downloads."))
                Button(tr("Restore All Settings…"), role: .destructive, action: confirmReset)
                    .appHelp(tr("Restore preferences and remove custom presets. You’ll be asked to confirm."))
                if !resetMessage.isEmpty { Text(resetMessage) }
            }
        }
        .formStyle(.grouped)
    }

    static func resetAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("Restore all settings to their defaults?")
        alert.informativeText = tr("""
        This removes custom presets and extra conversions, resets preferences and turns off automation and startup at login. You can’t undo this.

        Your accounts, Audiobookshelf connection, library, files, storage location and transfer history stay in place.
        """)
        alert.addButton(withTitle: tr("Cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: tr("Restore All Settings")).hasDestructiveAction = true
        return alert
    }

    private func confirmReset() {
        guard Self.resetAlert().runModal() == .alertSecondButtonReturn else { return }
        guard model.canMaintain else {
            resetMessage = tr("Wait for current tasks to finish and open a writable library before restoring settings.")
            return
        }
        do {
            let login = BackgroundPreferences.loginService
            if login.status == .enabled || login.status == .requiresApproval { try login.unregister() }
            model.restoreSettings()
            language = .system
            softwareUpdater.automaticallyDownloadsUpdates = false
            softwareUpdater.automaticallyChecksForUpdates = false
            resetCount += 1
            resetMessage = tr("Settings restored.")
        } catch {
            resetMessage = tr("Couldn’t restore settings. ") + error.localizedDescription
        }
    }
}
