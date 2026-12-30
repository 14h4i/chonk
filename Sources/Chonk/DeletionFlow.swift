import SwiftUI
import AppKit
import ChonkCore

/// A permanent deletion waiting for the user's yes.
public struct DeletionConfirmation: Identifiable {
    struct Wording {
        var title = "Delete permanently?"
        var message: String
        var button = "Delete Permanently"
    }

    public let id = UUID()
    let wording: Wording
    let proceed: @MainActor () -> Void
}

/// A finished batch that left something behind, with what is needed to try those items another way.
public struct DeletionReport: Identifiable {
    public let id = UUID()
    public let result: DeletionBatchResult
    let onFinished: @MainActor (DeletionBatchResult) -> Void

    func failures(_ kinds: DeletionSkipKind...) -> [DeletionFailure] {
        result.notableFailures.filter { kinds.contains($0.kind) }
    }
}

extension AppState {
    /// Single entry point for every deletion started from the UI.
    /// `onFinished` runs after every real attempt, including retries, and never for a dry run.
    /// `confirmation` replaces the standard wording shown before a permanent deletion.
    func requestDeletion(
        operation: String,
        items: [DeletionRequestItem],
        mode: DeletionMode,
        confirmation: DeletionConfirmation.Wording? = nil,
        onFinished: @escaping @MainActor (DeletionBatchResult) -> Void
    ) {
        guard !items.isEmpty else { return }
        let permanent = items.filter { ($0.modeOverride ?? mode) == .permanent }
        if dryRunMode || permanent.isEmpty {
            runDeletion(operation: operation, items: items, mode: mode, privilege: .currentUser, onFinished: onFinished)
            return
        }
        let size = ChonkFormat.bytes(permanent.reduce(0) { $0 + $1.expectedSizeBytes })
        let names = permanent.prefix(4).map { ($0.path as NSString).lastPathComponent }.joined(separator: ", ")
        let more = permanent.count > 4 ? " and \(permanent.count - 4) more" : ""
        let standard = DeletionConfirmation.Wording(
            message: "\(names)\(more) (\(size)) will be deleted immediately. You can’t undo this."
        )
        pendingConfirmation = DeletionConfirmation(wording: confirmation ?? standard) { [weak self] in
            self?.runDeletion(operation: operation, items: items, mode: mode, privilege: .currentUser, onFinished: onFinished)
        }
    }

    func retryAsAdministrator(_ report: DeletionReport) {
        runDeletion(
            operation: report.result.operation,
            items: report.failures(.needsAdministrator).map(\.item),
            mode: report.result.deletionMode,
            privilege: .administrator,
            onFinished: report.onFinished
        )
    }

    func retryPermanently(_ report: DeletionReport) {
        runDeletion(
            operation: report.result.operation,
            items: report.failures(.noSpace, .failed).map { $0.item.deletingPermanently() },
            mode: .permanent,
            privilege: .currentUser,
            onFinished: report.onFinished
        )
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private func runDeletion(
        operation: String,
        items: [DeletionRequestItem],
        mode: DeletionMode,
        privilege: DeletionPrivilege,
        onFinished: @escaping @MainActor (DeletionBatchResult) -> Void
    ) {
        guard !items.isEmpty, beginCleanup(operation, paths: items.map(\.path)) else { return }
        let executor = FileDeletionExecutor(whitelistStore: whitelistStore, logger: logger)
        let isDry = dryRunMode
        let onProgress = cleanupProgress

        Task {
            defer { endCleanup() }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try executor.execute(
                        operation: operation, items: items, mode: mode,
                        dryRun: isDry, privilege: privilege, onProgress: onProgress
                    )
                }.value
                if !isDry { onFinished(result) }
                postBanner("\(isDry ? "Dry run: " : "")\(result.summary)")
                if !isDry && !result.notableFailures.isEmpty {
                    deletionReport = DeletionReport(result: result, onFinished: onFinished)
                }
            } catch {
                postBanner(error.localizedDescription)
            }
        }
    }
}

// MARK: - Selection

/// Rows whose checkbox lives in an `AppState` array.
public protocol SelectableItem: Identifiable where ID: Sendable {
    var isSelected: Bool { get set }
}

extension CleanupCandidate: SelectableItem {}
extension AICareItem: SelectableItem {}
extension PurgeArtifactCandidate: SelectableItem {}
extension InstallerArtifactItem: SelectableItem {}
extension UniversalSlimCandidate: SelectableItem {}
extension OptimizeTaskItem: SelectableItem {}
extension AppAssociatedItem: SelectableItem {}

extension AppState {
    /// Finds the row by ID on every access. SwiftUI can still evaluate a row after its item was removed,
    /// so an index captured earlier may already be out of range.
    func selection<Item: SelectableItem>(
        _ list: ReferenceWritableKeyPath<AppState, [Item]>,
        _ id: Item.ID
    ) -> Binding<Bool> {
        Binding(
            get: { self[keyPath: list].first { $0.id == id }?.isSelected ?? false },
            set: { newValue in
                guard let index = self[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
                self[keyPath: list][index].isSelected = newValue
            }
        )
    }

    func associatedItemSelection(appID: InstalledAppInfo.ID, itemID: AppAssociatedItem.ID) -> Binding<Bool> {
        Binding(
            get: {
                self.installedApps.first { $0.id == appID }?
                    .associatedItems.first { $0.id == itemID }?.isSelected ?? false
            },
            set: { newValue in
                guard let app = self.installedApps.firstIndex(where: { $0.id == appID }),
                      let item = self.installedApps[app].associatedItems.firstIndex(where: { $0.id == itemID }) else { return }
                self.installedApps[app].associatedItems[item].isSelected = newValue
            }
        )
    }
}
