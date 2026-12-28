import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AudibleToolsView: View {
    private enum Pane: Hashable { case wishList, account }

    let client: AudibleClient
    let accountName: String

    @Environment(\.dismiss) private var dismiss
    @State private var pane = Pane.wishList

    #if HELP_SCREENSHOTS
    init(client: AudibleClient, accountName: String, showAccount: Bool = false) {
        self.client = client
        self.accountName = accountName
        _pane = State(initialValue: showAccount ? .account : .wishList)
    }
    #endif

    var body: some View {
        VStack(spacing: 12) {
            TabView(selection: $pane) {
                Tab(value: Pane.wishList) {
                    AudibleWishlistView(client: client)
                } label: {
                    Label(tr("Wish List"), systemImage: "bookmark")
                        .appHelp(tr("Browse and manage this account’s Audible wish list."))
                }
                Tab(value: Pane.account) {
                    AudibleAccountToolsView(client: client)
                } label: {
                    Label(tr("Account"), systemImage: "person.crop.circle")
                        .appHelp(tr("Show activation bytes and export an encrypted account file."))
                }
            }
            HStack {
                Label(accountName, systemImage: "person.crop.circle")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .appHelp(tr("These tools are using the {0} account.", accountName))
                Spacer()
                Button(tr("Done")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appHelp(tr("Close Audible Tools."))
            }
        }
        .padding(20)
        .frame(minWidth: 576, idealWidth: 720, minHeight: 400, idealHeight: 500)
    }
}

private struct AudibleAccountToolsView: View {
    let client: AudibleClient

    @State private var bytes: String?
    @State private var isCopied = false
    @State private var work: Task<Void, Never>?
    @State private var issue: String?
    @State private var showingExport = false
    @State private var didExport = false

    #if HELP_SCREENSHOTS
    init(client: AudibleClient) {
        self.client = client
        _bytes = State(initialValue: "00000000")
    }
    #endif

    var body: some View {
        Form {
            Section(tr("Activation Bytes")) {
                LabeledContent(tr("Activation bytes")) {
                    if let bytes {
                        Text(bytes)
                            .monospaced()
                            .textSelection(.enabled)
                            .appHelp(tr("Use these activation bytes to convert an AAX file downloaded by this account."))
                    } else {
                        Text(tr("Hidden"))
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    if bytes == nil {
                        Button(tr("Show"), systemImage: "eye") { load() }
                            .keyboardShortcut("h", modifiers: [.control, .shift])
                            .appHelp(tr("Display the activation bytes for this Audible account."))
                    } else {
                        Button(tr("Hide"), systemImage: "eye.slash") {
                            bytes = nil
                            isCopied = false
                        }
                        .keyboardShortcut("h", modifiers: [.control, .shift])
                        .appHelp(tr("Hide your activation bytes from view."))
                        Button(tr("Copy"), systemImage: "doc.on.doc", action: copyBytes)
                            .keyboardShortcut("c", modifiers: [.control, .shift])
                            .appHelp(tr("Copy the activation bytes to the clipboard for use with an AAX file."))
                    }
                    Button(tr("Reload from Audible"), systemImage: "arrow.clockwise") { load(refresh: true) }
                        .keyboardShortcut("l", modifiers: [.control, .shift])
                        .appHelp(tr("Ask Audible for fresh activation bytes for this account."))
                    if work != nil {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(tr("Getting activation bytes"))
                            .appHelp(tr("DownAudible is requesting the account’s activation bytes."))
                    }
                }
                .disabled(work != nil)
                if isCopied {
                    Label(tr("Copied"), systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                }
                if let issue {
                    Label(issue, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
            Section(tr("Account File")) {
                Button(tr("Export Encrypted Account File…"), systemImage: "lock.doc") {
                    showingExport = true
                    didExport = false
                }
                .keyboardShortcut("e", modifiers: [.control, .shift])
                .appHelp(tr("Save a password-protected account file that Audible CLI or DownAudible can import."))
                if didExport {
                    Label(tr("Account file saved."), systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Text(tr("Save a password-protected file for use with Audible CLI or another copy of DownAudible."))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingExport) {
            AudibleAuthExportView(client: client) { didExport = true }
        }
        .onDisappear {
            work?.cancel()
            bytes = nil
            isCopied = false
        }
    }

    private func load(refresh: Bool = false) {
        guard work == nil else { return }
        issue = nil
        isCopied = false
        work = Task {
            defer { work = nil }
            do {
                let value = try await client.activationBytes(refresh: refresh)
                try Task.checkCancellation()
                bytes = value
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    private func copyBytes() {
        guard let bytes else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        isCopied = clipboard.setString(bytes, forType: .string)
    }
}

private struct AudibleAuthExportView: View {
    let client: AudibleClient
    let didSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var work: Task<Void, Never>?
    @State private var issue: String?

    #if HELP_SCREENSHOTS
    init(client: AudibleClient, demoPassword: String = "", didSave: @escaping () -> Void) {
        self.client = client
        self.didSave = didSave
        _password = State(initialValue: demoPassword)
        _confirmation = State(initialValue: demoPassword)
    }
    #endif

    var body: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Form {
                Section(tr("Export Encrypted Account File")) {
                    SecureField(tr("Password"), text: $password)
                        .appHelp(tr("Set a password to protect the exported account file."))
                    SecureField(tr("Confirm password"), text: $confirmation)
                        .appHelp(tr("Enter the same password again."))
                    if !confirmation.isEmpty && password != confirmation {
                        Text(tr("The passwords don’t match."))
                            .foregroundStyle(.secondary)
                    }
                    Text(tr("Keep this file and its password private. Together, they can give access to your Audible account."))
                        .foregroundStyle(.secondary)
                    if let issue {
                        Text(issue)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(work != nil)
            HStack {
                if work != nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(tr("Encrypting account file"))
                        .appHelp(tr("DownAudible is saving the encrypted account file."))
                }
                Spacer()
                Button(tr("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .appHelp(tr("Close this sheet and discard the password you entered."))
                Button(tr("Save Encrypted File…")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || password != confirmation || work != nil)
                    .appHelp(tr("Choose where to save this password-protected account file."))
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 460)
        .onDisappear {
            work?.cancel()
            password = ""
            confirmation = ""
        }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "audible-auth.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let suppliedPassword = password
        password = ""
        confirmation = ""
        issue = nil
        work = Task {
            defer { work = nil }
            do {
                try await client.exportEncryptedAuthFile(to: destination, password: suppliedPassword)
                try Task.checkCancellation()
                didSave()
                dismiss()
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}

#if HELP_SCREENSHOTS
@MainActor func demoAudibleAuthExport(client: AudibleClient) -> some View {
    AudibleAuthExportView(client: client, demoPassword: "password12345") {}
}
#endif
