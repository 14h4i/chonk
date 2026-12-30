import Foundation

public enum DockerImageOrigin: Hashable, Sendable {
    /// Docker knows the registry it came from, so it can be downloaded again.
    case registry
    /// No registry is recorded. It was most likely built on this Mac.
    case builtHere
    /// The containerd image store gives every image a digest, so its origin can't be told.
    case unknown
}

/// An image that no container uses, running or stopped.
public struct DockerImage: Identifiable, Hashable, Sendable {
    public let id: String
    public let tags: [String]
    public let createdAt: Date?
    /// Used by this image alone, so removing it frees at least this much.
    public let ownBytes: UInt64
    /// Stays on disk for as long as another image uses it.
    public let sharedBytes: UInt64
    public let origin: DockerImageOrigin
    public var isSelected = false

    public var title: String { tags.first ?? "Untagged \(Self.shortID(id))" }

    /// The first 12 characters, the way Docker shows an ID.
    static func shortID(_ id: String) -> String {
        String((id.hasPrefix("sha256:") ? id.dropFirst(7) : id[...]).prefix(12))
    }
}

public struct DockerContainer: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let imageName: String
    public let createdAt: Date?
    /// Files written inside the container. They go with it.
    public let sizeBytes: UInt64
    public var isSelected = false
}

/// Listed only. Chonk has no way to remove a volume.
public struct DockerVolume: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let isAnonymous: Bool
    /// Nil when Docker has not measured it.
    public let sizeBytes: UInt64?
    public let isInUse: Bool

    public var title: String { isAnonymous ? "Unnamed \(name.prefix(12))" : name }
}

/// What Docker holds at one moment.
public struct DockerUsage: Hashable, Sendable {
    public let unusedImages: [DockerImage]
    public let stoppedContainers: [DockerContainer]
    public let volumes: [DockerVolume]
    /// Build cache that nothing uses.
    public let buildCacheBytes: UInt64
    /// Images, container files and build cache, without volumes.
    public let totalBytes: UInt64
    /// Everything that exists, to tell "in use again" from "already gone".
    public let imageIDs: Set<String>
    public let containerIDs: Set<String>
}

/// Everything Chonk may remove from Docker. There is deliberately no case for volumes.
public enum DockerRemoval: Hashable, Sendable {
    case buildCache
    case image(DockerImage)
    case container(DockerContainer)

    public var name: String {
        switch self {
        case .buildCache: return "Build cache"
        case .image(let image): return "Image \(image.title)"
        case .container(let container): return "Container \(container.name)"
        }
    }
}

public struct DockerCleanResult: Hashable, Sendable {
    public struct Skipped: Identifiable, Hashable, Sendable {
        public var id: String { name }
        public let name: String
        public let reason: String
    }

    public let dryRun: Bool
    public let removed: [String]
    public let skipped: [Skipped]
    /// What Docker gave up, measured before and after. An estimate for a dry run, nil when it couldn't be measured.
    public let bytesFreed: UInt64?

    public var summary: String {
        var parts: [String] = []
        if removed.isEmpty {
            parts.append(dryRun ? "Nothing would be removed from Docker" : "Nothing was removed from Docker")
        } else {
            parts.append("\(removed.count) Docker \(removed.count == 1 ? "item" : "items")")
            if let bytesFreed {
                let size = ChonkFormat.bytes(bytesFreed)
                parts.append(dryRun ? "at least \(size) would be freed" : "\(size) freed. macOS can take a few minutes to show it")
            }
        }
        if !skipped.isEmpty { parts.append("\(skipped.count) not removed") }
        return parts.joined(separator: " · ")
    }
}
