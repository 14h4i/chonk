import Foundation
import Darwin

/// Refuses the deletion when any of `paths` was touched within `minimumIdle`, checked right before removal.
public struct ActivityGuard: Hashable, Sendable, Codable {
    public let paths: [String]
    public let minimumIdle: TimeInterval

    public init(paths: [String], minimumIdle: TimeInterval) {
        self.paths = paths
        self.minimumIdle = minimumIdle
    }

    func isIdle(now: Date = Date()) -> Bool {
        let cutoff = now.addingTimeInterval(-minimumIdle)
        return paths.allSatisfy { path in
            var st = stat()
            if lstat(path, &st) != 0 { return errno == ENOENT }
            let summary = DiskMeasurement.measurePath(path, maxVisitedItems: 50_000)
            // A partial walk may have missed the newest file, so it counts as active.
            guard summary.status == .complete, let latest = summary.latestModified else { return false }
            return latest < cutoff
        }
    }
}

public struct DeletionRequestItem: Hashable, Sendable, Codable {
    public let path: String
    public let expectedSizeBytes: UInt64
    public let capturedIdentity: FileIdentitySnapshot?
    /// Overrides the batch mode for this item, e.g. the Trash itself can only be emptied permanently.
    public let modeOverride: DeletionMode?
    public let activityGuard: ActivityGuard?
    /// Set only when the user uninstalls Docker. Its data holds every image, container and volume.
    public let allowsDockerData: Bool

    public init(
        path: String,
        expectedSizeBytes: UInt64,
        capturedIdentity: FileIdentitySnapshot? = nil,
        modeOverride: DeletionMode? = nil,
        activityGuard: ActivityGuard? = nil,
        allowsDockerData: Bool = false
    ) {
        self.path = path
        self.expectedSizeBytes = expectedSizeBytes
        self.capturedIdentity = capturedIdentity ?? FileIdentitySnapshot.capture(atPath: path)
        self.modeOverride = modeOverride
        self.activityGuard = activityGuard
        self.allowsDockerData = allowsDockerData
    }

    /// Same item and same captured identity, deleted permanently instead of moved to the Trash.
    public func deletingPermanently() -> DeletionRequestItem {
        DeletionRequestItem(
            path: path,
            expectedSizeBytes: expectedSizeBytes,
            capturedIdentity: capturedIdentity,
            modeOverride: .permanent,
            activityGuard: activityGuard,
            allowsDockerData: allowsDockerData
        )
    }
}

public enum DeletionPrivilege: Sendable {
    case currentUser
    /// Asks for the administrator password once, then removes the whole batch.
    case administrator
}

public struct FileDeletionExecutor: Sendable {
    public typealias AdministratorRunner = @Sendable (_ shellCommand: String) -> ShellRunner.CommandOutput

    public let whitelistStore: WhitelistStore
    public let logger: OperationLogger
    private let trashDirectory: String
    private let home: String
    private let runAsAdministrator: AdministratorRunner

    public init(
        whitelistStore: WhitelistStore = WhitelistStore(),
        logger: OperationLogger = OperationLogger(),
        trashDirectory: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path,
        home: String = DockerDesktop.userHome,
        runAsAdministrator: @escaping AdministratorRunner = {
            // Leaves time to type the password.
            ShellRunner.runWithAdminPrompt(shellCommand: $0, timeoutSeconds: 300)
        }
    ) {
        self.whitelistStore = whitelistStore
        self.logger = logger
        self.trashDirectory = (trashDirectory as NSString).standardizingPath
        self.home = home
        self.runAsAdministrator = runAsAdministrator
    }

    private struct ValidatedItem {
        let item: DeletionRequestItem
        let path: String
        let identity: FileIdentitySnapshot
        let mode: DeletionMode
    }

    private struct Outcome {
        var processed: [String] = []
        var failures: [DeletionFailure] = []
        var bytesMovedToTrash: UInt64 = 0
        var bytesFreed: UInt64 = 0
        var modes: Set<DeletionMode> = []

        mutating func succeed(_ target: ValidatedItem) {
            processed.append(target.path)
            addBytes(target.item.expectedSizeBytes, mode: target.mode)
        }

