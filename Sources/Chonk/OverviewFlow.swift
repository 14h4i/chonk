import SwiftUI
import ChonkCore

public enum GroupScanState: Equatable, Sendable {
    case notScanned
    case scanning
    case done
    case failed(String)
}

/// What has been cleaned since the last scan.
public struct CleanupOutcome: Equatable, Sendable {
    public var bytesInTrash: UInt64 = 0
    public var bytesFreed: UInt64 = 0
    /// Groups whose selected items are all gone, so their boxes lie flat.
    public var cleared: Set<CleanupGroup> = []
}

public enum OverviewPhase: Equatable {
    case notScanned
    case scanning(done: Int)
    case readyToClean
    case cleaned(CleanupOutcome)
    /// Some groups could not be checked and the others have nothing selected.
    case incomplete
    /// There are items, but none is selected.
    case needsReview
    case empty
}

extension CleanupGroup {
    /// The name written to the operation log. Existing logs use these, so they stay as they are.
    fileprivate var operationName: String {
        switch self {
        case .caches: return "clean"
        case .aiTools: return "ai-care"
        case .projects: return "purge"
        case .installers: return "installer"
        }
    }
}

// MARK: - Scanning

extension AppState {
    func scanState(_ group: CleanupGroup) -> GroupScanState { groupScans[group] ?? .notScanned }

    /// Checks all four groups at once. One that fails does not hold up the others.
    func runOverviewScan() {
        cleanupOutcome = nil
        for group in CleanupGroup.allCases { runScan(group, announce: false) }
    }

    /// `announce` is off when the Overview already shows the result.
    func runScan(_ group: CleanupGroup, announce: Bool = true) {
        guard scanState(group) != .scanning else { return }
        groupScans[group] = .scanning
        cleanupOutcome?.cleared.remove(group)
        let store = whitelistStore, window = aiRetentionWindow, roots = purgeRoots
        Task {
            do {
                switch group {
                case .caches:
                    (cleanCandidates, manageSeparatelyItems) = try await Self.inBackground {
                        let scanner = CleanScanner(whitelistStore: store)
                        return (try scanner.scanAllCategories(), scanner.scanManageSeparatelyItems())
                    }
                case .aiTools:
                    aiCareItems = try await Self.inBackground {
                        try AICareScanner(whitelistStore: store).scan(retentionWindow: window)
                    }
                case .projects:
                    purgeCandidates = try await Self.inBackground {
                        try PurgeScanner(whitelistStore: store).scan(roots: roots)
                    }
                case .installers:
                    installerItems = try await Self.inBackground { InstallerScanner().scan() }
                }
                groupScans[group] = .done
                if announce {
                    let count = foundCount(in: group)
                    postBanner("\(group.section.rawValue): found \(count) \(count == 1 ? "item" : "items").")
                }
            } catch {
                groupScans[group] = .failed(error.localizedDescription)
            }
        }
    }

    private static func inBackground<Output: Sendable>(
        _ work: @escaping @Sendable () throws -> Output
    ) async throws -> Output {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }

    func foundCount(in group: CleanupGroup) -> Int {
        switch group {
        case .caches: return cleanCandidates.count
        case .aiTools: return aiCareItems.count
        case .projects: return purgeCandidates.count
        case .installers: return installerItems.count
        }
    }
}

// MARK: - Totals

extension AppState {
    /// Only groups that were checked count, so a failed scan cannot add stale items to the total.
    var overview: CleanupOverview {
        overview(leavingOut: groupsLeftOut.union(CleanupGroup.allCases.filter { scanState($0) != .done }))
    }

    private func overview(leavingOut excluded: Set<CleanupGroup>) -> CleanupOverview {
        CleanupOverview(
            clean: cleanCandidates,
            ai: aiCareItems,
            projects: purgeCandidates,
            installers: installerItems,
            excluded: excluded
        )
    }

