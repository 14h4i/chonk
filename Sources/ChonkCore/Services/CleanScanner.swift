import Foundation

public struct CleanScanner: Sendable {
    public let whitelistStore: WhitelistStore

    public init(whitelistStore: WhitelistStore = WhitelistStore()) {
        self.whitelistStore = whitelistStore
    }

    public func scanAllCategories() throws -> [CleanupCandidate] {
        let whitelist = try whitelistStore.loadEntries()
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let installedBundleIDs = Self.collectInstalledBundleIdentifiers(home: home)

        var results: [CleanupCandidate] = []

        // 1. User Essentials: Per-app Caches, Logs, Saved Application State
        results.append(contentsOf: scanChildrenAsCandidates(
            directory: "\(home)/Library/Caches",
            category: .userEssentials,
            subtitlePrefix: "User app cache",
            riskTier: .safeRegenerable,
            defaultSelected: true,
            excludingPrefixes: [
                "CloudKit", "com.apple.Safari", "Google", "BraveSoftware",
                "Microsoft Edge", "Firefox", "Arc", "Homebrew", "pip", "go-build"
            ],
            whitelist: whitelist
        ))

        results.append(contentsOf: scanChildrenAsCandidates(
            directory: "\(home)/Library/Logs",
            category: .userEssentials,
            subtitlePrefix: "Application log",
            riskTier: .safeRegenerable,
            defaultSelected: true,
            excludingPrefixes: ["chonk", "elom", "mole"],
            whitelist: whitelist
        ))

        results.append(contentsOf: scanChildrenAsCandidates(
            directory: "\(home)/Library/Saved Application State",
            category: .userEssentials,
            subtitlePrefix: "Saved window state",
            riskTier: .safeRegenerable,
            defaultSelected: false,
            excludingPrefixes: [],
            whitelist: whitelist
        ))

        // 2. Browser Caches (strictly regenerable cache subpaths; never cookies/profiles/logins)
        let browserTargets: [(String, String)] = [
            ("Safari Network Cache", "\(home)/Library/Caches/com.apple.Safari"),
            ("Chrome Default Cache", "\(home)/Library/Caches/Google/Chrome/Default/Cache"),
            ("Chrome Code Cache", "\(home)/Library/Caches/Google/Chrome/Default/Code Cache"),
            ("Brave Browser Cache", "\(home)/Library/Caches/BraveSoftware/Brave-Browser/Default/Cache"),
            ("Microsoft Edge Cache", "\(home)/Library/Caches/Microsoft Edge/Default/Cache"),
            ("Arc Browser Cache", "\(home)/Library/Caches/company.thebrowser.Browser"),
            ("Firefox Profiles Cache", "\(home)/Library/Caches/Firefox/Profiles")
        ]
        for (title, path) in browserTargets {
            if let candidate = measureSingleCandidate(
                path: path,
                category: .browsers,
                title: title,
                subtitle: "Regenerable browser cache (logins & cookies untouched)",
                riskTier: .safeRegenerable,
                defaultSelected: true,
                whitelist: whitelist
            ) {
                results.append(candidate)
            }
        }

        // 3. Developer Tool Caches
        let devTargets: [(String, String, String, Bool)] = [
            ("Xcode DerivedData", "\(home)/Library/Developer/Xcode/DerivedData", "Xcode intermediate build indexes & outputs", true),
            ("Xcode CoreSimulator Caches", "\(home)/Library/Developer/CoreSimulator/Caches", "iOS/watchOS simulator runtime caches", true),
            ("Xcode iOS DeviceSupport", "\(home)/Library/Developer/Xcode/iOS DeviceSupport", "Debug symbols for connected iOS versions", false),
            ("Homebrew Download Cache", "\(home)/Library/Caches/Homebrew", "Downloaded bottle & cask archives", true),
            ("npm Content Cache (_cacache)", "\(home)/.npm/_cacache", "npm tarball cache", true),
            ("Yarn Cache", "\(home)/Library/Caches/Yarn", "Yarn package archive cache", true),
            ("pnpm Store Cache", "\(home)/Library/pnpm/store", "pnpm content-addressable store", false),
            ("Cargo Registry Cache", "\(home)/.cargo/registry/cache", "Downloaded Rust crate archives", true),
            ("Go Build Cache", "\(home)/Library/Caches/go-build", "Compiled Go package build cache", true),
            ("Python pip Cache", "\(home)/Library/Caches/pip", "Downloaded wheel & source archives", true),
            ("Gradle Wrapper & Build Cache", "\(home)/.gradle/caches", "Gradle dependency & transform cache", false),
            ("CocoaPods Cache", "\(home)/Library/Caches/CocoaPods", "Podspec & tarball cache", true),
            ("SwiftPM Cache", "\(home)/Library/Caches/org.swift.swiftpm", "Swift Package Manager repository cache", true)
        ]
        for (title, path, subtitle, preselect) in devTargets {
            if let candidate = measureSingleCandidate(
                path: path,
                category: .developerTools,
                title: title,
                subtitle: subtitle,
                riskTier: preselect ? .safeRegenerable : .reviewRecommended,
                defaultSelected: preselect,
                whitelist: whitelist
            ) {
                results.append(candidate)
            }
        }

        // 4. Communication, Media & Design Caches (strictly regenerable caches, preserving chat history)
        let commTargets: [(String, String)] = [
            ("Slack Cache", "\(home)/Library/Application Support/Slack/Cache"),
            ("Slack Code Cache", "\(home)/Library/Application Support/Slack/Code Cache"),
            ("Discord Cache", "\(home)/Library/Application Support/discord/Cache"),
            ("Discord Code Cache", "\(home)/Library/Application Support/discord/Code Cache"),
            ("Figma Desktop Cache", "\(home)/Library/Application Support/Figma/DesktopProfile/v12/Cache"),
            ("Spotify Storage Cache", "\(home)/Library/Caches/com.spotify.client/Data"),
            ("Zoom Media Cache", "\(home)/Library/Caches/us.zoom.xos")
        ]
        for (title, path) in commTargets {
            if let candidate = measureSingleCandidate(
                path: path,
                category: .communicationAndDesign,
                title: title,
                subtitle: "Media & renderer cache (history & offline data preserved)",
                riskTier: .safeRegenerable,
                defaultSelected: true,
                whitelist: whitelist
            ) {
                results.append(candidate)
            }
        }

        // 5. Orphaned Leftovers from already-uninstalled apps
        results.append(contentsOf: scanOrphanedLeftovers(
            home: home,
            installedBundleIDs: installedBundleIDs,
            whitelist: whitelist
        ))

        // 6. System Data & Diagnostic Reports
        let sysTargets: [(String, String)] = [
            ("User Crash & Diagnostic Reports", "\(home)/Library/Logs/DiagnosticReports"),
            ("Old macOS Software Update Assets", "\(home)/Library/Updates")
        ]
        for (title, path) in sysTargets {
            if let candidate = measureSingleCandidate(
                path: path,
                category: .systemData,
                title: title,
                subtitle: "Diagnostic crash logs & completed update staging",
                riskTier: .safeRegenerable,
                defaultSelected: true,
                whitelist: whitelist
            ) {
                results.append(candidate)
            }
        }

        // 7. User Trash (~/.Trash — opt-in by default so accidental deletions stay safe)
        if let trashCandidate = measureSingleCandidate(
            path: "\(home)/.Trash",
            category: .trash,
            title: "Trash",
            subtitle: "Volume Trashes (/Volumes/*/.Trashes) are never touched",
            riskTier: .optInPersonalOrHeavy,
            defaultSelected: false,
            whitelist: whitelist,
            contentsOnlyCheck: true
        ) {
            results.append(trashCandidate)
        }

        return Self.withoutRepeats(results).sorted { $0.sizeBytes > $1.sizeBytes }
    }

