import Foundation

/// The four kinds of clutter the Overview adds up, in sidebar order.
public enum CleanupGroup: String, CaseIterable, Identifiable, Sendable {
    case caches
    case aiTools
    case projects
    case installers

    public var id: String { rawValue }

    public var section: AppSection {
        switch self {
        case .caches: return .caches
        case .aiTools: return .aiTools
        case .projects: return .projects
        case .installers: return .installers
        }
    }
}

/// Something that can be deleted, before its identity on disk is captured.
public struct DeletionEntry: Hashable, Sendable {
    public let path: String
    public let sizeBytes: UInt64
    public let modeOverride: DeletionMode?
    public let activityGuard: ActivityGuard?

    public init(path: String, sizeBytes: UInt64, modeOverride: DeletionMode? = nil, activityGuard: ActivityGuard? = nil) {
        self.path = (path as NSString).standardizingPath
        self.sizeBytes = sizeBytes
        self.modeOverride = modeOverride
        self.activityGuard = activityGuard
    }

    /// Captures the identity on disk now, so create it at the moment the user asks to delete.
    public func request() -> DeletionRequestItem {
        DeletionRequestItem(
            path: path,
            expectedSizeBytes: sizeBytes,
            modeOverride: modeOverride,
            activityGuard: activityGuard
        )
    }
}

/// A set of standardized paths that also covers everything below them.
public struct PathCoverage: Sendable {
    private var paths: Set<String>

    public init(_ paths: Set<String> = []) {
        self.paths = paths
    }

    public mutating func insert(_ path: String) {
        paths.insert((path as NSString).standardizingPath)
    }

    public func covers(_ path: String) -> Bool {
        guard !paths.isEmpty else { return false }
        var current = (path as NSString).standardizingPath
        while true {
            if paths.contains(current) { return true }
            let parent = (current as NSString).deletingLastPathComponent
            if parent.isEmpty || parent == current { return false }
            current = parent
        }
    }
}

extension Sequence where Element == DeletionEntry {
    /// Keeps each path once and drops anything inside a folder that is already listed.
    public func withoutOverlaps() -> [DeletionEntry] {
        var covered = PathCoverage()
        return keepingUncovered(by: &covered)
    }

    fileprivate func keepingUncovered(by covered: inout PathCoverage) -> [DeletionEntry] {
        // A folder has to be seen before what is inside it. For the same path, the guarded entry wins.
        sorted {
            ($0.path.count, $0.activityGuard == nil ? 1 : 0) < ($1.path.count, $1.activityGuard == nil ? 1 : 0)
        }.filter { entry in
            guard !covered.covers(entry.path) else { return false }
            covered.insert(entry.path)
            return true
        }
    }

    public var totalBytes: UInt64 { reduce(0) { $0 + $1.sizeBytes } }
}

extension CleanupCandidate {
    public var deletionEntry: DeletionEntry {
        DeletionEntry(path: path, sizeBytes: sizeBytes, modeOverride: category == .trash ? .permanent : nil)
    }
}

extension PurgeArtifactCandidate {
    public var deletionEntry: DeletionEntry { DeletionEntry(path: artifactPath, sizeBytes: sizeBytes) }
}

extension InstallerArtifactItem {
    public var deletionEntry: DeletionEntry { DeletionEntry(path: path, sizeBytes: sizeBytes) }
}

/// Adds up what is selected on the four clean-up screens. Every path is counted, and deleted, once.
public struct CleanupOverview: Sendable {
    /// What one group would remove.
    public struct Selection: Sendable {
        public fileprivate(set) var isIncluded = true
        /// Bytes this group adds, after dropping paths another group already covers.
        public fileprivate(set) var bytes: UInt64 = 0
        public fileprivate(set) var foundCount = 0
        /// True even when every selected path is already counted in another group.
        public fileprivate(set) var hasSelection = false
        fileprivate var entries: [DeletionEntry] = []
    }

    private var selections: [CleanupGroup: Selection] = [:]

    /// `excluded` groups keep their selection but take no part in the total or the deletion.
    public init(
        clean: [CleanupCandidate],
        ai: [AICareItem],
        projects: [PurgeArtifactCandidate],
        installers: [InstallerArtifactItem],
        excluded: Set<CleanupGroup> = []
    ) {
        // The Trash is emptied on its own, after a separate confirmation.
        let caches = clean.filter { $0.category != .trash }
        let found: [CleanupGroup: (count: Int, selected: [DeletionEntry])] = [
            .caches: (caches.count, caches.filter(\.isSelected).map(\.deletionEntry)),
            .aiTools: (ai.count, ai.filter(\.isSelected).flatMap(\.deletionEntries)),
            .projects: (projects.count, projects.filter(\.isSelected).map(\.deletionEntry)),
            .installers: (installers.count, installers.filter(\.isSelected).map(\.deletionEntry))
        ]

        let included = CleanupGroup.allCases.filter { !excluded.contains($0) }
        for groups in [included, CleanupGroup.allCases.filter(excluded.contains)] {
            // Groups are compared together, because a folder in one can hold a file listed in another.
            var covered = PathCoverage(Set(selections.values.flatMap { $0.entries.map(\.path) }))
            let kept = groups.flatMap { found[$0]?.selected ?? [] }.keepingUncovered(by: &covered)
            var unclaimed = Dictionary(uniqueKeysWithValues: kept.map { ($0.path, $0) })
            for group in groups {
                guard let (count, selected) = found[group] else { continue }
                let entries = selected.compactMap { unclaimed.removeValue(forKey: $0.path) }
                selections[group] = Selection(
                    isIncluded: !excluded.contains(group),
                    bytes: entries.totalBytes,
                    foundCount: count,
                    hasSelection: !selected.isEmpty,
                    entries: entries
                )
            }
        }
    }

    public subscript(group: CleanupGroup) -> Selection { selections[group] ?? Selection() }

    public var totalBytes: UInt64 {
        selections.values.filter(\.isIncluded).reduce(0) { $0 + $1.bytes }
    }

    public var hasSelection: Bool {
        selections.values.contains { $0.isIncluded && $0.hasSelection }
    }

    public var entries: [DeletionEntry] {
        CleanupGroup.allCases.filter { self[$0].isIncluded }.flatMap { self[$0].entries }
    }

    /// Groups that took part in this cleanup and have nothing selected left `now`.
    public func clearedGroups(now: CleanupOverview) -> Set<CleanupGroup> {
        Set(CleanupGroup.allCases.filter { self[$0].isIncluded && self[$0].hasSelection && !now[$0].hasSelection })
    }

    /// Side of a box relative to the largest one. The floor keeps every cat's face readable.
    public static func boxScale(bytes: UInt64, largest: UInt64) -> Double {
        guard largest > 0 else { return minimumBoxScale }
        return min(1, max(minimumBoxScale, (Double(bytes) / Double(largest)).squareRoot()))
    }

    public static let minimumBoxScale = 0.55
}
