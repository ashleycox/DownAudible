import AppKit
import SwiftUI

struct AudibleAccountImportView: View {
    @Environment(\.dismiss) private var dismiss
    let model: WorkspaceModel

    @State private var source = Source.profile
    @State private var config = AudibleClient.defaultCLIConfig
    @State private var profiles: [AudibleCLIProfile] = []
    @State private var selectedProfileName: String?
    @State private var authFile: URL?
    @State private var inspectedAuthFile: URL?
    @State private var authFileRequiresPassword = false
    @State private var openAudibleFile: URL?
    @State private var openAudibleRead = UUID()
    @State private var inspectedOpenAudibleFile: URL?
    @State private var openAudibleProfiles: [OpenAudibleProfile] = []
    @State private var openAudibleCheckpoint: String?
    @State private var name = ""
    @State private var password = ""
    @State private var marketplace: AudibleMarketplace?
    @State private var isReading = false
    @State private var isImporting = false
    @State private var problem: String?

    #if HELP_SCREENSHOTS
    init(model: WorkspaceModel, demoAuthFile: URL? = nil, demoOpenAudibleFile: URL? = nil) {
        self.model = model
        if let demoAuthFile {
            _source = State(initialValue: .authFile)
            _authFile = State(initialValue: demoAuthFile)
            _password = State(initialValue: "password12345")
        }
        if let demoOpenAudibleFile {
            _source = State(initialValue: .openAudible)
            _openAudibleFile = State(initialValue: demoOpenAudibleFile)
        }
    }
    #endif

    private enum Source: String, Identifiable, CaseIterable {
        case profile = "CLI profile"
        case authFile = "Auth file"
        case openAudible = "OpenAudible"

        var id: Self { self }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Import Account"))
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Picker(tr("Import source"), selection: $source) {
                ForEach(Source.allCases) { source in Text(tr(source.rawValue)).tag(source) }
            }
            .pickerStyle(.segmented)
            .disabled(isImporting)
            .onChange(of: source) { resetFields() }
            .appHelp(tr("Choose an Audible CLI profile, a saved auth file, or an OpenAudible credentials file."))

            Group {
                switch source {
                case .profile: profileFields
                case .authFile: authFileFields
                case .openAudible: openAudibleFields
                }

                if importFile != nil {
                    LabeledContent(tr("Account name")) {
                        TextField(tr("Account name"), text: $name)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .appHelp(tr("Enter the name to show in the account switcher after importing."))
                    }
                    if requiresPassword {
                        LabeledContent(tr("Auth file password")) {
                            SecureField(tr("Auth file password"), text: $password)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .appHelp(tr("Enter the password used to encrypt the selected auth file."))
                        }
                    }
                    if let openAudible = selectedOpenAudibleProfile, source == .openAudible {
                        LabeledContent(tr("Marketplace"), value: openAudible.marketplace.displayName)
                    } else {
                        Picker(tr("Marketplace"), selection: $marketplace) {
                            Text(selectedProfile?.marketplace?.displayName ?? tr("Read from Auth File"))
                                .tag(nil as AudibleMarketplace?)
                            ForEach(AudibleMarketplace.allCases) { market in
                                Text(market.displayName).tag(Optional(market))
                            }
                        }
                        .appHelp(tr("Use the marketplace detected in the file, or choose the Audible store for this account."))
                    }
                }
            }
            .disabled(isImporting)

            if let problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Text(source == .openAudible
                     ? tr("DownAudible verifies the saved sign-in with Audible and stores it in Keychain.")
                     : tr("DownAudible saves imported accounts in Keychain."))
                    .foregroundStyle(.secondary)
            }

