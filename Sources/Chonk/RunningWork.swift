import SwiftUI
import AppKit
import ChonkCore

/// How far a job with several steps has come.
struct WorkStep: Equatable {
    let current: Int
    let total: Int
}

/// Something that removes files, changes apps or repairs macOS, and is running now. Only one runs at a time, so
/// a second click or another screen can't start work on the same files.
struct RunningCleanup {
    let operation: String
    let paths: Set<String>
    var step: WorkStep?
}

extension AppState {
    /// What a button says while its work runs, such as "Working… 2 of 5".
    static func workTitle(_ verb: String, _ step: WorkStep?) -> String {
        guard let step, step.total > 1 else { return "\(verb)…" }
        return "\(verb)… \(step.current) of \(step.total)"
    }

    /// Brings progress to the main thread, at most about a hundred times per job.
    static func onMain(_ update: @escaping @MainActor (WorkStep) -> Void) -> ProgressHandler {
        { current, total in
            guard (current - 1).isMultiple(of: max(1, total / 100)) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { update(WorkStep(current: current, total: total)) }
            }
        }
    }

    // MARK: Cleanups

    public var isDeleting: Bool { runningCleanup != nil }

    var cleanupTitle: String { Self.workTitle("Working", runningCleanup?.step) }

    /// Returns false, and says why, when something is still running.
    func beginCleanup(_ operation: String, paths: some Sequence<String>) -> Bool {
        guard !isDeleting else {
            postBanner("Chonk is still busy with something else.")
            return false
        }
        runningCleanup = RunningCleanup(operation: operation, paths: Set(paths))
        return true
    }

    func endCleanup() {
        runningCleanup = nil
    }

    var cleanupProgress: ProgressHandler {
        Self.onMain { [weak self] in self?.runningCleanup?.step = $0 }
    }

    // MARK: Updates and startup items

    private static func updateOperation(_ item: OutdatedSoftwareItem) -> String { "update:\(item.id)" }

    func isUpdating(_ item: OutdatedSoftwareItem) -> Bool {
        runningCleanup?.operation == Self.updateOperation(item)
    }

    /// Shares the lock with cleanups, so an app can't be slimmed or removed while it is being replaced.
    func updateSoftware(_ item: OutdatedSoftwareItem) {
        guard beginCleanup(Self.updateOperation(item), paths: []) else { return }
        Task {
            defer { endCleanup() }
            let result = await Task.detached(priority: .userInitiated) { SoftwareService().runSoftwareUpdate(item) }.value
            if result.success { outdatedSoftware.removeAll { $0.id == item.id } }
            postBanner(result.message)
        }
    }

    func toggleStartupItem(_ item: StartupItemInfo) {
        // A scan that is still running would bring the old state back.
        guard changingStartupItemID == nil, !isScanningApps else { return }
        changingStartupItemID = item.id
        Task {
            let (result, items) = await Task.detached(priority: .userInitiated) {
                let service = SoftwareService()
                return (service.setUserAgentLoaded(item, shouldLoad: !item.isLoaded), service.scanStartupItems())
            }.value
            startupItems = items
            changingStartupItemID = nil
            postBanner(result.message)
        }
    }

    // MARK: Wi-Fi

    func toggleWiFiLowLatency() {
        guard !isChangingWiFi else { return }
        isChangingWiFi = true
        Task {
            let result = await utilities.setWiFiLowLatency(!utilities.wifiLowLatencyEnabled)
            isChangingWiFi = false
            postBanner(result.message)
            if quitsAfterWiFiChange { NSApp.terminate(nil) }
        }
    }

    /// The password dialog may still be open. Quitting now could pause AirDrop with nothing left to restore it,
    /// so Chonk quits as soon as the change is done. `.terminateLater` isn't used, because it can block the main
    /// queue that the change needs to finish.
    func shouldQuit() -> NSApplication.TerminateReply {
        guard isChangingWiFi else { return .terminateNow }
        quitsAfterWiFiChange = true
        postBanner("Chonk will quit when the Wi-Fi change is done.")
        return .terminateCancel
    }
}
