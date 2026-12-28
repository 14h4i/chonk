import Foundation
import CoreGraphics

public struct AnalyzeService: Sendable {
    public init() {}

    public func quickTargets() -> [QuickAnalyzeTarget] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var targets: [QuickAnalyzeTarget] = [
            QuickAnalyzeTarget(
                title: "Home folder",
                subtitle: "Overview of your personal folders",
                path: home,
                symbolName: "house.fill"
            ),
            QuickAnalyzeTarget(
                title: "Library",
                subtitle: "Caches, Containers, Application Support & models",
                path: "\(home)/Library",
                symbolName: "books.vertical.fill"
            ),
            QuickAnalyzeTarget(
                title: "Applications",
                subtitle: "Installed macOS app bundles",
                path: "/Applications",
                symbolName: "app.badge.checkmark.fill"
            ),
            QuickAnalyzeTarget(
                title: "Downloads",
                subtitle: "Archives, installers & large downloads",
                path: "\(home)/Downloads",
                symbolName: "arrow.down.circle.fill"
            ),
            QuickAnalyzeTarget(
                title: "Temporary (/private/tmp)",
                subtitle: "Review temporary files without auto-cleanup",
                path: "/private/tmp",
                symbolName: "clock.badge.exclamationmark"
            ),
            QuickAnalyzeTarget(
                title: "External volumes",
                subtitle: "Inspect mounted external drives explicitly",
                path: "/Volumes",
                symbolName: "externaldrive.fill"
            )
        ]

