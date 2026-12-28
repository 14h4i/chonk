import Foundation

public enum RiskTier: String, Codable, Sendable, Comparable {
    case safeRegenerable = "Rebuilds itself"
    case reviewRecommended = "Check first"
    case optInPersonalOrHeavy = "Hard to get back"

    private var rank: Int {
        switch self {
        case .safeRegenerable: return 0
        case .reviewRecommended: return 1
        case .optInPersonalOrHeavy: return 2
        }
    }

    public static func < (lhs: RiskTier, rhs: RiskTier) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum DeletionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case moveToTrash = "Move to Trash (Recoverable)"
    case permanent = "Delete Permanently"

    public var id: String { rawValue }
}

public enum CleanCategoryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case userEssentials = "App caches and logs"
    case browsers = "Browsers"
    case developerTools = "Developer tools"
    case communicationAndDesign = "Chat and media"
    case orphanedLeftovers = "Leftovers from removed apps"
    case systemData = "System data and logs"
    case trash = "Trash"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .userEssentials: return "folder.badge.gearshape"
        case .browsers: return "globe"
        case .developerTools: return "hammer.fill"
        case .communicationAndDesign: return "bubble.left.and.bubble.right.fill"
        case .orphanedLeftovers: return "puzzlepiece.extension.fill"
        case .systemData: return "externaldrive.badge.timemachine"
        case .trash: return "trash.fill"
        }
    }
}

public struct CleanupCandidate: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let category: CleanCategoryKind
    public let title: String
    public let subtitle: String
    public let path: String
    public let sizeBytes: UInt64
    public let itemCount: Int
    public let lastModified: Date?
    public let riskTier: RiskTier
    public var isSelected: Bool
    public let requiresAdministrator: Bool
    public let skipReason: String?

    public init(
        id: UUID = UUID(),
        category: CleanCategoryKind,
        title: String,
        subtitle: String,
        path: String,
        sizeBytes: UInt64,
        itemCount: Int,
        lastModified: Date?,
        riskTier: RiskTier,
        isSelected: Bool,
        skipReason: String? = nil,
        requiresAdministrator: Bool = false
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.path = path
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.lastModified = lastModified
        self.riskTier = riskTier
        self.isSelected = isSelected
        self.requiresAdministrator = requiresAdministrator
        self.skipReason = skipReason
    }
}

public enum AIRetentionWindow: Int, CaseIterable, Identifiable, Sendable, Codable {
    case doNotList = 0
    case days15 = 15
    case days30 = 30
    case days90 = 90
    case days120 = 120

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .doNotList: return "Don't List Sessions"
        case .days15: return "Older than 15 days"
        case .days30: return "Older than 30 days"
        case .days90: return "Older than 90 days"
        case .days120: return "Older than 120 days"
        }
    }
}

public enum AICareGroupKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case cachesAndVersions = "Caches and old versions"
    case expiredSessions = "Old sessions"
    case worktrees = "Old worktrees"
    case localModels = "Local models"

    public var id: String { rawValue }
}

public struct AISessionFile: Hashable, Sendable, Codable {
    public let path: String
    public let sizeBytes: UInt64

    public init(path: String, sizeBytes: UInt64) {
        self.path = path
        self.sizeBytes = sizeBytes
    }
}

/// Files that belong to one conversation and are only ever removed while all of them are idle.
public struct AISession: Hashable, Sendable, Codable {
    public let files: [AISessionFile]

    public init(files: [AISessionFile]) {
        self.files = files
    }

    public var sizeBytes: UInt64 { files.reduce(0) { $0 + $1.sizeBytes } }
}

public struct AICareItem: Identifiable, Hashable, Sendable, Codable {
    /// Sessions used within this window are never removed, whatever the scan said earlier.
    public static let activeSessionWindow: TimeInterval = 24 * 3600

    public let id: UUID
    public let toolName: String
    public let group: AICareGroupKind
    public let title: String
    public let path: String
    public let sizeBytes: UInt64
    public let lastModified: Date?
    public let riskTier: RiskTier
    public let restoreNote: String
    /// Set for expired sessions: exactly these files are removed, never everything under `path`.
    public let sessions: [AISession]
    public var isSelected: Bool

    public init(
        id: UUID = UUID(),
        toolName: String,
        group: AICareGroupKind,
        title: String,
        path: String,
        sizeBytes: UInt64,
        lastModified: Date?,
        riskTier: RiskTier,
        restoreNote: String,
        sessions: [AISession] = [],
        isSelected: Bool
    ) {
        self.id = id
        self.toolName = toolName
        self.group = group
        self.title = title
        self.path = path
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
        self.riskTier = riskTier
        self.restoreNote = restoreNote
        self.sessions = sessions
        self.isSelected = isSelected
    }

