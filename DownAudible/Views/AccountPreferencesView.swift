import SwiftUI

struct AccountPreferencesView: View {
    @Bindable var model: WorkspaceModel
    @State private var selectedAccount: SavedAudibleAccount.ID?
    @State private var sheet: Sheet?
    @State private var showingRemove = false
    @State private var accountToRemove: SavedAudibleAccount?
    @State private var issue: WorkspaceModel.Notice?

    #if HELP_SCREENSHOTS
    private let demoAccountID: SavedAudibleAccount.ID?

    init(model: WorkspaceModel, demoAccountID: SavedAudibleAccount.ID? = nil) {
        self.model = model
        self.demoAccountID = demoAccountID
    }
    #endif

    private enum Sheet: Identifiable {
        case add
        case reconnect
        case importAccount
        case rename(SavedAudibleAccount)
        case widevine(SavedAudibleAccount)
        case android(SavedAudibleAccount, separate: Bool)
        case device(SavedAudibleAccount)

        var id: String {
            switch self {
            case .add: "add"
            case .reconnect: "reconnect"
            case .importAccount: "import"
            case .rename(let account): account.id.uuidString
            case .widevine(let account): "widevine-" + account.id.uuidString
            case .android(let account, let separate): "android-\(separate)-" + account.id.uuidString
            case .device(let account): "device-" + account.id.uuidString
            }
        }
    }

