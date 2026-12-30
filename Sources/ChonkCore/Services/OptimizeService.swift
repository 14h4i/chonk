import Foundation
import AppKit

public struct OptimizeService: Sendable {
    public let logger: OperationLogger

    public init(logger: OperationLogger = OperationLogger()) {
        self.logger = logger
    }

    public func defaultTasks() -> [OptimizeTaskItem] {
        let touchIDEnabled = Self.isTouchIDForSudoConfigured()
        return [
            OptimizeTaskItem(
                id: "quicklook_refresh",
                category: "Finder",
                title: "Refresh Quick Look previews",
                detail: "Runs qlmanage -r and qlmanage -r cache to fix stale or blank file previews.",
                requiresAdmin: false,
                isSelected: true
            ),
            OptimizeTaskItem(
                id: "font_cache_user",
                category: "Fonts",
                title: "Rebuild the font cache",
                detail: "Clears corrupted per-user font caches without removing installed fonts.",
                requiresAdmin: false,
                isSelected: true
            ),
            OptimizeTaskItem(
                id: "sqlite_vacuum",
                category: "Databases",
                title: "Compact the download history",
                detail: "Shrinks the list macOS keeps of files you downloaded. Skipped while Safari or Mail is open.",
                requiresAdmin: false,
                isSelected: true
            ),
            OptimizeTaskItem(
                id: "dns_flush",
                category: "Network",
                title: "Flush the DNS cache",
                detail: "Clears stale DNS records via dscacheutil -flushcache & mDNSResponder SIGHUP.",
                requiresAdmin: true,
                isSelected: false
            ),
            OptimizeTaskItem(
                id: "launchservices_rebuild",
                category: "Finder",
                title: "Clean up the Open With menu",
                detail: "Removes duplicate or ghost apps from Finder's 'Open With' menu.",
                requiresAdmin: false,
                isSelected: false
            ),
            OptimizeTaskItem(
                id: "spotlight_status",
                category: "Search and disk",
                title: "Check the Spotlight index",
                detail: "Checks mdutil -s / without wiping or forcing a full Spotlight re-index.",
                requiresAdmin: false,
                isSelected: true
            ),
            OptimizeTaskItem(
                id: "disk_verify",
                category: "Search and disk",
                title: "Check the startup disk",
                detail: "Runs non-destructive diskutil verifyVolume / check.",
                requiresAdmin: false,
                isSelected: false
            ),
            OptimizeTaskItem(
                id: "touchid_sudo",
                category: "Security",
                title: "Use Touch ID for sudo in Terminal",
                detail: touchIDEnabled
                    ? "Already configured in /etc/pam.d/sudo_local (survives macOS updates)."
                    : "Creates /etc/pam.d/sudo_local with pam_tid.so so sudo prompts Touch ID.",
                requiresAdmin: true,
                isSelected: false,
                status: touchIDEnabled ? .skipped : .ready,
                statusNote: touchIDEnabled ? "Touch ID for sudo is already active" : nil
            )
        ]
    }

    public func diagnosePerformance(snapshot: SystemStatusSnapshot?) -> [String] {
        guard let snapshot else {
            return ["Collecting live system baseline…"]
        }
        var findings: [String] = []
        if let hot = snapshot.topProcesses.first, hot.cpuPercent > 85 {
            findings.append("High CPU process detected: \(hot.name) (\(String(format: "%.1f%%", hot.cpuPercent)))")
        } else {
            findings.append("No sustained runaway CPU bottleneck detected.")
        }

        if snapshot.memory.pressure != .nominal {
            findings.append("Memory pressure is \(snapshot.memory.pressure.rawValue) (Swap used: \(ChonkFormat.bytes(snapshot.memory.swapUsedBytes))).")
        } else {
            findings.append("Memory pressure is Nominal (\(ChonkFormat.bytes(snapshot.memory.availableBytes)) available).")
        }

        let freeRatio = snapshot.disk.totalBytes > 0
            ? Double(snapshot.disk.importantAvailableBytes) / Double(snapshot.disk.totalBytes)
            : 1.0
        if freeRatio < 0.10 {
            findings.append("Low startup disk headroom (<10% available) — APFS swap & updates may slow down.")
        } else {
            findings.append("Startup disk headroom is healthy (\(ChonkFormat.bytes(snapshot.disk.importantAvailableBytes)) available).")
        }
        return findings
    }