    public var deletionEntries: [DeletionEntry] {
        guard group == .expiredSessions else {
            return [DeletionEntry(path: path, sizeBytes: sizeBytes)]
        }
        return sessions.flatMap { session in
            let activityGuard = ActivityGuard(paths: session.files.map(\.path), minimumIdle: Self.activeSessionWindow)
            return session.files.map {
                DeletionEntry(path: $0.path, sizeBytes: $0.sizeBytes, activityGuard: activityGuard)
            }
        }
    }

    /// What is left of this row once `gone` is off the disk, or nil when nothing is left.
    public func removing(_ gone: PathCoverage) -> AICareItem? {
        guard group == .expiredSessions else {
            return gone.covers(path) ? nil : self
        }
        let remaining = sessions.compactMap { session -> AISession? in
            let files = session.files.filter { !gone.covers($0.path) }
            return files.isEmpty ? nil : AISession(files: files)
        }
        if remaining == sessions { return self }
        guard !remaining.isEmpty else { return nil }
        return AICareItem(
            id: id,
            toolName: toolName,
            group: group,
            title: title,
            path: path,
            sizeBytes: remaining.reduce(0) { $0 + $1.sizeBytes },
            lastModified: lastModified,
            riskTier: riskTier,
            restoreNote: restoreNote,
            sessions: remaining,
            isSelected: isSelected
        )
    }
}

public struct ManageSeparatelyItem: Identifiable, Hashable, Sendable, Codable {
    public let id: String // path
    public let title: String
    public let ownerHint: String
    public let path: String
    public let sizeBytes: UInt64

    public init(title: String, ownerHint: String, path: String, sizeBytes: UInt64) {
        self.id = path
        self.title = title
        self.ownerHint = ownerHint
        self.path = path
        self.sizeBytes = sizeBytes
    }
}

public enum DeletionSkipKind: String, Codable, Sendable {
    case whitelisted
    case refused
    case missing
    case changed
    case needsAdministrator
    case blockedBySystem
    case noSpace
    case failed
}

/// One item that was left in place, with everything needed to retry it another way.
public struct DeletionFailure: Identifiable, Hashable, Sendable, Codable {
    public var id: String { path }
    public let path: String
    public let kind: DeletionSkipKind
    public let reason: String
    public let item: DeletionRequestItem

    public init(path: String, kind: DeletionSkipKind, reason: String, item: DeletionRequestItem) {
        self.path = path
        self.kind = kind
        self.reason = reason
        self.item = item
    }
}

public struct DeletionBatchResult: Sendable, Codable {
    public let operation: String
    public let dryRun: Bool
    public let deletionMode: DeletionMode
    public let processedPaths: [String]
    public let failures: [DeletionFailure]
    /// Still using disk space until the Trash is emptied.
    public let bytesMovedToTrash: UInt64
    /// Actually returned to the disk.
    public let bytesFreed: UInt64
    public let timestamp: Date

    public var bytesReclaimed: UInt64 { bytesMovedToTrash + bytesFreed }

    public var skippedPaths: [String: String] {
        Dictionary(failures.map { ($0.path, $0.reason) }, uniquingKeysWith: { first, _ in first })
    }

    /// What is no longer on disk, whether this batch removed it or it was already gone.
    public var gone: PathCoverage {
        PathCoverage(Set(processedPaths).union(failures.filter { $0.kind == .missing }.map(\.path)))
    }

    /// Failures the user should hear about. Items that were already gone need no attention.
    public var notableFailures: [DeletionFailure] {
        failures.filter { $0.kind != .missing }
    }

    public var summary: String {
        var parts: [String] = []
        if processedPaths.isEmpty && bytesReclaimed == 0 {
            parts.append(dryRun ? "Nothing would be removed" : "Nothing was removed")
        } else {
            parts.append("\(processedPaths.count) \(processedPaths.count == 1 ? "item" : "items")")
            if bytesMovedToTrash > 0 {
                let size = ChonkFormat.bytes(bytesMovedToTrash)
                parts.append(dryRun ? "\(size) would move to Trash" : "\(size) moved to Trash (empty it to free the space)")
            }
            if bytesFreed > 0 {
                let size = ChonkFormat.bytes(bytesFreed)
                parts.append(dryRun ? "\(size) would be freed" : "\(size) freed")
            }
        }
        if !notableFailures.isEmpty {
            parts.append("\(notableFailures.count) not removed")
        }
        return parts.joined(separator: " · ")
    }

    public init(
        operation: String,
        dryRun: Bool,
        deletionMode: DeletionMode,
        processedPaths: [String],
        failures: [DeletionFailure],
        bytesMovedToTrash: UInt64,
        bytesFreed: UInt64,
        timestamp: Date = Date()
    ) {
        self.operation = operation
        self.dryRun = dryRun
        self.deletionMode = deletionMode
        self.processedPaths = processedPaths
        self.failures = failures
        self.bytesMovedToTrash = bytesMovedToTrash
        self.bytesFreed = bytesFreed
        self.timestamp = timestamp
    }
}