    var body: some View {
        Form {
            Section(tr("Audible Accounts")) {
                if model.accounts.isEmpty {
                    Text(tr("Add an account or import an existing sign-in."))
                        .foregroundStyle(.secondary)
                } else {
                    Table(model.accounts, selection: $selectedAccount) {
                        TableColumn(tr("Account")) { account in
                            Text(account.name).appHelp(account.name)
                        }
                        TableColumn(tr("Marketplace")) { account in
                            Text(account.marketplace.displayName)
                                .appHelp(tr("This account uses the Audible marketplace in {0}.", account.marketplace.displayName))
                        }
                        TableColumn(tr("Status")) { account in
                            if model.activeAccount?.id == account.id {
                                Label(model.signedIn ? tr("Active") : tr("Signed out"),
                                      systemImage: model.signedIn ? "checkmark.circle" : "person.crop.circle.badge.exclamationmark")
                                    .foregroundStyle(.secondary)
                                    .appHelp(model.signedIn
                                        ? tr("The Library is showing books from this account.")
                                        : tr("Sign in to this account to refresh the library or download its books."))
                            }
                        }
                        .width(min: 96, ideal: 112, max: 132)
                    }
                    .frame(minHeight: 160)
                    .appHelp(tr("Select an account to see sign-in and account management actions."))
                    .contextMenu(forSelectionType: SavedAudibleAccount.ID.self) { ids in
                        if let selected = model.accounts.first(where: { ids.contains($0.id) }) {
                            accountActions(selected)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button(tr("Add Account…"), systemImage: "person.badge.plus") { sheet = .add }
                        .keyboardShortcut("a", modifiers: [.control, .shift])
                        .appHelp(tr("Connect another Audible account through your browser."))
                    Button(tr("Import Account…"), systemImage: "square.and.arrow.down") { sheet = .importAccount }
                        .keyboardShortcut("i", modifiers: [.control, .shift])
                        .appHelp(tr("Connect an account using a saved Audible CLI or OpenAudible sign-in."))
                    if model.accountBusy {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel(tr("Updating Audible accounts"))
                            .appHelp(tr("DownAudible is updating the Audible account."))
                    }
                }
                .disabled(!model.canSwitchAccounts)
            }

            if let account {
                Section(tr("Selected account")) {
                    accountActions(account)
                }
            }

            if let issue {
                Section {
                    Label(issue.message, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(issue.title). \(issue.message)")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            #if HELP_SCREENSHOTS
            selectedAccount = demoAccountID ?? model.activeAccount?.id
            #else
            selectedAccount = model.activeAccount?.id
            #endif
        }
        .onChange(of: model.activeAccount?.id) { _, accountID in selectedAccount = accountID }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add:
                AudibleSignInView(model: model, addingAccount: true)
            case .reconnect:
                AudibleSignInView(model: model)
            case .importAccount:
                AudibleAccountImportView(model: model)
            case .rename(let account):
                RenameAccountView(model: model, account: account)
            case .widevine(let account):
                WidevineAccountView(model: model, account: account)
            case .android(let account, let separate):
                AudibleSignInView(model: model, addingAccount: separate, androidAccount: account)
            case .device(let account):
                AudibleDeviceView(model: model, account: account)
            }
        }
        .alert(tr("Remove Account?"), isPresented: $showingRemove, presenting: accountToRemove) { account in
            Button(tr("Cancel"), role: .cancel) { accountToRemove = nil }
                .appHelp(tr("Close this message and keep the account in DownAudible."))
            Button(tr("Remove Account"), role: .destructive) { removeAccount(account) }
                .appHelp(tr("Remove this account, its saved sign-in and its file matches from DownAudible."))
        } message: { account in
            Text(tr("This removes {0} from DownAudible and clears its saved sign-in.", account.name))
        }
    }

    private var account: SavedAudibleAccount? {
        model.accounts.first { $0.id == selectedAccount }
    }

    @ViewBuilder
    private func accountActions(_ account: SavedAudibleAccount) -> some View {
        if model.activeAccount?.id == account.id {
            if !model.signedIn {
                Button(tr("Sign In…")) { sheet = .reconnect }
                    .keyboardShortcut("s", modifiers: [.control, .shift])
                    .disabled(!model.canSwitchAccounts)
                    .appHelp(tr("Choose a sign-in method for this account."))
            } else {
                Button(tr("Sign Out"), action: model.signOut)
                    .keyboardShortcut("q", modifiers: [.control, .shift])
                    .disabled(!model.canRemoveAccounts)
                    .appHelp(tr("Clear this account’s saved sign-in. You can sign in to the same profile later."))
            }
        } else {
            Button(tr("Switch to This Account")) { switchAccount(to: account) }
                .keyboardShortcut("s", modifiers: [.control, .shift])
                .disabled(!model.canSwitchAccounts)
                .appHelp(tr("Make this account active and load its library."))
        }
        Button(tr("Rename…"), systemImage: "pencil") { sheet = .rename(account) }
            .keyboardShortcut("n", modifiers: [.control, .shift])
            .disabled(!model.canSwitchAccounts)
            .appHelp(tr("Change the name shown for this account in DownAudible."))
        Button(tr("Widevine Stereo…")) { sheet = .widevine(account) }
            .appHelp(tr("Review the provider and manage Widevine for this Audible account."))
            .disabled(!model.canSwitchAccounts || model.isTransferring)
        let canChange = model.canChangeAndroidSignIn(for: account)
        Button(tr("Reconnect as Android (Advanced)…")) { sheet = .android(account, separate: false) }
            .disabled(!canChange)
            .appHelp(tr("Register the same Audible account as Android while keeping this profile and its file matches."))
        Button(tr("Add Separate Android Profile (Advanced)…")) { sheet = .android(account, separate: true) }
            .disabled(!canChange)
            .appHelp(tr("Sign in to the same Audible account to add a separate profile with its own saved sign-in and file matches."))
        Button(tr("Deregister This Device…")) { sheet = .device(account) }
            .disabled(!canChange)
            .appHelp(tr("Review this profile’s saved device and choose whether to deregister it with Audible."))
        Button(tr("Remove Account…"), role: .destructive) {
            accountToRemove = account
            showingRemove = true
        }
        .keyboardShortcut(.delete, modifiers: [.control, .shift])
        .disabled(!model.canRemoveAccounts)
        .appHelp(tr("Review removal of this account and its saved sign-in from DownAudible."))
    }

    private func switchAccount(to account: SavedAudibleAccount) {
        issue = nil
        Task {
            await model.switchAccount(to: account)
            issue = model.notice
            model.notice = nil
        }
    }

    private func removeAccount(_ account: SavedAudibleAccount) {
        issue = nil
        accountToRemove = nil
        Task {
            await model.removeAccount(account)
            issue = model.notice
            model.notice = nil
        }
    }
}

struct WidevineAccountView: View {
    @Environment(\.dismiss) private var dismiss
    let model: WorkspaceModel
    let account: SavedAudibleAccount
    @State private var busy = false
    @State private var error = ""

    private var enabled: Bool { account.widevineEnabled == true }
    private let links = [
        (tr("CDM provisioning server"), "https://ollj0gz40d.execute-api.us-west-2.amazonaws.com/default/AudibleCdm"),
        (tr("Michael Bucari’s provisioning documentation"), "https://github.com/mkb79/audible-cli/issues/155#issuecomment-2788239962"),
        (tr("Provider data storage"), "https://github.com/mkb79/audible-cli/issues/155#issuecomment-2788472372"),
        (tr("pywidevine repository"), "https://github.com/devine-dl/pywidevine"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Widevine Stereo").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("\(account.name) · \(enabled ? tr("Enabled") : tr("Off"))")
            Text(tr("Use Android Browser (Advanced) or import a compatible Android sign-in. Widevine stereo works with AAX with fallback."))
                .fixedSize(horizontal: false, vertical: true)
            Text(tr("The first time you enable Widevine for a sign-in, DownAudible sends a signed Audible account-information request, including its ADP token, to Michael Bucari’s third-party server. The server uses it to provision a CDM and keeps a hashed account identifier. DownAudible saves the CDM in Keychain and reuses it for future downloads."))
                .fixedSize(horizontal: false, vertical: true)
            ForEach(links.indices, id: \.self) { index in
                if let url = URL(string: links[index].1) { Link(links[index].0, destination: url) }
            }
            if busy { ProgressView(tr("Preparing Widevine…")).controlSize(.small) }
            if !error.isEmpty { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(enabled ? tr("Turn Off Widevine") : tr("Enable Widevine")) { changeSetting() }
            }
            .disabled(busy)
        }
        .padding(24)
        .frame(width: 540)
        .interactiveDismissDisabled(busy)
    }

    private func changeSetting() {
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await model.setWidevine(enabled: !enabled, for: account)
                dismiss()
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }
}

private struct RenameAccountView: View {
    @Environment(\.dismiss) private var dismiss
    let model: WorkspaceModel
    let account: SavedAudibleAccount
    @State private var name: String

    init(model: WorkspaceModel, account: SavedAudibleAccount) {
        self.model = model
        self.account = account
        _name = State(initialValue: account.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Rename Account"))
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            TextField(tr("Account name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .appHelp(tr("Enter the name you want to see in the account switcher."))
            HStack {
                Spacer()
                Button(tr("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appHelp(tr("Close this sheet and keep the current account name."))
                Button(tr("Save")) {
                    model.renameAccount(account, to: trimmedName)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty || trimmedName == account.name)
                .appHelp(tr("Use this name for the account in DownAudible."))
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}
