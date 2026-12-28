import Foundation

public struct InstallerScanner: Sendable {
    private static let directExtensions: [String: String] = [
        "dmg": "Disk Image (DMG)",
        "pkg": "Installer Package (PKG)",
        "mpkg": "Meta Package (MPKG)",
        "iso": "Optical Image (ISO)",
        "xip": "Signed Archive (XIP)"
    ]

    public init() {}

    public func scan() -> [InstallerArtifactItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let mountedImagePaths = Self.currentlyMountedImagePaths()

        let roots: [(String, String)] = [
            ("Downloads", "\(home)/Downloads"),
            ("Desktop", "\(home)/Desktop"),
            ("Homebrew Cache", "\(home)/Library/Caches/Homebrew/downloads"),
            ("Telegram Downloads", "\(home)/Downloads/Telegram Desktop")
        ]

        var results: [InstallerArtifactItem] = []
        var seenPaths = Set<String>()

        for (sourceLabel, rootPath) in roots {
            guard let files = try? fm.contentsOfDirectory(atPath: rootPath) else { continue }
            for file in files where !file.hasPrefix(".") {
                let fullPath = "\(rootPath)/\(file)"
                var st = stat()
                // Never follow symlinks beneath scan roots
                guard lstat(fullPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
                guard seenPaths.insert(fullPath).inserted else { continue }

                let ext = URL(fileURLWithPath: fullPath).pathExtension.lowercased()
                var matchedKind: String? = Self.directExtensions[ext]

                if matchedKind == nil && ext == "zip" {
                    if Self.isLikelyAppInstallerZip(atPath: fullPath) {
                        matchedKind = "App Installer ZIP"
                    }
                }

                guard let kindLabel = matchedKind else { continue }
                let size = DiskMeasurement.allocatedBytes(for: URL(fileURLWithPath: fullPath), fallbackBlocks: st.st_blocks)
                guard size > 0 else { continue }

                let modDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                let isMounted = mountedImagePaths.contains((fullPath as NSString).standardizingPath)
                let olderThan14Days = Date().timeIntervalSince(modDate) > 14 * 86_400

                results.append(
                    InstallerArtifactItem(
                        fileName: file,
                        path: fullPath,
                        sourceGroup: sourceLabel,
                        kindLabel: kindLabel,
                        sizeBytes: size,
                        lastModified: modDate,
                        isCurrentlyMounted: isMounted,
                        isSelected: !isMounted && olderThan14Days
                    )
                )
            }
        }

        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func isLikelyAppInstallerZip(atPath path: String) -> Bool {
        let lowerName = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        let nameHints = ["mac", "darwin", "arm64", "universal", "installer", "setup"]
        guard nameHints.contains(where: { lowerName.contains($0) }) else { return false }

        // Verify valid PK\x03\x04 ZIP header so corrupt/unreadable ZIPs are skipped
        guard let handle = FileHandle(forReadingAtPath: path),
              let magic = try? handle.read(upToCount: 4) else {
            return false
        }
        try? handle.close()
        return magic == Data([0x50, 0x4B, 0x03, 0x04])
    }

    private static func currentlyMountedImagePaths() -> Set<String> {
        let res = ShellRunner.run(executable: "/usr/bin/hdiutil", arguments: ["info", "-plist"], timeoutSeconds: 5)
        guard res.exitCode == 0,
              let data = res.stdout.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else {
            return []
        }
        var paths = Set<String>()
        for img in images {
            if let imagePath = img["image-path"] as? String {
                paths.insert((imagePath as NSString).standardizingPath)
            }
        }
        return paths
    }
}
