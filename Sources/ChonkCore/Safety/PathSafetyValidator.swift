import Foundation
import Darwin

public enum PathSafetyDecision: Equatable, Sendable {
    case allowed
    case refused(reason: String)
}

public struct FileIdentitySnapshot: Hashable, Sendable, Codable {
    public let device: dev_t
    public let inode: ino_t
    public let isSymbolicLink: Bool

    public static func capture(atPath path: String) -> FileIdentitySnapshot? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        let isLink = (st.st_mode & S_IFMT) == S_IFLNK
        return FileIdentitySnapshot(device: st.st_dev, inode: st.st_ino, isSymbolicLink: isLink)
    }
}

public enum PathSafetyValidator {
    private static let immutableSystemPrefixes: [String] = [
        "/System",
        "/bin",
        "/sbin",
        "/usr/bin",
        "/usr/sbin",
        "/usr/lib",
        "/usr/libexec",
        "/Library/Apple",
        "/private/var/db",
        "/var/db",
        "/etc",
        "/private/etc",
        "/dev",
        "/Network"
    ]

    private static let sensitiveFilenameMarkers: [String] = [
        "login data",
        "keychain",
        "id_rsa",
        "id_ed25519",
        "bookmarks.plist",
        "cookies.binarycookies"
    ]

    /// `allowingDockerData` is only for uninstalling Docker itself.
    public static func validateForDeletion(
        _ rawPath: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        allowingDockerData: Bool = false
    ) -> PathSafetyDecision {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .refused(reason: "Empty path")
        }
        guard trimmed.hasPrefix("/") else {
            return .refused(reason: "Relative paths are never accepted for deletion")
        }
        if trimmed.contains("\0") || trimmed.split(separator: "/").contains("..") {
            return .refused(reason: "Path traversal or NUL byte refused")
        }

        let standardized = (trimmed as NSString).standardizingPath
        let normalizedHome = (homeDirectory as NSString).standardizingPath

        // Never delete top-level root, /Users, home root, or primary user content roots themselves
        let exactForbiddenRoots: Set<String> = [
            "/",
            "/Users",
            "/Applications",
            "/Library",
            "/Volumes",
            "/private",
            "/private/tmp",
            "/tmp",
            normalizedHome,
            "\(normalizedHome)/Desktop",
            "\(normalizedHome)/Documents",
            "\(normalizedHome)/Downloads",
            "\(normalizedHome)/Pictures",
            "\(normalizedHome)/Music",
            "\(normalizedHome)/Movies",
            "\(normalizedHome)/Library",
            "\(normalizedHome)/Library/Application Support",
            "\(normalizedHome)/Library/Caches",
            "\(normalizedHome)/Library/Containers",
            "\(normalizedHome)/Library/Group Containers",
            "\(normalizedHome)/Library/Preferences",
            "\(normalizedHome)/Library/LaunchAgents"
        ]

        if exactForbiddenRoots.contains(standardized) {
            return .refused(reason: "Top-level root directory is protected")
        }

        for prefix in immutableSystemPrefixes {
            if standardized == prefix || standardized.hasPrefix(prefix + "/") {
                return .refused(reason: "Protected macOS system path (\(prefix))")
            }
        }

        let protectedUserSubtrees: [String] = [
            "\(normalizedHome)/.ssh",
            "\(normalizedHome)/.gnupg",
            "\(normalizedHome)/.aws",
            "\(normalizedHome)/.kube",
            "\(normalizedHome)/Library/Keychains",
            "\(normalizedHome)/Library/Accounts",
            "\(normalizedHome)/Library/Mail",
            "\(normalizedHome)/Library/Messages",
            "\(normalizedHome)/Library/Mobile Documents",
            "\(normalizedHome)/Library/Photos"
        ]

        for subtree in protectedUserSubtrees {
            if standardized == subtree || standardized.hasPrefix(subtree + "/") {
                return .refused(reason: "Protected user credentials or personal store (\(URL(fileURLWithPath: subtree).lastPathComponent))")
            }
        }

