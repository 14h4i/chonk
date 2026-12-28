import Foundation

public enum WhitelistError: Error, LocalizedError, Sendable {
    case unreadableWhitelistFile(path: String)

    public var errorDescription: String? {
        switch self {
        case .unreadableWhitelistFile(let path):
            return "Protection whitelist at \(path) could not be read. Operations stopped fail-closed."
        }
    }
}

public struct WhitelistStore: Sendable {
    public let fileURL: URL
    /// List saved while the app was called Elom. It stays in force until a new list is saved.
    private let previousFileURL: URL?

    public init(fileURL: URL? = nil, previousFileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
            self.previousFileURL = previousFileURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.fileURL = home.appendingPathComponent(".config/chonk/whitelist")
            self.previousFileURL = previousFileURL ?? home.appendingPathComponent(".config/elom/whitelist")
        }
    }

    public static var defaultProtectedPatterns: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/Library/Application Support/MobileSync/Backup",
            "\(home)/Parallels",
            "\(home)/Virtual Machines.localized"
        ]
    }

    /// Loads whitelist entries. Fails closed if the current or previous whitelist exists on disk yet cannot be read.
    public func loadEntries() throws -> [String] {
        let fm = FileManager.default
        for url in [fileURL, previousFileURL].compactMap({ $0 }) where fm.fileExists(atPath: url.path) {
            guard fm.isReadableFile(atPath: url.path),
                  let content = try? String(contentsOf: url, encoding: .utf8) else {
                throw WhitelistError.unreadableWhitelistFile(path: url.path)
            }
            return Self.parse(content)
        }

        // Fallback import if user already configured Mole's ~/.config/mole/whitelist
        let moleURL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".config/mole/whitelist")
        if fm.fileExists(atPath: moleURL.path),
           let content = try? String(contentsOf: moleURL, encoding: .utf8) {
            return Self.parse(content)
        }

        return Self.defaultProtectedPatterns
    }

    public func saveEntries(_ entries: [String]) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let cleaned = entries
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let header = "# Chonk Protection Whitelist (one path or prefix per line)\n"
        let body = cleaned.joined(separator: "\n") + (cleaned.isEmpty ? "" : "\n")
        try (header + body).write(to: fileURL, atomically: true, encoding: .utf8)
    }

    /// Why `path` must not be removed, or nil when no rule stands in the way.
    /// Pass `includingContents: false` for the Trash, whose contents are checked one by one instead.
    public static func protectionReason(
        for path: String,
        rules: [String],
        includingContents: Bool = true,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String? {
        if isWhitelisted(path: path, rules: rules, homeDirectory: homeDirectory) { return "Protected by whitelist" }
        if includingContents, containsWhitelisted(path: path, rules: rules, homeDirectory: homeDirectory) {
            return "Contains a protected path"
        }
        return nil
    }

    /// True when `path` matches a rule or lies inside something a rule protects.
    public static func isWhitelisted(path: String, rules: [String], homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> Bool {
        let candidate = comparable(expandTilde(path, homeDirectory: homeDirectory))
        return rules.contains { rawRule in
            let rule = comparable(expandTilde(rawRule, homeDirectory: homeDirectory))
            guard !rule.isEmpty else { return false }
            if rule.contains("*") { return wildcardMatcher(rule)(candidate) }
            return candidate == rule || candidate.hasPrefix(rule + "/")
        }
    }

    /// True when removing the folder at `path` would also remove something a rule protects.
    static func containsWhitelisted(path: String, rules: [String], homeDirectory: String) -> Bool {
        let expanded = expandTilde(path, homeDirectory: homeDirectory)
        let folder = comparable(expanded) + "/"
        var matchers: [(String) -> Bool] = []
        for rawRule in rules {
            let rule = comparable(expandTilde(rawRule, homeDirectory: homeDirectory))
            guard let star = rule.firstIndex(of: "*") else {
                if rule.hasPrefix(folder) { return true }
                continue
            }
            // Skips rules that can only match somewhere else, so most folders need no listing
            let fixed = rule[..<star]
            if fixed.hasPrefix(folder) || folder.hasPrefix(fixed) { matchers.append(wildcardMatcher(rule)) }
        }

        var info = stat()
        guard !matchers.isEmpty, lstat(expanded, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return false }
        // Only the names on disk tell whether a wildcard matches. A folder that can't be listed counts as protected.
        guard let names = try? FileManager.default.subpathsOfDirectory(atPath: expanded) else { return true }
        return names.contains { name in
            let item = folder + comparable(name)
            return matchers.contains { $0(item) }
        }
    }

    private static func parse(_ content: String) -> [String] {
        content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private static func expandTilde(_ input: String, homeDirectory: String) -> String {
        if input == "~" { return homeDirectory }
        if input.hasPrefix("~/") {
            return (homeDirectory + String(input.dropFirst(1)) as NSString).standardizingPath
        }
        return (input as NSString).standardizingPath
    }

    /// macOS usually ignores case and how accents are encoded, so rules do too.
    private static func comparable(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Matches what the pattern names and everything inside it.
    private static func wildcardMatcher(_ pattern: String) -> (String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        // A rule that can't be understood protects everything instead of nothing
        guard let regex = try? NSRegularExpression(pattern: "\\A\(escaped)(/.*)?\\z", options: .dotMatchesLineSeparators) else {
            return { _ in true }
        }
        return { regex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }
}
