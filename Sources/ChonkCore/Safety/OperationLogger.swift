import Foundation

public struct OperationLogger: Sendable {
    public let logFileURL: URL

    public init(logFileURL: URL? = nil) {
        if let logFileURL {
            self.logFileURL = logFileURL
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            self.logFileURL = home.appendingPathComponent("Library/Logs/chonk/operations.log")
        }
    }

    public var isLoggingDisabledByEnv: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["CHONK_NO_OPLOG"] == "1" || env["MO_NO_OPLOG"] == "1"
    }

    /// Copies the history written while the app was called Elom, once, so it still shows after the rename.
    public func importPreviousLog(
        from previousURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/elom/operations.log")
    ) {
        let fm = FileManager.default
        guard !isLoggingDisabledByEnv,
              !fm.fileExists(atPath: logFileURL.path),
              fm.fileExists(atPath: previousURL.path) else { return }
        try? fm.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: previousURL, to: logFileURL)
    }

    public func record(_ entry: OperationLogEntry) {
        guard !isLoggingDisabledByEnv else { return }
        let fm = FileManager.default
        let dir = logFileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let lineData = try? encoder.encode(entry),
              var line = String(data: lineData, encoding: .utf8) else {
            return
        }
        line.append("\n")

        if let data = line.data(using: .utf8) {
            if fm.fileExists(atPath: logFileURL.path),
               let handle = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: logFileURL, options: .atomic)
            }
        }
    }

    public func loadEntries(limit: Int = 500) -> [OperationLogEntry] {
        guard FileManager.default.fileExists(atPath: logFileURL.path),
              let content = try? String(contentsOf: logFileURL, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let parsed = lines.compactMap { line -> OperationLogEntry? in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(OperationLogEntry.self, from: data)
        }
        return Array(parsed.suffix(limit).reversed())
    }

    public func exportJSON(entries: [OperationLogEntry]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }
}
