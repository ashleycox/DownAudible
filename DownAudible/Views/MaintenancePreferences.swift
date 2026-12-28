import SwiftUI
import ServiceManagement

struct BackgroundPreferences: View {
    @Bindable var model: WorkspaceModel
    @AppStorage("StartHidden") private var hidden = true
    @AppStorage("KeepRunning") private var keepRunning = false
    @State private var login = false
    @State private var approval = false
    @State private var confirmClear = false
    @State private var message = ""
    @Environment(\.scenePhase) private var phase

    static var loginService: SMAppService {
        SMAppService.loginItem(identifier: (Bundle.main.bundleIdentifier ?? "com.tbmw.downaudible") + ".login")
    }

    var body: some View {
        Section(tr("Background and accessibility")) {
            Toggle(tr("Start DownAudible at login"), isOn: Binding(get: { login }, set: { configure($0) }))
                .appHelp(tr("Register the bundled login helper to open DownAudible when you sign in to this Mac."))
            if approval {
                Button(tr("Allow in Login Items…")) { SMAppService.openSystemSettingsLoginItems() }
            }
            Toggle(tr("Start in the menu bar at login without opening a window"), isOn: $hidden)
            Toggle(tr("Keep running in the menu bar when quitting"), isOn: $keepRunning)
                .appHelp(tr("Command-Q hides DownAudible. Use Quit DownAudible in the menu bar applet to stop it."))
            Toggle(tr("Always show DownAudible in the menu bar"), isOn: $model.showApplet)
            Picker(tr("Speak transfer progress"), selection: $model.automation.spoken) {
                Text(tr("Off")).tag(0)
                ForEach([15, 30, 60, 120, 300], id: \.self) { Text(tr("Every {0} seconds", $0)).tag($0) }
            }
            Button(tr("Clear Cache…")) { confirmClear = true }
                .disabled(model.maintenanceBusy || model.isCheckingFiles)
                .confirmationDialog(tr("Clear the file and checksum cache?"), isPresented: $confirmClear) {
                    Button(tr("Clear Cache")) {
                        do { try model.clearArchiveCache(); message = tr("Cache cleared.") }
                        catch { message = error.localizedDescription }
                    }
                } message: {
                    Text(tr("Dismissed file discoveries may appear again. Your books, accounts and transfers stay in place."))
                }
            if !message.isEmpty { Text(message) }
        }
        .onChange(of: phase, initial: true) { reload() }
    }

    private var service: SMAppService { Self.loginService }

    private func reload() {
        approval = service.status == .requiresApproval
        login = service.status == .enabled || approval
    }

    private func configure(_ enabled: Bool) {
        do {
            if enabled { try service.register() } else { try service.unregister() }
            message = ""
        } catch { message = error.localizedDescription }
        reload()
    }
}

struct AutomationPreferencesView: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        Form {
            Section(tr("Automatic backups")) {
                Toggle(tr("Download newly purchased books"), isOn: $model.automation.purchases)
                Toggle(tr("Include new Audible Plus titles"), isOn: $model.automation.plus)
                    .disabled(!model.automation.purchases)
                Toggle(tr("Create missing conversions from saved audio"), isOn: $model.automation.convert)
                Text(tr("DownAudible checks the active account every 30 minutes while running. Jobs use the limits in Jobs and the alerts and sounds in Notifications."))
                if !model.backgroundLibraryRefresh && model.automation.purchases {
                    Text(tr("Enable automatic refresh in Library or refresh manually to find new purchases."))
                }
            }
            Section(tr("Schedule")) {
                Stepper(tr("Start hour  {0}", model.automation.start), value: $model.automation.start, in: 0...23)
                Stepper(tr("End hour  {0}", model.automation.end), value: $model.automation.end, in: 0...23)
                Text(tr("Use local time from 0 to 23. Equal hours allow all day. Jobs already running can finish."))
                Stepper(tr("Pause below {0} GB of free space", model.automation.reserve), value: $model.automation.reserve, in: 0...10000)
            }
            Section(tr("Status")) {
                Text(model.backgroundStatus)
                Button(tr("Check Now")) {
                    model.nextAutomation = .now
                    Task { await model.checkAutomation() }
                }.disabled(!model.automation.enabled || !model.canMaintain || !model.signedIn)
            }
        }.formStyle(.grouped)
    }
}

struct StoragePreferencesView: View {
    @Bindable var model: WorkspaceModel
    @State private var review = false

    var body: some View {
        Form {
            Section(tr("Cleanup review")) {
                Toggle(tr("Find identical audio files by checksum"), isOn: $model.automation.duplicates)
                Toggle(tr("Include abandoned partial downloads"), isOn: $model.automation.partials)
                Toggle(tr("Include abandoned downloads and conversion sources"), isOn: $model.automation.staged)
                Toggle(tr("Include original audio from metadata edits"), isOn: $model.automation.originalTags)
                Stepper(tr("Minimum age of temporary and recovery files  {0} days", model.automation.age), value: $model.automation.age, in: 1...3650)
                    .disabled(!model.automation.partials && !model.automation.staged && !model.automation.originalTags)
                Text(tr("Review storage usage and select old temporary files, recovery copies or duplicate conversions to move to the Trash. Linked audio and unmatched books are protected."))
                Button(tr("Review Storage and Clean Up…")) { review = true }
                    .disabled(!model.canMaintain)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $review) { StorageReviewView(model: model) }
    }
}

struct MaintenanceCommands: View {
    let model: WorkspaceModel
    var body: some View {
        Button(tr("Archive Completeness…")) { model.reviewArchive = true }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(model.activeAccount == nil || !model.canRemoveAccounts)
        Button(tr("Edit Metadata…")) { model.metadataBook = model.selectedAudiobooks.first }
            .disabled(!model.canMaintain || model.selectedAudiobooks.count != 1)
        Button(tr("Storage and Cleanup…")) { model.manageStorage = true }
            .disabled(!model.canMaintain)
        Button(tr("Reorganise Library…")) { model.organiseUndo = false; model.organiseLibrary = true }
            .disabled(!model.canMaintain)
        Button(tr("Undo Reorganisation…")) { model.organiseUndo = true; model.organiseLibrary = true }
            .disabled(!model.canMaintain)
    }
}