    /// `~/Library/Caches` and `~/Library/Logs` are listed folder by folder, so a folder that also has its own
    /// named row would show up twice, and clearing one checkbox would leave the other selected. The named row stays.
    static func withoutRepeats(_ candidates: [CleanupCandidate]) -> [CleanupCandidate] {
        // Case can differ between the name on disk and the one listed here, e.g. "yarn" and "Yarn".
        let named = candidates.filter { $0.category != .userEssentials }.map { $0.path.lowercased() }
        return candidates.filter { candidate in
            guard candidate.category == .userEssentials else { return true }
            let path = candidate.path.lowercased()
            return !named.contains { $0 == path || $0.hasPrefix(path + "/") }
        }
    }

    /// Scans large personal/VM/model directories shown under 'Manage Separately' (never counted in cleanup total).
    public func scanManageSeparatelyItems() -> [ManageSeparatelyItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let targets: [(String, String, String)] = [
            ("iPhone & iPad Backups", "Manage in Finder device settings before removing", "\(home)/Library/Application Support/MobileSync/Backup"),
            ("Parallels Virtual Machines", "Inspect inside Parallels Desktop", "\(home)/Parallels"),
            ("UTM / VMware Virtual Machines", "Inspect in VM manager", "\(home)/Virtual Machines.localized"),
            ("Ollama Local LLM Weights", "Manage with `ollama list` / `ollama rm`", "\(home)/.ollama/models"),
            ("LM Studio Local Models", "Manage inside LM Studio", "\(home)/.lmstudio/models")
        ]
        var found: [ManageSeparatelyItem] = []
        for (title, hint, path) in targets where fm.fileExists(atPath: path) {
            let summary = DiskMeasurement.measurePath(path, maxVisitedItems: 10_000)
            if summary.sizeBytes >= 10 * 1024 * 1024 {
                found.append(ManageSeparatelyItem(title: title, ownerHint: hint, path: path, sizeBytes: summary.sizeBytes))
            }
        }
        return found.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private func measureSingleCandidate(
        path: String,
        category: CleanCategoryKind,
        title: String,
        subtitle: String,
        riskTier: RiskTier,
        defaultSelected: Bool,
        whitelist: [String],
        contentsOnlyCheck: Bool = false
    ) -> CleanupCandidate? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return nil }
        if contentsOnlyCheck {
            let items = (try? fm.contentsOfDirectory(atPath: path)) ?? []
            if items.isEmpty { return nil }
        }

