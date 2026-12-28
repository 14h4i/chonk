import Foundation

public struct PurgeScanner: Sendable {
    public let whitelistStore: WhitelistStore

    public static let artifactSpecs: [String: (ecosystem: String, markerFiles: [String])] = [
        "node_modules": ("Node.js / JS", ["package.json", "pnpm-lock.yaml", "yarn.lock"]),
        ".next": ("Next.js Build", ["package.json", "next.config.js", "next.config.mjs", "next.config.ts"]),
        ".turbo": ("Turborepo Cache", ["turbo.json", "package.json"]),
        "target": ("Rust / Maven", ["Cargo.toml", "pom.xml"]),
        ".build": ("SwiftPM Build", ["Package.swift"]),
        "dist": ("Bundler Output", ["package.json", "tsconfig.json", "pyproject.toml"]),
        "build": ("Project Build", ["CMakeLists.txt", "build.gradle", "build.gradle.kts", "package.json"]),
        ".gradle": ("Gradle Local", ["build.gradle", "build.gradle.kts", "settings.gradle"]),
        "venv": ("Python Virtualenv", ["pyproject.toml", "requirements.txt", "setup.py"]),
        ".venv": ("Python Virtualenv", ["pyproject.toml", "requirements.txt", "uv.lock"]),
        "__pycache__": ("Python Bytecode", [])
    ]

    public init(whitelistStore: WhitelistStore = WhitelistStore()) {
        self.whitelistStore = whitelistStore
    }

    public static func defaultScanRoots() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/workspace",
            "\(home)/Projects",
            "\(home)/Developer",
            "\(home)/Code",
            "\(home)/Repos"
        ]
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0) }
        return existing.isEmpty ? ["\(home)/workspace"] : existing
    }

    public func scan(roots: [String], maxDepth: Int = 4, now: Date = Date()) throws -> [PurgeArtifactCandidate] {
        let whitelist = try whitelistStore.loadEntries()
        let fm = FileManager.default
        let recentCutoff = now.addingTimeInterval(-7 * 86_400)

        var discoveredPaths: [(projectRoot: String, artifactName: String, artifactPath: String, ecosystem: String)] = []

        for rawRoot in roots {
            let root = (rawRoot as NSString).standardizingPath
            guard fm.fileExists(atPath: root) else { continue }
            walkProjects(
                at: root,
                currentDepth: 0,
                maxDepth: maxDepth,
                into: &discoveredPaths
            )
        }

        let immutableDiscovered = discoveredPaths
        let lock = NSLock()
        nonisolated(unsafe) var collected: [PurgeArtifactCandidate] = []
        collected.reserveCapacity(immutableDiscovered.count)

        DispatchQueue.concurrentPerform(iterations: immutableDiscovered.count) { idx in
            let entry = immutableDiscovered[idx]
            if WhitelistStore.protectionReason(for: entry.artifactPath, rules: whitelist) != nil {
                return
            }
            // Protect directories containing nested .git repository or tracked files
            if Self.containsProtectedGitOrKeys(at: entry.artifactPath) {
                return
            }

            let summary = DiskMeasurement.measurePath(entry.artifactPath, maxVisitedItems: 35_000)
            guard summary.sizeBytes >= 128 * 1024 else { return }

            var projStat = stat()
            let projMod: Date? = lstat(entry.projectRoot, &projStat) == 0
                ? Date(timeIntervalSince1970: TimeInterval(projStat.st_mtimespec.tv_sec))
                : nil
            let activityDate = [summary.latestModified, projMod].compactMap { $0 }.max()
            let recentlyActive = activityDate.map { $0 > recentCutoff } ?? true

            let needsAdministrator = DeletionAccess.requiresAdministrator(entry.artifactPath)
            let candidate = PurgeArtifactCandidate(
                projectName: URL(fileURLWithPath: entry.projectRoot).lastPathComponent,
                projectRootPath: entry.projectRoot,
                artifactName: entry.artifactName,
                artifactPath: entry.artifactPath,
                ecosystem: entry.ecosystem,
                sizeBytes: summary.sizeBytes,
                lastActivityDate: activityDate,
                recentlyActiveUnder7Days: recentlyActive,
                isSelected: !recentlyActive && !needsAdministrator, // Projects active in the last 7 days start unchecked
                requiresAdministrator: needsAdministrator
            )
            lock.lock()
            collected.append(candidate)
            lock.unlock()
        }

        return collected.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func walkProjects(
        at dirPath: String,
        currentDepth: Int,
        maxDepth: Int,
        into results: inout [(projectRoot: String, artifactName: String, artifactPath: String, ecosystem: String)]
    ) {
        guard currentDepth <= maxDepth else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: dirPath) else { return }
        let childSet = Set(children)

        for name in children {
            if name == ".git" || name == ".svn" || name == "Library" { continue }
            let full = "\(dirPath)/\(name)"

            var st = stat()
            guard lstat(full, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }

            if let spec = Self.artifactSpecs[name] {
                let hasMarker = spec.markerFiles.isEmpty || spec.markerFiles.contains { childSet.contains($0) }
                if hasMarker {
                    results.append((dirPath, name, full, spec.ecosystem))
                    continue // Do not recurse inside node_modules / target / venv
                }
            }

            if !name.hasPrefix(".") {
                walkProjects(at: full, currentDepth: currentDepth + 1, maxDepth: maxDepth, into: &results)
            }
        }
    }

    private static func containsProtectedGitOrKeys(at artifactPath: String) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: "\(artifactPath)/.git") {
            return true
        }
        if let topFiles = try? fm.contentsOfDirectory(atPath: artifactPath) {
            for f in topFiles {
                let lower = f.lowercased()
                if lower.hasSuffix(".pem") || lower.hasSuffix(".key") || lower == "id_rsa" || lower == "id_ed25519" {
                    return true
                }
            }
        }
        return false
    }
}
