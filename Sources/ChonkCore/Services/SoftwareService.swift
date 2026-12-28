import Foundation
import AppKit

public struct SoftwareService: Sendable {
    public init() {}

    public func scanInstalledApps(includePersonalDataByDefault: Bool = false) -> [InstalledAppInfo] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "\(home)/Applications"]
        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))

        // Collect all installed bundle IDs to detect shared Group Containers
        var allAppsRaw: [(url: URL, bundleID: String, name: String, version: String)] = []
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in items where entry.hasSuffix(".app") {
                let appURL = URL(fileURLWithPath: "\(root)/\(entry)")
                guard let bundle = Bundle(url: appURL),
                      let bid = bundle.bundleIdentifier else { continue }
                let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? appURL.deletingPathExtension().lastPathComponent
                let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
                    ?? "—"
                allAppsRaw.append((appURL, bid, displayName, version))
            }
        }

        let allBundleIDs = Set(allAppsRaw.map(\.bundleID))
        var results: [InstalledAppInfo] = []

        for raw in allAppsRaw {
            let isApple = raw.bundleID.hasPrefix("com.apple.") || raw.url.path.hasPrefix("/System/")
            let appSummary = DiskMeasurement.measurePath(raw.url.path, maxVisitedItems: 20_000)
            let arch = Self.detectAppArchitecture(appURL: raw.url)
            let lastUsed = Self.readLastUsedDate(for: raw.url)

            var associated: [AppAssociatedItem] = [
                AppAssociatedItem(
                    kind: .appBundle,
                    path: raw.url.path,
                    sizeBytes: appSummary.sizeBytes,
                    sharedWithOtherApps: false,
                    isSelected: !isApple,
                    requiresAdministrator: DeletionAccess.requiresAdministrator(raw.url.path)
                )
            ]

            associated.append(contentsOf: discoverAssociatedFiles(
                appName: raw.name,
                bundleID: raw.bundleID,
                home: home,
                allInstalledBundleIDs: allBundleIDs,
                selectPersonalData: includePersonalDataByDefault
            ))

            results.append(
                InstalledAppInfo(
                    name: raw.name,
                    bundleIdentifier: raw.bundleID,
                    version: raw.version,
                    bundlePath: raw.url.path,
                    architecture: arch,
                    appSizeBytes: appSummary.sizeBytes,
                    lastUsedDate: lastUsed ?? appSummary.latestModified,
                    isSystemOrAppleApp: isApple,
                    isRunning: runningBundleIDs.contains(raw.bundleID),
                    associatedItems: associated
                )
            )
        }

        return results.sorted { $0.totalFootprintBytes > $1.totalFootprintBytes }
    }

    private func discoverAssociatedFiles(
        appName: String,
        bundleID: String,
        home: String,
        allInstalledBundleIDs: Set<String>,
        selectPersonalData: Bool
    ) -> [AppAssociatedItem] {
        let fm = FileManager.default
        var found: [AppAssociatedItem] = []

        let directCandidates: [(AssociatedFileKind, String)] = [
            (.cache, "\(home)/Library/Caches/\(bundleID)"),
            (.cache, "\(home)/Library/Caches/\(appName)"),
            (.cache, "\(home)/Library/Logs/\(bundleID)"),
            (.cache, "\(home)/Library/Logs/\(appName)"),
            (.cache, "\(home)/Library/HTTPStorages/\(bundleID)"),
            (.savedState, "\(home)/Library/Saved Application State/\(bundleID).savedState"),
            (.savedState, "\(home)/Library/WebKit/\(bundleID)"),
            (.preferences, "\(home)/Library/Preferences/\(bundleID).plist"),
            (.applicationSupport, "\(home)/Library/Application Support/\(bundleID)"),
            (.applicationSupport, "\(home)/Library/Application Support/\(appName)"),
            (.container, "\(home)/Library/Containers/\(bundleID)")
        ]

        var seenPaths = Set<String>()
        for (kind, path) in directCandidates {
            let std = (path as NSString).standardizingPath
            guard seenPaths.insert(std).inserted, fm.fileExists(atPath: std) else { continue }
            let summary = DiskMeasurement.measurePath(std, maxVisitedItems: 8_000)
            let preselect = kind.isPersonalData ? selectPersonalData : true
            found.append(
                AppAssociatedItem(
                    kind: kind,
                    path: std,
                    sizeBytes: summary.sizeBytes,
                    sharedWithOtherApps: false,
                    isSelected: preselect,
                    requiresAdministrator: DeletionAccess.requiresAdministrator(std)
                )
            )
        }

        // Group Containers — protect shared vendor groups when sibling apps from same vendor remain installed!
        let groupRoot = "\(home)/Library/Group Containers"
        if let groups = try? fm.contentsOfDirectory(atPath: groupRoot) {
            let vendorPrefix = bundleID.split(separator: ".").prefix(2).joined(separator: ".")
            let otherAppsShareVendor = allInstalledBundleIDs.contains {
                $0 != bundleID && !vendorPrefix.isEmpty && $0.hasPrefix(vendorPrefix + ".")
            }
            for grp in groups where grp.localizedCaseInsensitiveContains(bundleID) {
                let full = "\(groupRoot)/\(grp)"
                guard seenPaths.insert(full).inserted else { continue }
                let summary = DiskMeasurement.measurePath(full, maxVisitedItems: 6_000)
                found.append(
                    AppAssociatedItem(
                        kind: .groupContainer,
                        path: full,
                        sizeBytes: summary.sizeBytes,
                        sharedWithOtherApps: otherAppsShareVendor,
                        isSelected: false, // Other apps may share a Group Container
                        requiresAdministrator: DeletionAccess.requiresAdministrator(full)
                    )
                )
            }
        }

        // LaunchAgents & Privileged Helpers matching bundleID
        let launchDirs = [
            "\(home)/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons",
            "/Library/PrivilegedHelperTools"
        ]
        for dir in launchDirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in files where file.localizedCaseInsensitiveContains(bundleID) {
                let full = "\(dir)/\(file)"
                guard seenPaths.insert(full).inserted else { continue }
                let summary = DiskMeasurement.measurePath(full, maxVisitedItems: 500)
                found.append(
                    AppAssociatedItem(
                        kind: .launchAgent,
                        path: full,
                        sizeBytes: summary.sizeBytes,
                        sharedWithOtherApps: false,
                        isSelected: dir.hasPrefix(home), // User LaunchAgents preselected; root helpers require review
                        requiresAdministrator: DeletionAccess.requiresAdministrator(full)
                    )
                )
            }
        }

        return found
    }

    public static func detectAppArchitecture(appURL: URL) -> AppArchitectureKind {
        guard let bundle = Bundle(url: appURL),
              let execURL = bundle.executableURL else {
            return .unknown
        }
        let slices = MachOUniversalInspector.inspectArchitectures(atPath: execURL.path)
        let hasArm = slices.contains { $0.architectureName == "arm64" || $0.architectureName == "arm64e" }
        let hasX86 = slices.contains { $0.architectureName == "x86_64" }
        if hasArm && hasX86 { return .universal }
        if hasArm { return .appleSilicon }
        if hasX86 { return .intel }
        return .unknown
    }

    private static func readLastUsedDate(for url: URL) -> Date? {
        guard let mdItem = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
              let attr = MDItemCopyAttribute(mdItem, kMDItemLastUsedDate) else {
            return nil
        }
        return attr as? Date
    }

    // MARK: - Software Updates (Homebrew Formulae + Casks + Mac App Store)

    public func checkOutdatedSoftware() -> [OutdatedSoftwareItem] {
        var items: [OutdatedSoftwareItem] = []

        if let brewPath = Self.locateExecutable(["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]) {
            let output = ShellRunner.run(executable: brewPath, arguments: ["outdated", "--json=v2"], timeoutSeconds: 15)
            if output.exitCode == 0, let data = output.stdout.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let formulae = json["formulae"] as? [[String: Any]] {
                    for f in formulae {
                        let name = f["name"] as? String ?? "unknown"
                        let installed = (f["installed_versions"] as? [String])?.joined(separator: ", ") ?? "?"
                        let current = f["current_version"] as? String ?? "?"
                        items.append(
                            OutdatedSoftwareItem(
                                id: "brew-formula:\(name)",
                                name: name,
                                currentVersion: installed,
                                latestVersion: current,
                                channel: .homebrewFormula,
                                updateCommandPreview: "\(brewPath) upgrade \(name)"
                            )
                        )
                    }
                }
                if let casks = json["casks"] as? [[String: Any]] {
                    for c in casks {
                        let name = c["name"] as? String ?? "unknown"
                        let installed = (c["installed_versions"] as? [String])?.joined(separator: ", ")
                            ?? (c["installed_versions"] as? String) ?? "?"
                        let current = c["current_version"] as? String ?? "?"
                        items.append(
                            OutdatedSoftwareItem(
                                id: "brew-cask:\(name)",
                                name: name,
                                currentVersion: installed,
                                latestVersion: current,
                                channel: .homebrewCask,
                                updateCommandPreview: "\(brewPath) upgrade --cask \(name)"
                            )
                        )
                    }
                }
            }
        }

        if let masPath = Self.locateExecutable(["/opt/homebrew/bin/mas", "/usr/local/bin/mas"]) {
            let output = ShellRunner.run(executable: masPath, arguments: ["outdated"], timeoutSeconds: 12)
            if output.exitCode == 0 {
                for line in output.stdout.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { continue }
                    let parts = trimmed.split(separator: " ", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { continue }
                    let appID = parts[0]
                    items.append(
                        OutdatedSoftwareItem(
                            id: "mas:\(appID)",
                            name: parts[1],
                            currentVersion: "Installed",
                            latestVersion: "App Store Update",
                            channel: .appStore,
                            updateCommandPreview: "\(masPath) upgrade \(appID)"
                        )
                    )
                }
            }
        }

        return items
    }

    public func runSoftwareUpdate(_ item: OutdatedSoftwareItem) -> (success: Bool, message: String) {
        let parts = item.updateCommandPreview.split(separator: " ").map(String.init)
        guard let executable = parts.first else { return (false, "Invalid update command") }
        let res = ShellRunner.run(executable: executable, arguments: Array(parts.dropFirst()), timeoutSeconds: 180)
        if res.exitCode == 0 {
            return (true, "Updated \(item.name) to \(item.latestVersion)")
        } else {
            return (false, res.stderr.isEmpty ? res.stdout : res.stderr)
        }
    }

    // MARK: - Startup LaunchAgents & Daemons

    public func scanStartupItems() -> [StartupItemInfo] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let loadedOut = ShellRunner.run(executable: "/bin/launchctl", arguments: ["list"], timeoutSeconds: 5)
        let loadedLabels: Set<String> = Set(
            loadedOut.stdout.components(separatedBy: .newlines).compactMap { line in
                let cols = line.split(whereSeparator: \.isWhitespace)
                return cols.count >= 3 ? String(cols[2]) : nil
            }
        )

        let scopes: [(StartupScope, String)] = [
            (.userAgent, "\(home)/Library/LaunchAgents"),
            (.systemAgent, "/Library/LaunchAgents"),
            (.systemDaemon, "/Library/LaunchDaemons")
        ]

        var items: [StartupItemInfo] = []
        for (scope, folder) in scopes {
            guard let files = try? fm.contentsOfDirectory(atPath: folder) else { continue }
            for file in files where file.hasSuffix(".plist") {
                let fullPath = "\(folder)/\(file)"
                guard let dict = NSDictionary(contentsOfFile: fullPath) as? [String: Any] else { continue }
                let label = (dict["Label"] as? String) ?? file.replacingOccurrences(of: ".plist", with: "")
                if label.hasPrefix("com.apple.") { continue }

                let program: String? = (dict["Program"] as? String)
                    ?? (dict["ProgramArguments"] as? [String])?.first
                let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
                let keepAlive = (dict["KeepAlive"] as? Bool) ?? (dict["KeepAlive"] != nil)
                let ownerExists = program.map { fm.fileExists(atPath: $0) } ?? true

                items.append(
                    StartupItemInfo(
                        label: label,
                        plistPath: fullPath,
                        programPath: program,
                        scope: scope,
                        runAtLoad: runAtLoad,
                        keepAlive: keepAlive,
                        isLoaded: loadedLabels.contains(label),
                        ownerExists: ownerExists
                    )
                )
            }
        }
        return items.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    public func setUserAgentLoaded(_ item: StartupItemInfo, shouldLoad: Bool) -> (success: Bool, message: String) {
        guard item.scope == .userAgent else {
            return (false, "System LaunchAgents/Daemons are shown read-only unless managed via vendor tools.")
        }
        let uid = getuid()
        let args = shouldLoad
            ? ["bootstrap", "gui/\(uid)", item.plistPath]
            : ["bootout", "gui/\(uid)", item.plistPath]
        let res = ShellRunner.run(executable: "/bin/launchctl", arguments: args, timeoutSeconds: 8)
        if res.exitCode == 0 {
            return (true, shouldLoad ? "Loaded \(item.label)" : "Unloaded \(item.label)")
        }
        return (false, res.stderr.isEmpty ? "launchctl exited with \(res.exitCode)" : res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func locateExecutable(_ candidates: [String]) -> String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
