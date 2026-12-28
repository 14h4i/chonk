import Foundation

public enum AppArchitectureKind: String, Codable, Sendable {
    case appleSilicon = "Apple Silicon"
    case intel = "Intel (x86_64)"
    case universal = "Universal"
    case unknown = "Unknown"
}

public enum AssociatedFileKind: String, Codable, Sendable {
    case appBundle = "App"
    case cache = "Caches and logs"
    case savedState = "Saved state and WebKit"
    case preferences = "Preferences"
    case applicationSupport = "Application Support"
    case container = "Sandbox container"
    case groupContainer = "Group container"
    case launchAgent = "Launch agent or helper"
    case receipt = "Installer receipt"

    public var isPersonalData: Bool {
        switch self {
        case .preferences, .applicationSupport, .container, .groupContainer:
            return true
        case .appBundle, .cache, .savedState, .launchAgent, .receipt:
            return false
        }
    }
}

public struct AppAssociatedItem: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public let kind: AssociatedFileKind
    public let path: String
    public let sizeBytes: UInt64
    public let sharedWithOtherApps: Bool
    public var isSelected: Bool
    public let requiresAdministrator: Bool

    public init(
        id: UUID = UUID(),
        kind: AssociatedFileKind,
        path: String,
        sizeBytes: UInt64,
        sharedWithOtherApps: Bool = false,
        isSelected: Bool,
        requiresAdministrator: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.path = path
        self.sizeBytes = sizeBytes
        self.sharedWithOtherApps = sharedWithOtherApps
        self.isSelected = isSelected
        self.requiresAdministrator = requiresAdministrator
    }
}

public struct InstalledAppInfo: Identifiable, Hashable, Sendable {
    public let id: String // bundlePath
    public let name: String
    public let bundleIdentifier: String
    public let version: String
    public let bundlePath: String
    public let architecture: AppArchitectureKind
    public let appSizeBytes: UInt64
    public let lastUsedDate: Date?
    public let isSystemOrAppleApp: Bool
    public let isRunning: Bool
    public var associatedItems: [AppAssociatedItem]

    public var totalSelectedBytes: UInt64 {
        associatedItems.reduce(0) { $0 + ($1.isSelected ? $1.sizeBytes : 0) }
    }

    public var totalFootprintBytes: UInt64 {
        associatedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    public init(
        name: String,
        bundleIdentifier: String,
        version: String,
        bundlePath: String,
        architecture: AppArchitectureKind,
        appSizeBytes: UInt64,
        lastUsedDate: Date?,
        isSystemOrAppleApp: Bool,
        isRunning: Bool,
        associatedItems: [AppAssociatedItem]
    ) {
        self.id = bundlePath
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.bundlePath = bundlePath
        self.architecture = architecture
        self.appSizeBytes = appSizeBytes
        self.lastUsedDate = lastUsedDate
        self.isSystemOrAppleApp = isSystemOrAppleApp
        self.isRunning = isRunning
        self.associatedItems = associatedItems
    }
}

public enum UpdateChannelKind: String, Codable, Sendable {
    case homebrewFormula = "Homebrew formula"
    case homebrewCask = "Homebrew cask"
    case sparkle = "Sparkle feed"
    case appStore = "Mac App Store"
}

public struct OutdatedSoftwareItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let currentVersion: String
    public let latestVersion: String
    public let channel: UpdateChannelKind
    public let updateCommandPreview: String
    public var isSelected: Bool

    public init(
        id: String,
        name: String,
        currentVersion: String,
        latestVersion: String,
        channel: UpdateChannelKind,
        updateCommandPreview: String,
        isSelected: Bool = true
    ) {
        self.id = id
        self.name = name
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.channel = channel
        self.updateCommandPreview = updateCommandPreview
        self.isSelected = isSelected
    }
}

public enum StartupScope: String, Codable, Sendable {
    case userAgent = "User LaunchAgent"
    case systemAgent = "System LaunchAgent"
    case systemDaemon = "System LaunchDaemon"
}

public struct StartupItemInfo: Identifiable, Hashable, Sendable {
    public let id: String // plistPath
    public let label: String
    public let plistPath: String
    public let programPath: String?
    public let scope: StartupScope
    public let runAtLoad: Bool
    public let keepAlive: Bool
    public let isLoaded: Bool
    public let ownerExists: Bool

    public var isReadOnlySystemProtected: Bool {
        plistPath.hasPrefix("/System/")
    }

    public init(
        label: String,
        plistPath: String,
        programPath: String?,
        scope: StartupScope,
        runAtLoad: Bool,
        keepAlive: Bool,
        isLoaded: Bool,
        ownerExists: Bool
    ) {
        self.id = plistPath
        self.label = label
        self.plistPath = plistPath
        self.programPath = programPath
        self.scope = scope
        self.runAtLoad = runAtLoad
        self.keepAlive = keepAlive
        self.isLoaded = isLoaded
        self.ownerExists = ownerExists
    }
}
