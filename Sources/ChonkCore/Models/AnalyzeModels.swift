import Foundation
import CoreGraphics

public enum ScanStatus: String, Codable, Sendable {
    case complete = "complete"
    case partial = "partial"
    case unavailable = "unavailable"
}

public struct DiskEntryNode: Identifiable, Hashable, Sendable, Codable {
    public let id: String // path
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let sizeBytes: UInt64
    public let itemCount: Int
    public let lastModified: Date?
    public let scanStatus: ScanStatus
    public let children: [DiskEntryNode]

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        sizeBytes: UInt64,
        itemCount: Int,
        lastModified: Date?,
        scanStatus: ScanStatus,
        children: [DiskEntryNode] = []
    ) {
        self.id = path
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.lastModified = lastModified
        self.scanStatus = scanStatus
        self.children = children
    }
}

public struct TreemapTile: Identifiable, Hashable, Sendable {
    public let id: String
    public let node: DiskEntryNode
    public let rect: CGRect
    public let fraction: Double

    public init(node: DiskEntryNode, rect: CGRect, fraction: Double) {
        self.id = node.path
        self.node = node
        self.rect = rect
        self.fraction = fraction
    }
}

public struct LargeFileItem: Identifiable, Hashable, Sendable {
    public let id: String // path
    public let name: String
    public let path: String
    public let allocatedBytes: UInt64
    public let lastModified: Date?
    public let unusedOverOneYear: Bool

    public init(
        name: String,
        path: String,
        allocatedBytes: UInt64,
        lastModified: Date?,
        unusedOverOneYear: Bool
    ) {
        self.id = path
        self.name = name
        self.path = path
        self.allocatedBytes = allocatedBytes
        self.lastModified = lastModified
        self.unusedOverOneYear = unusedOverOneYear
    }
}

public struct QuickAnalyzeTarget: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let path: String
    public let symbolName: String

    public init(title: String, subtitle: String, path: String, symbolName: String) {
        self.id = path
        self.title = title
        self.subtitle = subtitle
        self.path = path
        self.symbolName = symbolName
    }
}