            HStack {
                if isReading || isImporting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(isImporting ? tr("Importing account") : tr("Reading account file"))
                }
                Spacer()
                Button(tr("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isImporting)
                    .appHelp(tr("Close this sheet without importing an account."))
                Button(tr("Import"), action: importAccount)
                    .keyboardShortcut(.defaultAction)
                    .disabled(importFile == nil || isReading || isImporting || !model.canSwitchAccounts
                        || (requiresPassword && password.isEmpty))
                    .appHelp(tr("Save the selected Audible account in Keychain and load its library."))
            }
        }
        .padding(24)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .interactiveDismissDisabled(isImporting)
    }

    private var profileFields: some View {
        Group {
            filePicker(tr("Configuration"), url: config, hint: tr("Choose the config.toml that contains your Audible CLI profiles.")) {
                config = $0
            }
            if !profiles.isEmpty {
                Picker(tr("Profile"), selection: $selectedProfileName) {
                    ForEach(profiles) { profile in
                        Text(profile.isDefault ? tr("{0} (Default)", profile.name) : profile.name)
                            .tag(Optional(profile.name))
                    }
                }
                .onChange(of: selectedProfileName) {
                    name = selectedProfile?.name ?? ""
                    password = ""
                    marketplace = nil
                    problem = nil
                }
                .appHelp(tr("Choose which account profile to import from this configuration."))
            }
        }
        .task(id: config) { await readProfiles() }
    }

    private var authFileFields: some View {
        filePicker(tr("Auth file"), url: authFile, hint: tr("Choose an Audible CLI auth file or an exported DownAudible account file.")) {
            authFile = $0
        }
        .task(id: authFile) { await readAuthFile() }
    }

    private var openAudibleFields: some View {
        Group {
            filePicker(tr("Credentials file"), url: openAudibleFile, hint: tr("Choose credentials.json from OpenAudible.")) {
                inspectedOpenAudibleFile = nil
                openAudibleFile = $0
                openAudibleRead = UUID()
            }
            if !openAudibleProfiles.isEmpty {
                Picker(tr("Profile"), selection: $openAudibleCheckpoint) {
                    ForEach(openAudibleProfiles) { profile in
                        Text("\(profile.name) (\(profile.marketplace.displayName))")
                            .tag(Optional(profile.checkpoint))
                    }
                }
                .onChange(of: openAudibleCheckpoint) {
                    name = selectedOpenAudibleProfile?.name ?? ""
                    problem = nil
                }
                .appHelp(tr("Choose the OpenAudible profile you want to import."))
            }
        }
        .task(id: openAudibleRead) { await readOpenAudibleFile() }
    }

    private func filePicker(_ title: String, url: URL?, hint: String, select: @escaping (URL) -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(url?.lastPathComponent ?? tr("Choose a file"))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .appHelp(url?.path(percentEncoded: false) ?? hint)
                Button(tr("Choose…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = true
                    panel.canChooseDirectories = false
                    panel.prompt = tr("Choose")
                    if let url, FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) {
                        panel.directoryURL = url.deletingLastPathComponent()
                    }
                    guard panel.runModal() == .OK, let selected = panel.url else { return }
                    select(selected)
                }
                .keyboardShortcut("o", modifiers: [.control, .shift])
                .accessibilityLabel(tr("Choose {0}", title.lowercased()))
                .appHelp(hint)
            }
        }
    }

    private var selectedProfile: AudibleCLIProfile? {
        profiles.first { $0.name == selectedProfileName }
    }

    private var selectedOpenAudibleProfile: OpenAudibleProfile? {
        openAudibleProfiles.first { $0.checkpoint == openAudibleCheckpoint }
    }

    private var importFile: URL? {
        switch source {
        case .profile: selectedProfile?.authFile
        case .authFile: inspectedAuthFile
        case .openAudible: selectedOpenAudibleProfile == nil ? nil : inspectedOpenAudibleFile
        }
    }

    private var requiresPassword: Bool {
        switch source {
        case .profile: selectedProfile?.requiresPassword == true
        case .authFile: authFileRequiresPassword
        case .openAudible: false
        }
    }

    private func resetFields() {
        name = ""
        password = ""
        marketplace = nil
        problem = nil
    }

    private func readProfiles() async {
        let requested = config
        profiles = []
        selectedProfileName = nil
        isReading = false
        guard FileManager.default.fileExists(atPath: requested.path) else {
            problem = tr("Choose your Audible CLI config.toml.")
            return
        }
        isReading = true
        defer { if config == requested && source == .profile { isReading = false } }
        do {
            let result = try await model.cliProfiles(config: requested)
            try Task.checkCancellation()
            guard config == requested && source == .profile else { return }
            profiles = result
            let first = result.first(where: \.isDefault) ?? result.first
            selectedProfileName = first?.name
            name = first?.name ?? ""
        } catch is CancellationError {
            return
        } catch {
            guard config == requested && source == .profile else { return }
            problem = error.localizedDescription
        }
    }

    private func readAuthFile() async {
        inspectedAuthFile = nil
        authFileRequiresPassword = false
        isReading = false
        guard let requested = authFile else { return }
        isReading = true
        defer { if authFile == requested && source == .authFile { isReading = false } }
        do {
            let protected = try await model.inspectAuthFile(requested)
            try Task.checkCancellation()
            guard authFile == requested && source == .authFile else { return }
            authFileRequiresPassword = protected
            inspectedAuthFile = requested
            name = requested.deletingPathExtension().lastPathComponent
            problem = nil
        } catch is CancellationError {
            return
        } catch {
            guard authFile == requested && source == .authFile else { return }
            problem = error.localizedDescription
        }
    }

    private func readOpenAudibleFile() async {
        inspectedOpenAudibleFile = nil
        openAudibleProfiles = []
        openAudibleCheckpoint = nil
        isReading = false
        guard let requested = openAudibleFile else { return }
        isReading = true
        defer { if openAudibleFile == requested && source == .openAudible { isReading = false } }
        do {
            let profiles = try await model.openAudibleProfiles(requested)
            try Task.checkCancellation()
            guard openAudibleFile == requested && source == .openAudible else { return }
            openAudibleProfiles = profiles
            inspectedOpenAudibleFile = requested
            let selected = profiles.first(where: \.isDefault) ?? profiles.first
            openAudibleCheckpoint = selected?.checkpoint
            name = selected?.name ?? ""
            problem = nil
        } catch is CancellationError {
            return
        } catch {
            guard openAudibleFile == requested && source == .openAudible else { return }
            problem = error.localizedDescription
        }
    }

    private func importAccount() {
        guard let file = importFile else { return }
        let region = marketplace ?? (source == .profile ? selectedProfile?.marketplace : nil)
        let secret = requiresPassword ? password : nil
        let accountName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let openAudible = source == .openAudible ? selectedOpenAudibleProfile : nil
        isImporting = true
        problem = nil
        Task {
            defer { isImporting = false }
            do {
                try await model.importAccount(from: file, name: accountName, password: secret, marketplace: region, openAudible: openAudible)
                password = ""
                dismiss()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