        let workspacePath = "\(home)/workspace"
        if FileManager.default.fileExists(atPath: workspacePath) {
            targets.insert(
                QuickAnalyzeTarget(
                    title: "Code folder",
                    subtitle: "~/workspace repositories & build outputs",
                    path: workspacePath,
                    symbolName: "chevron.left.forwardslash.chevron.right"
                ),
                at: 2
            )
        }
        return targets
    }

    public func scanDirectory(
        at rawPath: String,
        maxEntriesShown: Int = 40,
        perChildItemBudget: Int = 20_000
    ) -> DiskEntryNode {
        let fm = FileManager.default
        let path = (rawPath as NSString).standardizingPath
        let rootName = URL(fileURLWithPath: path).lastPathComponent.isEmpty ? "/" : URL(fileURLWithPath: path).lastPathComponent

        guard fm.isReadableFile(atPath: path),
              let childNames = try? fm.contentsOfDirectory(atPath: path) else {
            return DiskEntryNode(
                name: rootName,
                path: path,
                isDirectory: true,
                sizeBytes: 0,
                itemCount: 0,
                lastModified: nil,
                scanStatus: .unavailable,
                children: []
            )
        }

        // Measure immediate children concurrently across disjoint buffer slots
        let filteredNames = childNames.filter { $0 != "." && $0 != ".." }
        let lock = NSLock()
        nonisolated(unsafe) var collected: [DiskEntryNode] = []
        collected.reserveCapacity(filteredNames.count)

        DispatchQueue.concurrentPerform(iterations: filteredNames.count) { idx in
            let name = filteredNames[idx]
            let full = path == "/" ? "/\(name)" : "\(path)/\(name)"
            // Skip synthetic firmlink /Volumes/Macintosh HD loop when scanning /Volumes
            if path == "/Volumes" {
                let resolved = URL(fileURLWithPath: full).resolvingSymlinksInPath().path
                if resolved == "/" {
                    return
                }
            }
            var st = stat()
            let isDirectory = lstat(full, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
            let summary = DiskMeasurement.measurePath(full, maxVisitedItems: perChildItemBudget)
            let node = DiskEntryNode(
                name: name,
                path: full,
                isDirectory: isDirectory,
                sizeBytes: summary.sizeBytes,
                itemCount: summary.itemCount,
                lastModified: summary.latestModified,
                scanStatus: summary.status
            )
            lock.lock()
            collected.append(node)
            lock.unlock()
        }

        let allChildren = collected.sorted { $0.sizeBytes > $1.sizeBytes }
        let totalSize = allChildren.reduce(UInt64(0)) { $0 + $1.sizeBytes }
        let totalItems = allChildren.reduce(0) { $0 + $1.itemCount }
        let overallStatus: ScanStatus = allChildren.contains(where: { $0.scanStatus != .complete }) ? .partial : .complete
        let latest = allChildren.compactMap(\.lastModified).max()

        return DiskEntryNode(
            name: rootName,
            path: path,
            isDirectory: true,
            sizeBytes: totalSize,
            itemCount: totalItems,
            lastModified: latest,
            scanStatus: overallStatus,
            children: Array(allChildren.prefix(maxEntriesShown))
        )
    }

    /// Finds up to 30 largest real allocated files (skipping .app bundles & cloud placeholders) beneath the folder.
    public func scanLargestFiles(
        at rawPath: String,
        minSizeBytes: UInt64 = 50 * 1_000_000,
        limit: Int = 30,
        maxVisited: Int = 45_000
    ) -> [LargeFileItem] {
        let fm = FileManager.default
        let path = (rawPath as NSString).standardizingPath
        let rootURL = URL(fileURLWithPath: path, isDirectory: true)
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .isPackageKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .contentModificationDateKey,
            .contentAccessDateKey
        ]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var items: [LargeFileItem] = []
        var visited = 0
        let oneYearAgo = Date().addingTimeInterval(-365 * 86_400)

        for case let url as URL in enumerator {
            visited += 1
            if visited > maxVisited { break }

            let vals = try? url.resourceValues(forKeys: keys)
            if vals?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if url.pathExtension == "app" || vals?.isPackage == true {
                enumerator.skipDescendants()
                continue
            }
            guard vals?.isRegularFile == true else { continue }
            let allocated = UInt64(max(0, vals?.totalFileAllocatedSize ?? vals?.fileAllocatedSize ?? 0))
            guard allocated >= minSizeBytes else { continue }

            let latestTouch = [vals?.contentModificationDate, vals?.contentAccessDate].compactMap { $0 }.max()
            let unused = latestTouch.map { $0 < oneYearAgo } ?? false
            items.append(
                LargeFileItem(
                    name: url.lastPathComponent,
                    path: url.path,
                    allocatedBytes: allocated,
                    lastModified: vals?.contentModificationDate,
                    unusedOverOneYear: unused
                )
            )
        }

        items.sort { $0.allocatedBytes > $1.allocatedBytes }
        return Array(items.prefix(limit))
    }

    // MARK: - Squarified-style Slice & Dice Treemap Layout

    public static func computeTreemap(
        children: [DiskEntryNode],
        in bounds: CGRect,
        maxTiles: Int = 24
    ) -> [TreemapTile] {
        guard bounds.width > 4, bounds.height > 4 else { return [] }
        let positive = Array(children.filter { $0.sizeBytes > 0 }.prefix(maxTiles))
        let total = Double(positive.reduce(UInt64(0)) { $0 + $1.sizeBytes })
        guard total > 0 else { return [] }

        var output: [TreemapTile] = []
        layoutRecursive(
            nodes: positive,
            rect: bounds,
            rootTotal: total,
            into: &output
        )
        return output
    }

    private static func layoutRecursive(
        nodes: [DiskEntryNode],
        rect: CGRect,
        rootTotal: Double,
        into output: inout [TreemapTile]
    ) {
        guard !nodes.isEmpty, rect.width > 1, rect.height > 1 else { return }
        if nodes.count == 1 {
            let node = nodes[0]
            output.append(
                TreemapTile(
                    node: node,
                    rect: rect,
                    fraction: Double(node.sizeBytes) / rootTotal
                )
            )
            return
        }

        let subsetSum = Double(nodes.reduce(UInt64(0)) { $0 + $1.sizeBytes })
        guard subsetSum > 0 else { return }

        // Split balanced half by weight for crisp squarified aspect ratios
        var running = 0.0
        var splitIndex = 1
        for i in 0..<nodes.count {
            running += Double(nodes[i].sizeBytes)
            if running >= subsetSum * 0.5 {
                splitIndex = max(1, min(nodes.count - 1, i + 1))
                break
            }
        }

        let firstGroup = Array(nodes[0..<splitIndex])
        let secondGroup = Array(nodes[splitIndex..<nodes.count])
        let firstSum = Double(firstGroup.reduce(UInt64(0)) { $0 + $1.sizeBytes })
        let ratio = CGFloat(max(0.05, min(0.95, firstSum / subsetSum)))

        if rect.width >= rect.height {
            let w1 = rect.width * ratio
            let r1 = CGRect(x: rect.minX, y: rect.minY, width: w1, height: rect.height)
            let r2 = CGRect(x: rect.minX + w1, y: rect.minY, width: rect.width - w1, height: rect.height)
            layoutRecursive(nodes: firstGroup, rect: r1, rootTotal: rootTotal, into: &output)
            layoutRecursive(nodes: secondGroup, rect: r2, rootTotal: rootTotal, into: &output)
        } else {
            let h1 = rect.height * ratio
            let r1 = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h1)
            let r2 = CGRect(x: rect.minX, y: rect.minY + h1, width: rect.width, height: rect.height - h1)
            layoutRecursive(nodes: firstGroup, rect: r1, rootTotal: rootTotal, into: &output)
            layoutRecursive(nodes: secondGroup, rect: r2, rootTotal: rootTotal, into: &output)
        }
    }
}