    public func executeTasks(
        _ tasks: [OptimizeTaskItem],
        dryRun: Bool,
        onProgress: ProgressHandler? = nil
    ) -> [OptimizeTaskItem] {
        var updated = tasks
        var appliedIDs: [String] = []

        let selected = updated.indices.filter { updated[$0].isSelected }
        for (step, idx) in selected.enumerated() {
            onProgress?(step + 1, selected.count)
            let task = updated[idx]
            if dryRun {
                updated[idx].status = .completed
                updated[idx].statusNote = "Dry-run preview: ready to execute"
                appliedIDs.append(task.id)
                continue
            }

            let (status, note) = runSingleTask(task)
            updated[idx].status = status
            updated[idx].statusNote = note
            if status == .completed {
                appliedIDs.append(task.id)
            }
        }

        logger.record(
            OperationLogEntry(
                action: "optimize",
                dryRun: dryRun,
                mode: "Bounded Maintenance",
                itemCount: appliedIDs.count,
                bytesReclaimed: 0,
                paths: appliedIDs,
                notes: updated.compactMap { t in t.statusNote.map { "\(t.id): \($0)" } }
            )
        )
        return updated
    }

    private func runSingleTask(_ task: OptimizeTaskItem) -> (OptimizeTaskStatus, String) {
        switch task.id {
        case "quicklook_refresh":
            _ = ShellRunner.run(executable: "/usr/bin/qlmanage", arguments: ["-r"], timeoutSeconds: 10)
            let res = ShellRunner.run(executable: "/usr/bin/qlmanage", arguments: ["-r", "cache"], timeoutSeconds: 10)
            return res.exitCode == 0
                ? (.completed, "QuickLook generators & thumbnail cache refreshed")
                : (.failed, res.stderr)

        case "font_cache_user":
            let res = ShellRunner.run(executable: "/usr/bin/atsutil", arguments: ["databases", "-removeUser"], timeoutSeconds: 15)
            return res.exitCode == 0
                ? (.completed, "User font cache cleared")
                : (.failed, res.stderr)

        case "sqlite_vacuum":
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let blockers = ["com.apple.Safari", "com.apple.mail"].filter { running.contains($0) }
            if !blockers.isEmpty {
                return (.skipped, "Close running apps before SQLite vacuum: \(blockers.joined(separator: ", "))")
            }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let lsQuarantineDB = "\(home)/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2"
            if FileManager.default.isWritableFile(atPath: lsQuarantineDB) {
                let res = ShellRunner.run(executable: "/usr/bin/sqlite3", arguments: [lsQuarantineDB, "VACUUM;"], timeoutSeconds: 15)
                return res.exitCode == 0
                    ? (.completed, "Compacted LaunchServices Quarantine SQLite database")
                    : (.skipped, "Database busy or locked; left untouched")
            }
            return (.skipped, "No fragmented user SQLite database needed compaction")

        case "dns_flush":
            let out = ShellRunner.runWithAdminPrompt(
                shellCommand: "/usr/bin/dscacheutil -flushcache && /usr/bin/killall -HUP mDNSResponder"
            )
            return out.exitCode == 0
                ? (.completed, "DNS cache flushed & mDNSResponder signaled")
                : (.skipped, out.stderr.isEmpty ? "Cancelled or declined admin prompt" : out.stderr)

        case "launchservices_rebuild":
            let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
            guard FileManager.default.isExecutableFile(atPath: lsregister) else {
                return (.skipped, "lsregister helper not available at legacy path on this macOS build")
            }
            let res = ShellRunner.run(
                executable: lsregister,
                arguments: ["-gc"],
                timeoutSeconds: 25
            )
            return res.exitCode == 0
                ? (.completed, "LaunchServices garbage collection completed")
                : (.failed, res.stderr)

        case "spotlight_status":
            let res = ShellRunner.run(executable: "/usr/bin/mdutil", arguments: ["-s", "/"], timeoutSeconds: 8)
            let summary = res.stdout.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return (.completed, summary.isEmpty ? "Spotlight checked" : summary)

        case "disk_verify":
            let res = ShellRunner.run(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", "/"], timeoutSeconds: 30)
            return res.exitCode == 0
                ? (.completed, "Startup volume verified OK")
                : (.skipped, "Live startup volume busy or timed out; run Disk Utility First Aid if needed")

        case "touchid_sudo":
            if Self.isTouchIDForSudoConfigured() {
                return (.skipped, "Touch ID for sudo is already enabled in /etc/pam.d/sudo_local")
            }
            let cmd = "printf '# sudo_local: local config file which survives system update\\nauth       sufficient     pam_tid.so\\n' > /etc/pam.d/sudo_local && chmod 444 /etc/pam.d/sudo_local"
            let res = ShellRunner.runWithAdminPrompt(shellCommand: cmd)
            return res.exitCode == 0
                ? (.completed, "Enabled Touch ID in /etc/pam.d/sudo_local")
                : (.skipped, res.stderr.isEmpty ? "Admin prompt cancelled" : res.stderr)

        default:
            return (.skipped, "Unknown task")
        }
    }

    public static func isTouchIDForSudoConfigured() -> Bool {
        for path in ["/etc/pam.d/sudo_local", "/etc/pam.d/sudo"] {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                for line in text.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if !trimmed.hasPrefix("#") && trimmed.contains("pam_tid.so") {
                        return true
                    }
                }
            }
        }
        return false
    }

    public func runDoctorChecks(snapshot: SystemStatusSnapshot?) -> [DoctorCheckItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path

        // 1. Full Disk Access probe (Safari or TCC protected directory readability)
        let fdaProbePaths = ["\(home)/Library/Safari", "\(home)/Library/Messages"]
        let existingProbes = fdaProbePaths.filter { fm.fileExists(atPath: $0) }
        let hasFDA = existingProbes.isEmpty || existingProbes.contains { (try? fm.contentsOfDirectory(atPath: $0)) != nil }

        // 2. Memory pressure
        let memPassed = (snapshot?.memory.pressure ?? .nominal) == .nominal
        let memSummary = snapshot.map {
            "Pressure: \($0.memory.pressure.rawValue) · Available \(ChonkFormat.bytes($0.memory.availableBytes))"
        } ?? "Sampling memory…"

        // 3. Disk headroom
        let diskFreePct = snapshot.map { 100.0 - $0.disk.usedPercent } ?? 50.0
        let diskPassed = diskFreePct >= 10.0
        let diskSummary = snapshot.map {
            "\(ChonkFormat.bytes($0.disk.importantAvailableBytes)) free (\(String(format: "%.1f%%", diskFreePct)) headroom)"
        } ?? "Sampling startup disk…"

        // 4. Battery health
        let batCap = snapshot?.power.maxCapacityPercent ?? 100
        let batPassed = !(snapshot?.power.hasBattery ?? false) || batCap >= 80
        let batSummary: String
        if let snap = snapshot, snap.power.hasBattery {
            batSummary = "Max capacity \(batCap)% · \(snap.power.condition) · \(snap.power.cycleCount.map { "\($0) cycles" } ?? "—")"
        } else {
            batSummary = "Desktop AC power (no internal battery)"
        }

        // 5. Uptime / Restart check (<14 days recommended)
        let uptimeSec = snapshot?.uptimeSeconds ?? ProcessInfo.processInfo.systemUptime
        let uptimePassed = uptimeSec < 14 * 86_400
        let uptimeSummary = "System uptime \(ChonkFormat.uptime(uptimeSec))"

        // 6. Operations log writability
        let logDir = logger.logFileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let logWritable = fm.isWritableFile(atPath: logDir.path)

        return [
            DoctorCheckItem(
                id: "fda",
                title: "Full Disk Access",
                passed: hasFDA,
                summary: hasFDA ? "Granted — protected ~/Library caches & Safari folders are readable." : "Limited — grant Full Disk Access in System Settings › Privacy & Security for complete scans.",
                actionHint: hasFDA ? nil : "Open System Settings › Privacy & Security › Full Disk Access"
            ),
            DoctorCheckItem(
                id: "memory",
                title: "Memory pressure",
                passed: memPassed,
                summary: memSummary,
                actionHint: memPassed ? nil : "Inspect high-memory apps in Monitor › Processes"
            ),
            DoctorCheckItem(
                id: "disk",
                title: "Free space",
                passed: diskPassed,
                summary: diskSummary,
                actionHint: diskPassed ? nil : "Keep at least 10% free space for APFS swap & macOS updates"
            ),
            DoctorCheckItem(
                id: "battery",
                title: "Battery condition",
                passed: batPassed,
                summary: batSummary
            ),
            DoctorCheckItem(
                id: "uptime",
                title: "Time since restart",
                passed: uptimePassed,
                summary: uptimePassed ? "\(uptimeSummary) — fresh kernel state." : "\(uptimeSummary) — a periodic restart clears kernel caches & pending updates."
            ),
            DoctorCheckItem(
                id: "oplog",
                title: "History log",
                passed: logWritable,
                summary: logWritable ? "Writable at \(logger.logFileURL.path)" : "Cannot write operations log at \(logger.logFileURL.path)"
            )
        ]
    }
}