        mutating func addBytes(_ bytes: UInt64, mode: DeletionMode) {
            modes.insert(mode)
            switch mode {
            case .moveToTrash: bytesMovedToTrash += bytes
            case .permanent: bytesFreed += bytes
            }
        }

        mutating func fail(_ item: DeletionRequestItem, path: String, _ cause: (kind: DeletionSkipKind, reason: String)) {
            failures.append(DeletionFailure(path: path, kind: cause.kind, reason: cause.reason, item: item))
        }
    }

    public func execute(
        operation: String,
        items: [DeletionRequestItem],
        mode: DeletionMode,
        dryRun: Bool,
        privilege: DeletionPrivilege = .currentUser,
        onProgress: ProgressHandler? = nil
    ) throws -> DeletionBatchResult {
        // Fail-closed if whitelist is unreadable
        let whitelistRules = try whitelistStore.loadEntries()
        let holdsMovedDockerData = DockerDesktop.movedDataCheck(home: home)
        var outcome = Outcome()
        var administratorBatch: [ValidatedItem] = []

        for (index, item) in items.enumerated() {
            // Items removed as an administrator go in one step at the end.
            if privilege == .currentUser { onProgress?(index + 1, items.count) }
            // Comes first, because it can take seconds and `validate` must run right before the removal.
            // What the user already threw away can still be emptied from the Trash.
            let path = (item.path as NSString).standardizingPath
            let isInTrash = path == trashDirectory || path.hasPrefix(trashDirectory + "/")
            if !item.allowsDockerData, !isInTrash, holdsMovedDockerData(path) {
                outcome.fail(item, path: path, (.refused, PathSafetyValidator.dockerDataReason))
                continue
            }
            guard let target = validate(item, batchMode: mode, whitelistRules: whitelistRules, outcome: &outcome) else {
                continue
            }
            if dryRun {
                outcome.succeed(target)
            } else if target.path == trashDirectory {
                emptyTrash(
                    target, whitelistRules: whitelistRules, outcome: &outcome,
                    onProgress: items.count == 1 ? onProgress : nil
                )
            } else if privilege == .administrator {
                administratorBatch.append(target)
            } else {
                remove(target, outcome: &outcome)
            }
        }
        if !administratorBatch.isEmpty {
            removeAsAdministrator(administratorBatch, outcome: &outcome)
        }

        let loggedMode = outcome.modes.count == 1 ? outcome.modes.first ?? mode : mode
        logger.record(
            OperationLogEntry(
                action: operation,
                dryRun: dryRun,
                mode: loggedMode.rawValue,
                itemCount: outcome.processed.count,
                bytesReclaimed: outcome.bytesMovedToTrash + outcome.bytesFreed,
                bytesFreed: outcome.bytesFreed,
                paths: outcome.processed,
                notes: outcome.failures.map { "\($0.path): \($0.reason)" }
            )
        )

        return DeletionBatchResult(
            operation: operation,
            dryRun: dryRun,
            deletionMode: mode,
            processedPaths: outcome.processed,
            failures: outcome.failures,
            bytesMovedToTrash: outcome.bytesMovedToTrash,
            bytesFreed: outcome.bytesFreed
        )
    }

    private func validate(
        _ item: DeletionRequestItem,
        batchMode: DeletionMode,
        whitelistRules: [String],
        outcome: inout Outcome
    ) -> ValidatedItem? {
        let path = (item.path as NSString).standardizingPath
        let mode = item.modeOverride ?? batchMode

        if let reason = WhitelistStore.protectionReason(
            for: path, rules: whitelistRules, includingContents: path != trashDirectory
        ) {
            outcome.fail(item, path: path, (.whitelisted, reason))
            return nil
        }
        if case .refused(let reason) = PathSafetyValidator.validateForDeletion(
            path, allowingDockerData: item.allowsDockerData
        ) {
            outcome.fail(item, path: path, (.refused, reason))
            return nil
        }
        if path == trashDirectory && mode == .moveToTrash {
            outcome.fail(item, path: path, (.refused, "The Trash can only be emptied permanently"))
            return nil
        }
        guard let identity = FileIdentitySnapshot.capture(atPath: path) else {
            outcome.fail(item, path: path, (.missing, "Item no longer exists"))
            return nil
        }
        if let expected = item.capturedIdentity, expected != identity {
            outcome.fail(item, path: path, (.changed, "File identity changed since scan; skipped for safety"))
            return nil
        }
        if let activityGuard = item.activityGuard, !activityGuard.isIdle() {
            outcome.fail(item, path: path, (.changed, "Used recently; skipped for safety"))
            return nil
        }
        return ValidatedItem(item: item, path: path, identity: identity, mode: mode)
    }

