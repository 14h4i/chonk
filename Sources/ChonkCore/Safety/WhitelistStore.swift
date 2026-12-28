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

    public static func isWhitelisted(path: String, rules: [String], homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path) -> Bool {
        let candidate = expandTilde(path, homeDirectory: homeDirectory)
        for rawRule in rules {
            let rule = expandTilde(rawRule, homeDirectory: homeDirectory)
            guard !rule.isEmpty else { continue }
            if rule.contains("*") {
                if wildcardMatch(text: candidate, pattern: rule) {
                    return true
                }
            } else if candidate == rule || candidate.hasPrefix(rule + "/") {
                return true
            }
        }
        return false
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
            return homeDirectory + String(input.dropFirst(1))
        }
        return (input as NSString).standardizingPath
    }

    private static func wildcardMatch(text: String, pattern: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
        guard let regex = try? NSRegularExpression(pattern: "^\(escaped)$") else {
            return false
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }
}