    func overviewPhase(_ overview: CleanupOverview) -> OverviewPhase {
        let states = CleanupGroup.allCases.map(scanState)
        if states.contains(.scanning) { return .scanning(done: states.filter { $0 != .scanning && $0 != .notScanned }.count) }
        if states.contains(.notScanned) { return .notScanned }
        if overview.hasSelection { return .readyToClean }
        if let cleanupOutcome { return .cleaned(cleanupOutcome) }
        if states.contains(where: { $0 != .done }) { return .incomplete }
        return CleanupGroup.allCases.allSatisfy { overview[$0].foundCount == 0 } ? .empty : .needsReview
    }

    func takesPart(_ group: CleanupGroup) -> Binding<Bool> {
        Binding(
            get: { !self.groupsLeftOut.contains(group) },
            set: { takesPart in
                if takesPart { self.groupsLeftOut.remove(group) } else { self.groupsLeftOut.insert(group) }
            }
        )
    }

    /// What the group's own screen would remove. Unlike the Overview, Caches can include the Trash here.
    func selectedEntries(in group: CleanupGroup) -> [DeletionEntry] {
        let entries: [DeletionEntry] = switch group {
        case .caches: cleanCandidates.filter(\.isSelected).map(\.deletionEntry)
        case .aiTools: aiCareItems.filter(\.isSelected).flatMap(\.deletionEntries)
        case .projects: purgeCandidates.filter(\.isSelected).map(\.deletionEntry)
        case .installers: installerItems.filter(\.isSelected).map(\.deletionEntry)
        }
        return entries.withoutOverlaps()
    }
}

// MARK: - Cleaning

extension AppState {
    func cleanOverview() {
        clean(overview.entries, operation: "overview", before: overview)
    }

    func clean(_ group: CleanupGroup) {
        let others = Set(CleanupGroup.allCases).subtracting([group])
        clean(selectedEntries(in: group), operation: group.operationName, before: overview(leavingOut: others))
    }

    private func clean(_ entries: [DeletionEntry], operation: String, before: CleanupOverview) {
        requestDeletion(operation: operation, items: entries.map { $0.request() }, mode: cleanDeletionMode) { result in
            self.record(result, before: before)
        }
    }

    private func record(_ result: DeletionBatchResult, before: CleanupOverview?) {
        cleanCandidates.removeAll { result.gone.covers($0.path) }
        aiCareItems = aiCareItems.compactMap { $0.removing(result.gone) }
        purgeCandidates.removeAll { result.gone.covers($0.artifactPath) }
        installerItems.removeAll { result.gone.covers($0.path) }

        var outcome = cleanupOutcome ?? CleanupOutcome()
        if result.gone.covers(Self.trashPath) { outcome.bytesInTrash = 0 }
        outcome.bytesInTrash += result.bytesMovedToTrash
        outcome.bytesFreed += result.bytesFreed
        if let before { outcome.cleared.formUnion(before.clearedGroups(now: overview)) }
        // After an attempt that removed nothing, the Overview has nothing to report.
        if outcome != CleanupOutcome() { cleanupOutcome = outcome }
    }

    private static let trashPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path

    /// Empties everything in the Trash, including what was there before Chonk ran.
    func emptyTrash() {
        guard !isMeasuringTrash, !isDeleting else { return }
        isMeasuringTrash = true
        let trash = Self.trashPath
        Task {
            let bytes = await Task.detached(priority: .userInitiated) { DiskMeasurement.measurePath(trash).sizeBytes }.value
            isMeasuringTrash = false
            let size = bytes > 0 ? " (\(ChonkFormat.bytes(bytes)))" : ""
            requestDeletion(
                operation: "empty-trash",
                items: [DeletionEntry(path: trash, sizeBytes: bytes, modeOverride: .permanent).request()],
                mode: .permanent,
                confirmation: DeletionConfirmation.Wording(
                    title: "Empty Trash?",
                    message: "Everything in Trash\(size) will be deleted, including items you put there before. You can’t undo this.",
                    button: "Empty Trash"
                )
            ) { result in
                self.record(result, before: nil)
            }
        }
    }
}
