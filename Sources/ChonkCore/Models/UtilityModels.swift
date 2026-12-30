import Foundation

public struct PurgeArtifactCandidate: Identifiable, Hashable, Sendable, Codable {
    public let id: String // artifactPath
    public let projectName: String
    public let projectRootPath: String
    public let artifactName: String
    public let artifactPath: String
    public let ecosystem: String
    public let sizeBytes: UInt64
    public let lastActivityDate: Date?
    public let recentlyActiveUnder7Days: Bool
    public var isSelected: Bool
    public let requiresAdministrator: Bool

    public init(
        projectName: String,
        projectRootPath: String,
        artifactName: String,
        artifactPath: String,
        ecosystem: String,
        sizeBytes: UInt64,
        lastActivityDate: Date?,
        recentlyActiveUnder7Days: Bool,
        isSelected: Bool,
        requiresAdministrator: Bool = false
    ) {
        self.id = artifactPath
        self.projectName = projectName
        self.projectRootPath = projectRootPath
        self.artifactName = artifactName
        self.artifactPath = artifactPath
        self.ecosystem = ecosystem
        self.sizeBytes = sizeBytes
        self.lastActivityDate = lastActivityDate
        self.recentlyActiveUnder7Days = recentlyActiveUnder7Days
        self.isSelected = isSelected
        self.requiresAdministrator = requiresAdministrator
    }
}

public struct InstallerArtifactItem: Identifiable, Hashable, Sendable, Codable {
    public let id: String // path
    public let fileName: String
    public let path: String
    public let sourceGroup: String
    public let kindLabel: String
    public let sizeBytes: UInt64
    public let lastModified: Date?
    public let isCurrentlyMounted: Bool
    public var isSelected: Bool

    public init(
        fileName: String,
        path: String,
        sourceGroup: String,
        kindLabel: String,
        sizeBytes: UInt64,
        lastModified: Date?,
        isCurrentlyMounted: Bool,
        isSelected: Bool
    ) {
        self.id = path
        self.fileName = fileName
        self.path = path
        self.sourceGroup = sourceGroup
        self.kindLabel = kindLabel
        self.sizeBytes = sizeBytes
        self.lastModified = lastModified
        self.isCurrentlyMounted = isCurrentlyMounted
        self.isSelected = isSelected
    }
}

public struct UniversalSlimCandidate: Identifiable, Hashable, Sendable {
    public let id: String // bundlePath
    public let appName: String
    public let bundleIdentifier: String
    public let bundlePath: String
    public let totalAppBytes: UInt64
    public let estimatedIntelBytes: UInt64
    public let signingAuthority: String
    public let universalBinaryPaths: [String]
    public var isSelected: Bool
    public let skipReason: String?

    public init(
        appName: String,
        bundleIdentifier: String,
        bundlePath: String,
        totalAppBytes: UInt64,
        estimatedIntelBytes: UInt64,
        signingAuthority: String,
        universalBinaryPaths: [String],
        isSelected: Bool,
        skipReason: String? = nil
    ) {
        self.id = bundlePath
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.totalAppBytes = totalAppBytes
        self.estimatedIntelBytes = estimatedIntelBytes
        self.signingAuthority = signingAuthority
        self.universalBinaryPaths = universalBinaryPaths
        self.isSelected = isSelected
        self.skipReason = skipReason
    }
}

/// Called before each step of a job, from the thread the job runs on. `current` starts at 1.
public typealias ProgressHandler = @Sendable (_ current: Int, _ total: Int) -> Void

public enum OptimizeTaskStatus: String, Sendable, Codable {
    case ready = "Ready"
    case completed = "Applied"
    case skipped = "Skipped"
    case failed = "Failed"
}

public struct OptimizeTaskItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let category: String
    public let title: String
    public let detail: String
    public let requiresAdmin: Bool
    public var isSelected: Bool
    public var status: OptimizeTaskStatus
    public var statusNote: String?

    public init(
        id: String,
        category: String,
        title: String,
        detail: String,
        requiresAdmin: Bool,
        isSelected: Bool = true,
        status: OptimizeTaskStatus = .ready,
        statusNote: String? = nil
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.detail = detail
        self.requiresAdmin = requiresAdmin
        self.isSelected = isSelected
        self.status = status
        self.statusNote = statusNote
    }
}

public struct OperationLogEntry: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let action: String
    public let dryRun: Bool
    public let mode: String
    public let itemCount: Int
    public let bytesReclaimed: UInt64
    /// Bytes actually returned to the disk. Nil in log lines written before this was tracked.
    public let bytesFreed: UInt64?
    public let paths: [String]
    public let notes: [String]

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        action: String,
        dryRun: Bool,
        mode: String,
        itemCount: Int,
        bytesReclaimed: UInt64,
        bytesFreed: UInt64? = nil,
        paths: [String],
        notes: [String] = []
    ) {
        self.id = id
        self.timestamp = timestamp
        self.action = action
        self.dryRun = dryRun
        self.mode = mode
        self.itemCount = itemCount
        self.bytesReclaimed = bytesReclaimed
        self.bytesFreed = bytesFreed
        self.paths = paths
        self.notes = notes
    }

    /// Items sent to the Trash still use disk space, so only permanent deletions count as freed.
    public var freedBytes: UInt64 {
        if dryRun { return 0 }
        return bytesFreed ?? (mode == DeletionMode.permanent.rawValue ? bytesReclaimed : 0)
    }
}

public enum KeepAwakeDuration: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case minutes15 = "15 minutes"
    case minutes30 = "30 minutes"
    case hour1 = "1 hour"
    case hours2 = "2 hours"
    case untilQuit = "Until I quit"

    public var id: String { rawValue }

    public var seconds: TimeInterval? {
        switch self {
        case .off: return nil
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .hour1: return 60 * 60
        case .hours2: return 2 * 60 * 60
        case .untilQuit: return nil
        }
    }
}

public enum DeadPixelColorMode: String, CaseIterable, Identifiable, Sendable {
    case cleanBlack = "Clean Screen (Pure Black)"
    case white = "Dead Pixel — White"
    case red = "Subpixel — Red"
    case green = "Subpixel — Green"
    case blue = "Subpixel — Blue"

    public var id: String { rawValue }
}

public struct DoctorCheckItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let passed: Bool
    public let summary: String
    public let actionHint: String?

    public init(id: String, title: String, passed: Bool, summary: String, actionHint: String? = nil) {
        self.id = id
        self.title = title
        self.passed = passed
        self.summary = summary
        self.actionHint = actionHint
    }
}

public struct PrivacySensorState: Sendable, Equatable {
    public let microphoneActive: Bool
    public let cameraActive: Bool
    public let activeAudioDeviceNames: [String]
    public let activeCameraNames: [String]

    public init(
        microphoneActive: Bool = false,
        cameraActive: Bool = false,
        activeAudioDeviceNames: [String] = [],
        activeCameraNames: [String] = []
    ) {
        self.microphoneActive = microphoneActive
        self.cameraActive = cameraActive
        self.activeAudioDeviceNames = activeAudioDeviceNames
        self.activeCameraNames = activeCameraNames
    }
}
