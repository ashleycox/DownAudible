import SwiftUI

struct GeneralPreferencesView: View {
    let model: WorkspaceModel
    @Bindable var softwareUpdater: SoftwareUpdater
    @AppStorage(HelpTags.preferenceKey) private var showsHelpTags = true

    @State private var resetCount = 0
    @State private var resetMessage = ""

    var body: some View {
        Form {
            Section("Software Update") {
                Toggle("Check for updates automatically", isOn: $softwareUpdater.automaticallyChecksForUpdates)
                    .appHelp("Periodically check for a new version of DownAudible.")
                Toggle("Install updates automatically", isOn: $softwareUpdater.automaticallyDownloadsUpdates)
                    .disabled(!softwareUpdater.allowsAutomaticUpdates)
                    .appHelp("Download updates in the background and install them when you quit DownAudible.")
                Button("Check for Updates…", action: softwareUpdater.checkForUpdates)
                    .disabled(!softwareUpdater.canCheckForUpdates)
                    .appHelp("Check for a new version now.")
            }

            BackgroundPreferences(model: model).id(resetCount)
            Section("Interface") {
                Toggle("Show Tooltips", isOn: $showsHelpTags)
                    .appHelp("Show descriptions when you point to DownAudible controls.")
                Button("Reset Confirmations", action: model.resetLibraryConfirmations)
                    .disabled(!model.titlePreferences.hasSuppressedConfirmations)
                    .appHelp("Ask for confirmation again when hiding books or ignoring downloads.")
                Button("Restore All Settings…", role: .destructive, action: confirmReset)
                    .appHelp("Restore preferences and remove custom presets. You’ll be asked to confirm.")
                if !resetMessage.isEmpty { Text(resetMessage) }
            }
        }
        .formStyle(.grouped)
    }

    static func resetAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Restore all settings to their defaults?"
        alert.informativeText = """
        This removes custom presets and extra conversions, resets preferences and turns off automation and startup at login. You can’t undo this.

        Your accounts, Audiobookshelf connection, library, files, storage location and transfer history stay in place.
        """
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Restore All Settings").hasDestructiveAction = true
        return alert
    }

    private func confirmReset() {
        guard Self.resetAlert().runModal() == .alertSecondButtonReturn else { return }
        guard model.canMaintain else {
            resetMessage = "Wait for current tasks to finish and open a writable library before restoring settings."
            return
        }
        do {
            let login = BackgroundPreferences.loginService
            if login.status == .enabled || login.status == .requiresApproval { try login.unregister() }
            model.restoreSettings()
            softwareUpdater.automaticallyDownloadsUpdates = false
            softwareUpdater.automaticallyChecksForUpdates = false
            resetCount += 1
            resetMessage = "Settings restored."
        } catch {
            resetMessage = "Couldn’t restore settings. " + error.localizedDescription
        }
    }
}