    private func remove(_ target: ValidatedItem, outcome: inout Outcome) {
        let url = URL(fileURLWithPath: target.path)
        do {
            switch target.mode {
            case .moveToTrash:
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            case .permanent:
                try FileManager.default.removeItem(at: url)
            }
            outcome.succeed(target)
        } catch {
            outcome.fail(target.item, path: target.path, DeletionAccess.classify(
                error, path: target.path, mode: target.mode, allowingDockerData: target.item.allowsDockerData
            ))
        }
    }

    /// Removes what is inside the Trash and keeps the Trash folder itself.
    private func emptyTrash(
        _ trash: ValidatedItem,
        whitelistRules: [String],
        outcome: inout Outcome,
        onProgress: ProgressHandler?
    ) {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: trashDirectory)
        } catch {
            outcome.fail(trash.item, path: trash.path, (.blockedBySystem, DeletionAccess.privacyBlockReason))
            return
        }

        var contents = Outcome()
        for (index, name) in names.enumerated() where name != ".DS_Store" {
            onProgress?(index + 1, names.count)
            let path = "\(trashDirectory)/\(name)"
            let item = DeletionRequestItem(
                path: path,
                expectedSizeBytes: DiskMeasurement.measurePath(path).sizeBytes,
                modeOverride: .permanent
            )
            if let target = validate(item, batchMode: .permanent, whitelistRules: whitelistRules, outcome: &contents) {
                remove(target, outcome: &contents)
            }
        }
        outcome.addBytes(contents.bytesFreed, mode: .permanent)
        outcome.failures += contents.failures
        if contents.failures.isEmpty {
            outcome.processed.append(trash.path)
        }
    }

    // MARK: - Administrator batch

    private func removeAsAdministrator(_ batch: [ValidatedItem], outcome: inout Outcome) {
        let trashIdentity = FileIdentitySnapshot.capture(atPath: trashDirectory)
        var approved: [ValidatedItem] = []
        for target in batch {
            if case .refused(let reason) = PathSafetyValidator.validateForAdministratorDeletion(
                target.path, allowingDockerData: target.item.allowsDockerData
            ) {
                outcome.fail(target.item, path: target.path, (.blockedBySystem, reason))
            } else if target.mode == .moveToTrash && trashIdentity?.device != target.identity.device {
                outcome.fail(target.item, path: target.path, (.failed, "On another volume, so it cannot move to your Trash"))
            } else {
                approved.append(target)
            }
        }
        guard !approved.isEmpty else { return }

        let output = runAsAdministrator(administratorScript(for: approved))
        // `do shell script` separates output lines with carriage returns.
        var messages: [Int: String] = [:]
        for line in output.stdout.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", maxSplits: 1).map(String.init)
            if let index = fields.first.flatMap(Int.init) {
                messages[index] = fields.count > 1 ? fields[1] : ""
            }
        }

        for (index, target) in approved.enumerated() {
            // The disk decides whether it worked, not only the script's report. An app may already have
            // recreated its cache folder, which shows up as a new identity after a clean report.
            let current = FileIdentitySnapshot.capture(atPath: target.path)
            if current == nil || (current != target.identity && messages[index] == "") {
                outcome.succeed(target)
            } else if current != target.identity {
                outcome.fail(target.item, path: target.path, (.changed, "File identity changed; skipped for safety"))
            } else if let message = messages[index] {
                let blocked = message.localizedCaseInsensitiveContains("not permitted")
                outcome.fail(
                    target.item,
                    path: target.path,
                    blocked ? (.blockedBySystem, DeletionAccess.privacyBlockReason) : (.failed, message.isEmpty ? "Could not be removed" : message)
                )
            } else {
                let cancelled = output.stderr.contains("-128")
                let reason = cancelled ? "Administrator request was cancelled" : "Administrator request did not complete"
                outcome.fail(target.item, path: target.path, (.needsAdministrator, reason))
            }
        }
    }

    /// Prints one "<index> <message>" line per item. Every item's device and inode are compared again as root,
    /// so a path swapped while the password dialog was open is left alone.
    private func administratorScript(for batch: [ValidatedItem]) -> String {
        var script = """
        TRASH=\(Self.shellQuoted(trashDirectory))
        chonk_same() { [ "$(/usr/bin/stat -f '%d:%i' "$1" 2>/dev/null)" = "$2" ]; }
        chonk_report() { printf '%s %s\\n' "$1" "$(printf '%s' "$2" | /usr/bin/tr '\\r\\n' '  ' | /usr/bin/cut -c1-160)"; }
        chonk_trash() {
          chonk_same "$2" "$3" || { chonk_report "$1" 'File identity changed; skipped for safety'; return; }
          if [ ! -d "$TRASH" ] || [ -L "$TRASH" ]; then chonk_report "$1" 'Trash folder is unavailable'; return; fi
          dest="$TRASH/$4$5"; n=2
          while [ -e "$dest" ] || [ -L "$dest" ]; do dest="$TRASH/$4 $n$5"; n=$((n+1)); done
          message=$(/bin/mv "$2" "$dest" 2>&1); chonk_report "$1" "$message"
        }
        chonk_delete() {
          chonk_same "$2" "$3" || { chonk_report "$1" 'File identity changed; skipped for safety'; return; }
          message=$(/bin/rm -rf "$2" 2>&1); chonk_report "$1" "$message"
        }

        """
        for (index, target) in batch.enumerated() {
            let identity = "\(target.identity.device):\(target.identity.inode)"
            let path = Self.shellQuoted(target.path)
            switch target.mode {
            case .moveToTrash:
                let name = (target.path as NSString).lastPathComponent as NSString
                let ext = name.pathExtension.isEmpty ? "" : ".\(name.pathExtension)"
                let base = Self.shellQuoted(name.deletingPathExtension)
                script += "chonk_trash \(index) \(path) \(identity) \(base) \(Self.shellQuoted(ext))\n"
            case .permanent:
                script += "chonk_delete \(index) \(path) \(identity)\n"
            }
        }
        return script
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

public enum ShellRunner {
    public struct CommandOutput: Sendable {
        public let exitCode: Int32
        public let stdout: String
        public let stderr: String
    }

    public static func run(
        executable: String,
        arguments: [String] = [],
        timeoutSeconds: TimeInterval = 20
    ) -> CommandOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return CommandOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
        let output = PipeReader(outPipe)
        let errors = PipeReader(errPipe)

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if process.isRunning {
            process.terminate()
            return CommandOutput(exitCode: 124, stdout: "", stderr: "Command timed out after \(Int(timeoutSeconds))s")
        }

        return CommandOutput(
            exitCode: process.terminationStatus,
            stdout: output.text(),
            stderr: errors.text()
        )
    }

    /// Reads a pipe while the command runs. A command stops once it has written about 64 KB that nobody has read.
    private final class PipeReader: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private let reachedEnd = DispatchSemaphore(value: 0)

        init(_ pipe: Pipe) {
            let handle = pipe.fileHandleForReading
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    lock.withLock { data.append(chunk) }
                }
                reachedEnd.signal()
            }
        }

        /// Call after the command has exited. A background child can hold the pipe open, so the wait is short.
        func text() -> String {
            _ = reachedEnd.wait(timeout: .now() + 2)
            return lock.withLock { String(decoding: data, as: UTF8.self) }
        }
    }

    /// Prompts macOS native authentication dialog (supports Touch ID / Apple Watch / Admin password) for single bounded admin commands.
    public static func runWithAdminPrompt(shellCommand: String, timeoutSeconds: TimeInterval = 60) -> CommandOutput {
        let source = appleScript(for: shellCommand) + " with administrator privileges"
        return run(executable: "/usr/bin/osascript", arguments: ["-e", source], timeoutSeconds: timeoutSeconds)
    }

    static func appleScript(for shellCommand: String) -> String {
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\""
    }
}
