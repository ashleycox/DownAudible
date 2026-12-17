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
        Section("Background and accessibility") {
            Toggle("Start DownAudible at login", isOn: Binding(get: { login }, set: { configure($0) }))
                .appHelp("Register the bundled login helper to open DownAudible when you sign in to this Mac.")
            if approval {
                Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            Toggle("Start in the menu bar at login without opening a window", isOn: $hidden)
            Toggle("Keep running in the menu bar when quitting", isOn: $keepRunning)
                .appHelp("Command-Q hides DownAudible. Use Quit DownAudible in the menu bar applet to stop it.")
            Toggle("Always show DownAudible in the menu bar", isOn: $model.showApplet)
            Picker("Speak transfer progress", selection: $model.automation.spoken) {
                Text("Off").tag(0)
                ForEach([15, 30, 60, 120, 300], id: \.self) { Text("Every \($0) seconds").tag($0) }
            }
            Button("Clear Cache…") { confirmClear = true }
                .disabled(model.maintenanceBusy || model.isCheckingFiles)
                .confirmationDialog("Clear the file and checksum cache?", isPresented: $confirmClear) {
                    Button("Clear Cache") {
                        do { try model.clearArchiveCache(); message = "Cache cleared." }
                        catch { message = error.localizedDescription }
                    }
                } message: {
                    Text("Dismissed file discoveries may appear again. Your books, accounts and transfers stay in place.")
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
            Section("Automatic backups") {
                Toggle("Download newly purchased books", isOn: $model.automation.purchases)
                Toggle("Include new Audible Plus titles", isOn: $model.automation.plus)
                    .disabled(!model.automation.purchases)
                Toggle("Create missing conversions from saved audio", isOn: $model.automation.convert)
                Text("DownAudible checks the active account every 30 minutes while running. Jobs use the limits in Jobs and the alerts and sounds in Notifications.")
                if !model.backgroundLibraryRefresh && model.automation.purchases {
                    Text("Enable automatic refresh in Library or refresh manually to find new purchases.")
                }
            }
            Section("Schedule") {
                Stepper("Start hour  \(model.automation.start)", value: $model.automation.start, in: 0...23)
                Stepper("End hour  \(model.automation.end)", value: $model.automation.end, in: 0...23)
                Text("Use local time from 0 to 23. Equal hours allow all day. Jobs already running can finish.")
                Stepper("Pause below \(model.automation.reserve) GB of free space", value: $model.automation.reserve, in: 0...10000)
            }
            Section("Status") {
                Text(model.backgroundStatus)
                Button("Check Now") {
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
            Section("Cleanup review") {
                Toggle("Find identical audio files by checksum", isOn: $model.automation.duplicates)
                Toggle("Include abandoned partial downloads", isOn: $model.automation.partials)
                Toggle("Include abandoned downloads and conversion sources", isOn: $model.automation.staged)
                Toggle("Include original audio from metadata edits", isOn: $model.automation.originalTags)
                Stepper("Minimum age of temporary and recovery files  \(model.automation.age) days", value: $model.automation.age, in: 1...3650)
                    .disabled(!model.automation.partials && !model.automation.staged && !model.automation.originalTags)
                Text("Review storage usage and select old temporary files, recovery copies or duplicate conversions to move to the Trash. Linked audio and unmatched books are protected.")
                Button("Review Storage and Clean Up…") { review = true }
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
        Button("Archive Completeness…") { model.reviewArchive = true }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(model.activeAccount == nil || !model.canRemoveAccounts)
        Button("Edit Metadata…") { model.metadataBook = model.selectedAudiobooks.first }
            .disabled(!model.canMaintain || model.selectedAudiobooks.count != 1)
        Button("Storage and Cleanup…") { model.manageStorage = true }
            .disabled(!model.canMaintain)
        Button("Reorganise Library…") { model.organiseUndo = false; model.organiseLibrary = true }
            .disabled(!model.canMaintain)
        Button("Undo Reorganisation…") { model.organiseUndo = true; model.organiseLibrary = true }
            .disabled(!model.canMaintain)
    }
}