        if let reason = claudeMemoryRefusal(standardized, home: normalizedHome) {
            return .refused(reason: reason)
        }

        let lowerLast = URL(fileURLWithPath: standardized).lastPathComponent.lowercased()
        for marker in sensitiveFilenameMarkers where lowerLast == marker {
            return .refused(reason: "Protected credential or bookmark store (\(lowerLast))")
        }

        if !allowingDockerData, holdsDockerData(standardized, homeDirectory: normalizedHome) {
            return .refused(reason: dockerDataReason)
        }

        // Verify parent directory resolved realpath does not point into SIP / system roots
        let parentPath = (standardized as NSString).deletingLastPathComponent
        let resolvedParent = URL(fileURLWithPath: parentPath).resolvingSymlinksInPath().path
        for prefix in immutableSystemPrefixes {
            if resolvedParent == prefix || resolvedParent.hasPrefix(prefix + "/") {
                return .refused(reason: "Parent resolves inside protected system root (\(prefix))")
            }
        }

        return .allowed
    }

    /// Administrator rights bypass the file permissions that normally protect shared folders, so this
    /// route is limited to the places Chonk actually cleans.
    public static func validateForAdministratorDeletion(
        _ rawPath: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        allowingDockerData: Bool = false
    ) -> PathSafetyDecision {
        if case .refused(let reason) = validateForDeletion(
            rawPath, homeDirectory: homeDirectory, allowingDockerData: allowingDockerData
        ) {
            return .refused(reason: reason)
        }
        guard rawPath.rangeOfCharacter(from: .controlCharacters) == nil else {
            return .refused(reason: "Unsupported characters in path")
        }

        let path = (rawPath as NSString).standardizingPath
        let home = (homeDirectory as NSString).standardizingPath
        if path.hasPrefix(home + "/") { return .allowed }

        let components = path.split(separator: "/").map(String.init)
        if components.first == "Applications", path.hasSuffix(".app"), (2...3).contains(components.count) {
            return .allowed
        }
        let helperFolders = ["LaunchAgents", "LaunchDaemons", "PrivilegedHelperTools"]
        if components.count == 3, components[0] == "Library", helperFolders.contains(components[1]) {
            return .allowed
        }
        return .refused(reason: "Owned by the system or another user — Chonk does not remove this location")
    }

    public static let dockerDataReason = "Holds all Docker images, containers and volumes. Clean it from the Docker screen"

    /// True for Docker Desktop's data, a folder that holds it, and a disk image moved to another place.
    /// `FileDeletionExecutor` also looks for a moved one inside a folder, which takes too long for a screen.
    public static func holdsDockerData(
        _ path: String,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> Bool {
        // The same comparison as for protected paths, which follows links and ignores capitals.
        let folder = DockerDesktop.dataFolder(home: homeDirectory)
        if WhitelistStore.protectionReason(for: path, rules: [folder], homeDirectory: homeDirectory) != nil { return true }
        let name = (path as NSString).lastPathComponent.lowercased()
        // One the user already threw away can still be emptied from the Trash.
        return DockerDesktop.diskImageNames.contains(name) && !path.hasPrefix("\(homeDirectory)/.Trash/")
    }

    /// Claude Code keeps each project's memory next to its session transcripts.
    private static func claudeMemoryRefusal(_ path: String, home: String) -> String? {
        let claudeRoot = "\(home)/.claude"
        let projectsRoot = "\(claudeRoot)/projects"
        if path == claudeRoot || path == projectsRoot {
            return "Contains Claude Code memories and settings"
        }
        guard path.hasPrefix(projectsRoot + "/") else { return nil }
        let inside = path.dropFirst(projectsRoot.count + 1).split(separator: "/")
        if inside.count >= 2 && inside[1].lowercased() == "memory" {
            return "Claude Code memory is protected"
        }
        if inside.count == 1 && FileManager.default.fileExists(atPath: "\(path)/memory") {
            return "Contains Claude Code memory"
        }
        return nil
    }
}
