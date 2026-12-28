import AppKit
import SwiftUI

struct OnboardingView: View {
    enum Destination {
        case app, manual
    }

    private enum Page: Equatable {
        case welcome, settings(SettingsPane), finish

        static var order: [Self] {
            [.welcome] + SettingsPane.allCases.map(Self.settings) + [.finish]
        }
    }

    @Bindable var model: WorkspaceModel
    let softwareUpdater: SoftwareUpdater
    let finish: (Destination) -> Void

    @State private var history: [Page] = [.welcome]

    #if HELP_SCREENSHOTS
    init(model: WorkspaceModel, softwareUpdater: SoftwareUpdater, pane: SettingsPane? = nil,
         finished: Bool = false, finish: @escaping (Destination) -> Void) {
        self.model = model
        self.softwareUpdater = softwareUpdater
        self.finish = finish
        if let pane { _history = State(initialValue: [.welcome, .settings(pane)]) }
        if finished { _history = State(initialValue: [.welcome, .finish]) }
    }
    #endif

    var body: some View {
        VStack(spacing: 0) {
            switch page {
            case .welcome:
                overview(tr("Welcome to DownAudible")) {
                    Text(tr("Connect your Audible account, then choose where to save your books and how to download and convert them."))
                    Text(tr("You can adjust these choices at any time in Settings."))
                }
            case .settings(let pane):
                settings(pane)
            case .finish:
                overview(tr("You’re Ready to Go")) {
                    Text(LocalizedStringKey(tr("Choose **View DownAudible Help** to read the guide now. You can open it later from **Help > DownAudible Help** in the menu bar.")))
                }
            }

            Divider()
            controls
                .padding(16)
        }
        .frame(minWidth: 520, idealWidth: 640, minHeight: 360, idealHeight: 540)
        .interactiveDismissDisabled()
        .sheet(item: $model.audioImport) { request in
            AudioImportView(model: model, request: request)
        }
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message))
        }
    }

    private var page: Page {
        history.last ?? .welcome
    }

    private func overview(_ title: String, @ViewBuilder message: () -> some View) -> some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 80, height: 80)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 8, content: message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func settings(_ pane: SettingsPane) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Label(pane.title, systemImage: pane.systemImage)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                let current = (SettingsPane.allCases.firstIndex(of: pane) ?? 0) + 1
                ProgressView(value: Double(current), total: Double(SettingsPane.allCases.count)) {
                    Text(tr("Step {0} of {1}", current, SettingsPane.allCases.count))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .progressViewStyle(.linear)
                .frame(width: 100)
                .appHelp(tr("Shows which step of the setup assistant you are on."))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            pane.content(for: model, softwareUpdater: softwareUpdater)
                .id(pane)
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if page != .welcome {
                Button(tr("Back")) { history.removeLast() }
                    .keyboardShortcut("b", modifiers: [.control, .shift])
                    .appHelp(tr("Go back to the previous setup step."))
            }
            Spacer()
            switch page {
            case .welcome:
                Button(tr("Skip Setup")) { history.append(.finish) }
                    .keyboardShortcut("p", modifiers: [.control, .shift])
                    .appHelp(tr("Go straight to the last setup page."))
                Button(tr("Continue"), action: advance)
                    .keyboardShortcut(.defaultAction)
                    .appHelp(tr("Start setup with the first settings page."))
            case .settings(let pane):
                Button(tr("Skip Configuration")) { history.append(.finish) }
                    .keyboardShortcut("p", modifiers: [.control, .shift])
                    .appHelp(tr("Finish setup using the settings chosen so far."))
                Button(
                    pane == .accounts && !model.signedIn ? tr("Continue Without an Account") : tr("Continue"),
                    action: advance
                )
                .keyboardShortcut(.defaultAction)
                .appHelp(tr("Continue to the next setup step."))
            case .finish:
                Button(tr("View DownAudible Help")) { finish(.manual) }
                    .keyboardShortcut("m", modifiers: [.control, .shift])
                    .appHelp(tr("Finish setup and open DownAudible Help."))
                Button(tr("Open DownAudible")) { finish(.app) }
                    .keyboardShortcut(.defaultAction)
                    .appHelp(tr("Finish setup and open the main window."))
            }
        }
    }

    private func advance() {
        let order = Page.order
        guard let index = order.firstIndex(of: page), index + 1 < order.count else { return }
        history.append(order[index + 1])
    }
}