        let protection = WhitelistStore.protectionReason(
            for: path, rules: whitelist, includingContents: !contentsOnlyCheck
        )
        let measured = DiskMeasurement.measurePath(path, maxVisitedItems: 25_000)
        guard measured.sizeBytes > 4096 else { return nil }
        let needsAdministrator = DeletionAccess.requiresAdministrator(path)

        return CleanupCandidate(
            category: category,
            title: title,
            subtitle: subtitle,
            path: path,
            sizeBytes: measured.sizeBytes,
            itemCount: measured.itemCount,
            lastModified: measured.latestModified,
            riskTier: riskTier,
            isSelected: defaultSelected && protection == nil && !needsAdministrator,
            skipReason: protection,
            requiresAdministrator: needsAdministrator
        )
    }

    private func scanChildrenAsCandidates(
        directory: String,
        category: CleanCategoryKind,
        subtitlePrefix: String,
        riskTier: RiskTier,
        defaultSelected: Bool,
        excludingPrefixes: [String],
        whitelist: [String]
    ) -> [CleanupCandidate] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: directory) else { return [] }
        var items: [CleanupCandidate] = []

        for name in children where !name.hasPrefix(".") {
            if name.hasPrefix("com.apple.") { continue }
            if excludingPrefixes.contains(where: { name.localizedCaseInsensitiveContains($0) }) {
                continue
            }
            let fullPath = "\(directory)/\(name)"
            let protection = WhitelistStore.protectionReason(for: fullPath, rules: whitelist)
            let summary = DiskMeasurement.measurePath(fullPath, maxVisitedItems: 12_000)
            guard summary.sizeBytes >= 64 * 1024 else { continue }
            let needsAdministrator = DeletionAccess.requiresAdministrator(fullPath)

            items.append(
                CleanupCandidate(
                    category: category,
                    title: name,
                    subtitle: "\(subtitlePrefix) · \(directory.replacingOccurrences(of: fm.homeDirectoryForCurrentUser.path, with: "~"))",
                    path: fullPath,
                    sizeBytes: summary.sizeBytes,
                    itemCount: summary.itemCount,
                    lastModified: summary.latestModified,
                    riskTier: riskTier,
                    isSelected: defaultSelected && protection == nil && !needsAdministrator,
                    skipReason: protection,
                    requiresAdministrator: needsAdministrator
                )
            )
        }
        return items
    }

    func scanOrphanedLeftovers(
        home: String,
        installedBundleIDs: Set<String>,
        whitelist: [String]
    ) -> [CleanupCandidate] {
        let fm = FileManager.default
        let containerDirs: [(String, String)] = [
            ("\(home)/Library/Containers", "Orphaned Sandbox Container"),
            ("\(home)/Library/Saved Application State", "Orphaned Saved State")
        ]

        var orphans: [CleanupCandidate] = []
        let cutoff = Date().addingTimeInterval(-14 * 86_400) // Only surface inactive >14 days

        for (dirPath, label) in containerDirs {
            guard let entries = try? fm.contentsOfDirectory(atPath: dirPath) else { continue }
            for entry in entries where entry.contains(".") && !entry.hasPrefix("com.apple.") {
                let baseID = entry.replacingOccurrences(of: ".savedState", with: "")
                // Require strict reverse-DNS pattern (at least 2 dots) and not matching any installed bundle ID
                guard baseID.filter({ $0 == "." }).count >= 2 else { continue }
                if installedBundleIDs.contains(baseID) { continue }
                if installedBundleIDs.contains(where: { baseID.hasPrefix($0 + ".") || $0.hasPrefix(baseID + ".") }) {
                    continue
                }

                let fullPath = "\(dirPath)/\(entry)"
                let summary = DiskMeasurement.measurePath(fullPath, maxVisitedItems: 8_000)
                guard summary.sizeBytes >= 128 * 1024 else { continue }
                if let mod = summary.latestModified, mod > cutoff {
                    continue
                }

                let protection = WhitelistStore.protectionReason(for: fullPath, rules: whitelist)
                    ?? (PathSafetyValidator.holdsDockerData(fullPath, homeDirectory: home) ? "Holds Docker data" : nil)
                orphans.append(
                    CleanupCandidate(
                        category: .orphanedLeftovers,
                        title: baseID,
                        subtitle: "\(label) — no matching installed .app found",
                        path: fullPath,
                        sizeBytes: summary.sizeBytes,
                        itemCount: summary.itemCount,
                        lastModified: summary.latestModified,
                        riskTier: .reviewRecommended,
                        isSelected: false, // Review-before-delete for leftovers
                        skipReason: protection,
                        requiresAdministrator: DeletionAccess.requiresAdministrator(fullPath)
                    )
                )
            }
        }
        return orphans
    }

    public static func collectInstalledBundleIdentifiers(home: String) -> Set<String> {
        let fm = FileManager.default
        let appRoots = [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            "\(home)/Applications"
        ]
        var ids = Set<String>()
        for root in appRoots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items {
                let full = "\(root)/\(item)"
                if item.hasSuffix(".app") {
                    if let bid = Bundle(path: full)?.bundleIdentifier {
                        ids.insert(bid)
                    }
                } else if let subItems = try? fm.contentsOfDirectory(atPath: full) {
                    for sub in subItems where sub.hasSuffix(".app") {
                        if let bid = Bundle(path: "\(full)/\(sub)")?.bundleIdentifier {
                            ids.insert(bid)
                        }
                    }
                }
            }
        }
        return ids
    }
}
