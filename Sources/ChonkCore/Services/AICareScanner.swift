import Foundation
import Darwin

public struct AICareScanner: Sendable {
    public let whitelistStore: WhitelistStore
    private let homeDirectory: String

    public init(
        whitelistStore: WhitelistStore = WhitelistStore(),
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) {
        self.whitelistStore = whitelistStore
        self.homeDirectory = homeDirectory
    }

    public func scan(retentionWindow: AIRetentionWindow, now: Date = Date()) throws -> [AICareItem] {
        let whitelist = try whitelistStore.loadEntries()
        let home = homeDirectory
        var items: [AICareItem] = []

        // 1. Safe AI Tool Caches & Superseded CLI Releases (Pre-checked unless whitelisted)
        let cacheTargets: [(String, String, String)] = [
            ("Cursor", "Cursor Renderer & Code Cache", "\(home)/Library/Application Support/Cursor/Cache"),
            ("Cursor", "Cursor CachedData (Superseded V8 bytecode)", "\(home)/Library/Application Support/Cursor/CachedData"),
            ("Cursor", "Cursor CachedExtensionVSIXs", "\(home)/Library/Application Support/Cursor/CachedExtensionVSIXs"),
            ("Cursor", "Cursor Logs", "\(home)/Library/Application Support/Cursor/logs"),
            ("Claude", "Claude Desktop Cache", "\(home)/Library/Application Support/Claude/Cache"),
            ("Claude Code", "Claude Code Debug Logs", "\(home)/.claude/debug"),
            ("Codex", "Codex Temporary Logs", "\(home)/.codex/log"),
            ("OpenCode", "OpenCode Cache", "\(home)/.cache/opencode"),
            ("LM Studio", "LM Studio App Cache", "\(home)/.cache/lm-studio")
        ]

        for (tool, title, path) in cacheTargets {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let summary = DiskMeasurement.measurePath(path, maxVisitedItems: 15_000)
            guard summary.sizeBytes > 16 * 1024 else { continue }
            let isProtected = WhitelistStore.protectionReason(for: path, rules: whitelist) != nil
            items.append(
                AICareItem(
                    toolName: tool,
                    group: .cachesAndVersions,
                    title: title,
                    path: path,
                    sizeBytes: summary.sizeBytes,
                    lastModified: summary.latestModified,
                    riskTier: .safeRegenerable,
                    restoreNote: "Rebuilt automatically; chat history, memories, plans & models untouched.",
                    isSelected: !isProtected
                )
            )
        }

        // Superseded cursor-agent versions (keep newest directory, offer older versions)
        let cursorAgentVersionsDir = "\(home)/.cursor/agent/versions"
        if let versionEntries = try? FileManager.default.contentsOfDirectory(atPath: cursorAgentVersionsDir),
           versionEntries.count > 1 {
            let measuredVersions = versionEntries
                .filter { !$0.hasPrefix(".") }
                .map { name -> (String, String, MeasuredDirectorySummary) in
                    let p = "\(cursorAgentVersionsDir)/\(name)"
                    return (name, p, DiskMeasurement.measurePath(p, maxVisitedItems: 8_000))
                }
                .sorted { ($0.2.latestModified ?? .distantPast) > ($1.2.latestModified ?? .distantPast) }

            for (verName, verPath, summary) in measuredVersions.dropFirst() where summary.sizeBytes > 0 {
                let isProtected = WhitelistStore.protectionReason(for: verPath, rules: whitelist) != nil
                items.append(
                    AICareItem(
                        toolName: "Cursor Agent",
                        group: .cachesAndVersions,
                        title: "Superseded cursor-agent (\(verName))",
                        path: verPath,
                        sizeBytes: summary.sizeBytes,
                        lastModified: summary.latestModified,
                        riskTier: .safeRegenerable,
                        restoreNote: "Newest cursor-agent release is preserved.",
                        isSelected: !isProtected
                    )
                )
            }
        }

        // 2. Expired Sessions past Retention Window (NEVER touch sessions active within last 24h; always unchecked by default)
        if retentionWindow != .doNotList {
            let activeCutoff = now.addingTimeInterval(-AICareItem.activeSessionWindow)
            let retentionCutoff = now.addingTimeInterval(-Double(retentionWindow.rawValue) * 86_400)
            let cutoff = min(activeCutoff, retentionCutoff)

            // Claude Code keeps memory/ beside the transcripts, so only the transcripts of each project are listed.
            let claudeProjects = "\(home)/.claude/projects"
            for project in Self.visibleChildren(of: claudeProjects) {
                let projectPath = "\(claudeProjects)/\(project)"
                let expired = Self.claudeSessions(inProject: projectPath).compactMap { Self.expiredSession($0, before: cutoff) }
                if let item = Self.sessionItem(
                    tool: "Claude Code",
                    title: "Claude Code · \(project) (\(expired.count) \(expired.count == 1 ? "session" : "sessions"))",
                    path: projectPath,
                    expired: expired,
                    retentionWindow: retentionWindow
                ) {
                    items.append(item)
                }
            }

            let sessionDirs: [(String, String)] = [
                ("Codex", "\(home)/.codex/sessions"),
                ("OpenCode", "\(home)/.local/share/opencode/storage/session"),
                ("Gemini CLI", "\(home)/.gemini/tmp")
            ]
            for (tool, rootPath) in sessionDirs {
                for child in Self.visibleChildren(of: rootPath) {
                    let fullPath = "\(rootPath)/\(child)"
                    let expired = [Self.expiredSession([fullPath], before: cutoff)].compactMap { $0 }
                    if let item = Self.sessionItem(
                        tool: tool,
                        title: "\(tool) Session (\(child))",
                        path: fullPath,
                        expired: expired,
                        retentionWindow: retentionWindow
                    ) {
                        items.append(item)
                    }
                }
            }
        }

        // 3. Stale Agent Worktrees
        let worktreeRoots: [(String, String)] = [
            ("Claude Code", "\(home)/.claude/worktrees"),
            ("Codex", "\(home)/.codex/worktrees")
        ]
        for (tool, rootPath) in worktreeRoots {
            guard let children = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else { continue }
            for child in children where !child.hasPrefix(".") {
                let fullPath = "\(rootPath)/\(child)"
                let summary = DiskMeasurement.measurePath(fullPath, maxVisitedItems: 10_000)
                guard summary.sizeBytes > 0 else { continue }
                items.append(
                    AICareItem(
                        toolName: tool,
                        group: .worktrees,
                        title: "\(tool) Worktree (\(child))",
                        path: fullPath,
                        sizeBytes: summary.sizeBytes,
                        lastModified: summary.latestModified,
                        riskTier: .reviewRecommended,
                        restoreNote: "Verify uncommitted edits before removing an isolated worktree.",
                        isSelected: false
                    )
                )
            }
        }

        // 4. Local LLM & Embedding Models (Opt-in only — high re-download cost)
        let modelLocations: [(String, String, String)] = [
            ("Ollama", "Ollama Local Model Blobs", "\(home)/.ollama/models"),
            ("LM Studio", "LM Studio GGUF/MLX Models", "\(home)/.lmstudio/models"),
            ("HuggingFace", "HuggingFace Hub Model Cache", "\(home)/.cache/huggingface/hub")
        ]
        for (tool, title, path) in modelLocations {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let summary = DiskMeasurement.measurePath(path, maxVisitedItems: 10_000)
            guard summary.sizeBytes > 1024 * 1024 else { continue }
            items.append(
                AICareItem(
                    toolName: tool,
                    group: .localModels,
                    title: title,
                    path: path,
                    sizeBytes: summary.sizeBytes,
                    lastModified: summary.latestModified,
                    riskTier: .optInPersonalOrHeavy,
                    restoreNote: "Large local model weights; re-downloading requires gigabytes of bandwidth.",
                    isSelected: false
                )
            )
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func visibleChildren(of directory: String) -> [String] {
        let children = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return children.filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Groups `<id>.jsonl` with its `<id>/` side folder. Anything else in the project folder is not a session.
    static func claudeSessions(inProject projectPath: String) -> [[String]] {
        var sessions: [String: [String]] = [:]
        for name in visibleChildren(of: projectPath) {
            let path = "\(projectPath)/\(name)"
            var st = stat()
            guard lstat(path, &st) == 0 else { continue }
            let type = st.st_mode & S_IFMT
            if type == S_IFREG && name.hasSuffix(".jsonl") {
                sessions[String(name.dropLast(".jsonl".count)), default: []].append(path)
            } else if type == S_IFDIR && UUID(uuidString: name) != nil {
                sessions[name, default: []].append(path)
            }
        }
        return sessions.sorted { $0.key < $1.key }.map(\.value)
    }

    /// Nil when any file of the session is newer than `cutoff`, or when that could not be fully checked.
    private static func expiredSession(_ paths: [String], before cutoff: Date) -> (session: AISession, lastModified: Date)? {
        var files: [AISessionFile] = []
        var latest = Date.distantPast
        for path in paths {
            let summary = DiskMeasurement.measurePath(path, maxVisitedItems: 50_000)
            guard summary.status == .complete, let modified = summary.latestModified, modified < cutoff else { return nil }
            files.append(AISessionFile(path: path, sizeBytes: summary.sizeBytes))
            latest = max(latest, modified)
        }
        return files.isEmpty ? nil : (AISession(files: files), latest)
    }

    private static func sessionItem(
        tool: String,
        title: String,
        path: String,
        expired: [(session: AISession, lastModified: Date)],
        retentionWindow: AIRetentionWindow
    ) -> AICareItem? {
        let size = expired.reduce(UInt64(0)) { $0 + $1.session.sizeBytes }
        guard size > 32 * 1024 else { return nil }
        return AICareItem(
            toolName: tool,
            group: .expiredSessions,
            title: title,
            path: path,
            sizeBytes: size,
            lastModified: expired.map(\.lastModified).max(),
            riskTier: .optInPersonalOrHeavy,
            restoreNote: "Transcripts older than \(retentionWindow.rawValue)d (inactive >24h). Unchecked until you confirm.",
            sessions: expired.map(\.session),
            isSelected: false
        )
    }
}
