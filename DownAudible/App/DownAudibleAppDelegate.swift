import AppKit
import Sparkle

@MainActor
final class DownAudibleAppDelegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    var didStartInBackground = false

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.setActivationPolicy(.regular)
        sender.unhide(nil)
        return true
    }

    weak var model: WorkspaceModel?
    private(set) lazy var softwareUpdater = SoftwareUpdater(delegate: self)
    private var awaitingTransfers = false
    private var rejectPostponedUpdate = false
    private var transferNotificationTask: Task<Void, Never>?

    func applicationWillFinishLaunching(_ notification: Notification) {
        _ = TransferNotifications.shared
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        softwareUpdater.start()
    }

    func observeTransferNotifications(openWorkspace: @escaping @MainActor () -> Void) {
        guard transferNotificationTask == nil else { return }
        let requests = TransferNotifications.shared.openRequests
        transferNotificationTask = Task { [weak self] in
            for await ids in requests {
                guard let self else { return }
                model?.showNotifiedTransfers(ids)
                openWorkspace()
            }
        }
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        UserDefaults.standard.bool(forKey: "HasFinishedOnboarding")
    }

    func updater(
        _ updater: SPUUpdater,
        shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard let model, model.isTransferring || model.hasPendingQueueWrite || model.hasLibraryChanges else { return false }
        Task {
            let canInstall = await saveQueueBeforeUpdating(model)
            // Sparkle rechecks permission to relaunch when this continuation runs.
            rejectPostponedUpdate = !canInstall
            installHandler()
            rejectPostponedUpdate = false
        }
        return true
    }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { !rejectPostponedUpdate }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model?.maintenanceBusy == true { return .terminateCancel }
        if awaitingTransfers { return .terminateLater }
        guard let model, model.isTransferring || model.hasPendingQueueWrite || model.hasLibraryChanges else { return .terminateNow }

        if model.isTransferring {
            guard Self.transferQuitAlert().runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }

        awaitingTransfers = true
        Task {
            let canQuit = await saveQueueBeforeQuit(model)
            if !canQuit { model.resumeAfterCancelledQuit() }
            awaitingTransfers = false
            sender.reply(toApplicationShouldTerminate: canQuit)
        }
        return .terminateLater
    }

    static func transferQuitAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = tr("Quit DownAudible?")
        alert.informativeText = tr("Transfers are in progress. Quitting stops the batch and keeps any partial downloads for next time.")
        alert.addButton(withTitle: tr("Keep DownAudible Open"))
        alert.addButton(withTitle: tr("Quit and Save Progress"))
        return alert
    }

    private func saveQueueBeforeQuit(_ model: WorkspaceModel) async -> Bool {
        while true {
            do {
                try await model.cancelAndSaveTransfersForQuit()
                return true
            } catch {
                switch Self.queueSaveFailureAlert(error, quitting: true).runModal() {
                case .alertSecondButtonReturn: continue
                case .alertThirdButtonReturn: return true
                default: return false
                }
            }
        }
    }

    private func saveQueueBeforeUpdating(_ model: WorkspaceModel) async -> Bool {
        while true {
            do {
                try await model.waitForTransfersBeforeUpdating()
                return true
            } catch {
                guard Self.queueSaveFailureAlert(error, quitting: false).runModal() == .alertSecondButtonReturn else { return false }
            }
        }
    }

    static func queueSaveFailureAlert(_ error: any Error, quitting: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = tr("Couldn’t save the transfer queue")
        if quitting {
            alert.informativeText = tr("{0} If you quit now, DownAudible may lose changes to the queue. Partial download files are still on disk.", error.localizedDescription)
        } else {
            alert.informativeText = tr("{0} DownAudible needs to save the queue before installing the update.", error.localizedDescription)
        }
        alert.addButton(withTitle: tr("Keep DownAudible Open"))
        alert.addButton(withTitle: tr("Try Saving Again"))
        if quitting { alert.addButton(withTitle: tr("Quit Without Saving")).hasDestructiveAction = true }
        return alert
    }
}
