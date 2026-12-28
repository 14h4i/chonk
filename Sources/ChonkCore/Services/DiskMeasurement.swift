import Foundation
import Darwin

public struct MeasuredDirectorySummary: Sendable {
    public let sizeBytes: UInt64
    public let itemCount: Int
    public let latestModified: Date?
    public let status: ScanStatus

    public init(sizeBytes: UInt64, itemCount: Int, latestModified: Date?, status: ScanStatus) {
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.latestModified = latestModified
        self.status = status
    }
}

public enum DiskMeasurement {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isRegularFileKey,
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey,
        .fileAllocatedSizeKey,
        .fileSizeKey,
        .contentModificationDateKey
    ]

    public static func measurePath(
        _ path: String,
        maxVisitedItems: Int = 60_000,
        deadline: Date? = nil
    ) -> MeasuredDirectorySummary {
        let fm = FileManager.default
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return MeasuredDirectorySummary(sizeBytes: 0, itemCount: 0, latestModified: nil, status: .unavailable)
        }

        let mode = st.st_mode & S_IFMT
        let rootMod = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))

        if mode == S_IFLNK {
            return MeasuredDirectorySummary(sizeBytes: UInt64(max(0, st.st_blocks)) * 512, itemCount: 1, latestModified: rootMod, status: .complete)
        }

        if mode != S_IFDIR {
            let url = URL(fileURLWithPath: path)
            let bytes = allocatedBytes(for: url, fallbackBlocks: st.st_blocks)
            return MeasuredDirectorySummary(sizeBytes: bytes, itemCount: 1, latestModified: rootMod, status: .complete)
        }

        guard fm.isReadableFile(atPath: path) else {
            return MeasuredDirectorySummary(sizeBytes: 0, itemCount: 0, latestModified: rootMod, status: .unavailable)
        }

        var hadPermissionError = false
        let rootURL = URL(fileURLWithPath: path, isDirectory: true)
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [],
            errorHandler: { _, _ in
                hadPermissionError = true
                return true
            }
        ) else {
            return MeasuredDirectorySummary(sizeBytes: 0, itemCount: 0, latestModified: rootMod, status: .unavailable)
        }

        var totalBytes: UInt64 = 0
        var count = 0
        var latestDate: Date? = rootMod
        var seenInodes = Set<UInt64>()
        var hitLimit = false

        for case let fileURL as URL in enumerator {
            if let deadline, Date() > deadline {
                hitLimit = true
                break
            }
            if count >= maxVisitedItems {
                hitLimit = true
                break
            }

            let values = try? fileURL.resourceValues(forKeys: resourceKeys)
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }

            count += 1
            if let mod = values?.contentModificationDate,
               latestDate == nil || mod > latestDate! {
                latestDate = mod
            }

            if values?.isRegularFile == true {
                var childStat = stat()
                if lstat(fileURL.path, &childStat) == 0 {
                    if childStat.st_nlink > 1 {
                        let inode = childStat.st_ino
                        if !seenInodes.insert(inode).inserted {
                            continue
                        }
                    }
                    let allocated = values?.totalFileAllocatedSize
                        ?? values?.fileAllocatedSize
                        ?? Int(max(0, childStat.st_blocks) * 512)
                    totalBytes += UInt64(max(0, allocated))
                } else {
                    let allocated = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize ?? 0
                    totalBytes += UInt64(max(0, allocated))
                }
            }
        }

        let finalStatus: ScanStatus = (hadPermissionError || hitLimit) ? .partial : .complete
        return MeasuredDirectorySummary(
            sizeBytes: totalBytes,
            itemCount: max(1, count),
            latestModified: latestDate,
            status: finalStatus
        )
    }

    public static func allocatedBytes(for url: URL, fallbackBlocks: blkcnt_t = 0) -> UInt64 {
        if let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]) {
            if let total = values.totalFileAllocatedSize {
                return UInt64(max(0, total))
            }
            if let alloc = values.fileAllocatedSize {
                return UInt64(max(0, alloc))
            }
            if let logical = values.fileSize {
                return UInt64(max(0, logical))
            }
        }
        return UInt64(max(0, fallbackBlocks)) * 512
    }
}
