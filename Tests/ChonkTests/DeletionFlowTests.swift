import Testing
import Foundation
@testable import ChonkCore

/// Everything here lives in one throwaway folder. It sits under ~/Library/Caches because the administrator
/// route only accepts paths in the places Chonk cleans.
private final class Sandbox: @unchecked Sendable {
    let root: URL
    let trash: URL
    let whitelist: WhitelistStore
    let logger: OperationLogger
    private let fm = FileManager.default

    init() throws {
        root = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/local.chonk.tests-\(UUID().uuidString)")
        trash = root.appendingPathComponent("FakeTrash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        whitelist = WhitelistStore(fileURL: root.appendingPathComponent("whitelist"))
        try whitelist.saveEntries([])
        logger = OperationLogger(logFileURL: root.appendingPathComponent("operations.log"))
    }

    deinit {
        // Folders locked by a test must be writable again before they can be removed.
        if let all = fm.enumerator(atPath: root.path) {
            for case let name as String in all { chmod(root.appendingPathComponent(name).path, 0o755) }
        }
        try? fm.removeItem(at: root)
    }

    func executor(home: String = DockerDesktop.userHome, admin: @escaping FileDeletionExecutor.AdministratorRunner = { _ in
        Issue.record("Administrator prompt was not expected")
        return ShellRunner.CommandOutput(exitCode: 1, stdout: "", stderr: "")
    }) -> FileDeletionExecutor {
        FileDeletionExecutor(whitelistStore: whitelist, logger: logger, trashDirectory: trash.path, home: home, runAsAdministrator: admin)
    }

    /// A folder the user cannot move, which fails the same way as one owned by root.
    func lockedFolder(_ name: String) throws -> String {
        let url = root.appendingPathComponent(name)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: url.appendingPathComponent("blob"))
        chmod(url.path, 0o555)
        return url.path
    }

    /// Runs the real script through the real AppleScript quoting; only the password step is left out.
    func grantAndRun(unlocking paths: [String]) -> FileDeletionExecutor.AdministratorRunner {
        { command in
            for path in paths { chmod(path, 0o755) }
            return ShellRunner.run(executable: "/usr/bin/osascript", arguments: ["-e", ShellRunner.appleScript(for: command)])
        }
    }

    func exists(_ path: String) -> Bool { FileIdentitySnapshot.capture(atPath: path) != nil }
}

@Suite("Deletion failures, administrator route and Trash")
struct DeletionFlowTests {
    @Test("A folder that holds a protected path is kept", arguments: ["App/keep", "App/keep/", "app/KEEP", "*/keep", "App/k*"])
    func keepsFolderHoldingProtectedPath(rule: String) throws {
        let box = try Sandbox()
        for name in ["App/keep", "App-extra"] {
            let folder = box.root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 10).write(to: folder.appendingPathComponent("file"))
        }
        try box.whitelist.saveEntries(["\(box.root.path)/\(rule)"])
        let items = ["App", "App-extra"].map {
            DeletionRequestItem(path: box.root.appendingPathComponent($0).path, expectedSizeBytes: 10)
        }

        // The administrator route must refuse it before asking for a password
        for privilege in [DeletionPrivilege.administrator, .currentUser] {
            let refused = try box.executor().execute(
                operation: "test", items: [items[0]], mode: .permanent, dryRun: false, privilege: privilege
            )
            #expect(refused.failures.map(\.kind) == [.whitelisted] && refused.processedPaths.isEmpty)
        }
        let result = try box.executor().execute(operation: "test", items: items, mode: .permanent, dryRun: false)
        #expect(result.failures.map(\.kind) == [.whitelisted])
        #expect(box.exists(box.root.appendingPathComponent("App/keep/file").path))
        #expect(!box.exists(items[1].path))
    }

    /// `real/App/keep` is the protected folder and `link` points to `real`.
    @Test("Protection works through links", arguments: [
        ("link/App/keep", "real/App"), ("link/App/keep", "real/App/keep"), ("link/App", "real/App/keep"),
        ("real/App/keep", "link/App"), ("real/App/keep", "link/App/keep"),
        ("link/*/keep", "real/App"), ("link/App/k*", "real/App/keep"), ("real/*/keep", "link/App"),
        ("link", "real/App"), ("link", "link"), ("link/App/not-there-yet", "real/App")
    ])
    func protectsThroughLinks(rule: String, target: String) throws {
        let box = try Sandbox()
        let fm = FileManager.default, file = box.root.appendingPathComponent("real/App/keep/file").path
        try fm.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(count: 10).write(to: URL(fileURLWithPath: file))
        try fm.createSymbolicLink(atPath: box.root.appendingPathComponent("link").path, withDestinationPath: "real")
        try box.whitelist.saveEntries(["\(box.root.path)/\(rule)"])

        let path = box.root.appendingPathComponent(target).path
        let result = try box.executor().execute(
            operation: "test", items: [DeletionRequestItem(path: path, expectedSizeBytes: 10)], mode: .permanent, dryRun: false
        )
        #expect(result.failures.map(\.kind) == [.whitelisted])
        #expect(box.exists(path) && box.exists(file))
    }

    @Test("A link to a protected folder can go, because the folder stays")
    func removesLinkToProtectedFolder() throws {
        let box = try Sandbox()
        let real = box.root.appendingPathComponent("real").path, link = box.root.appendingPathComponent("App/link").path
        for folder in ["real", "App"] {
            try FileManager.default.createDirectory(at: box.root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: real)
        try box.whitelist.saveEntries([real])
        let result = try box.executor().execute(
            operation: "test", items: [DeletionRequestItem(path: link, expectedSizeBytes: 1)], mode: .permanent, dryRun: false
        )
        #expect(result.failures.isEmpty && !box.exists(link) && box.exists(real))
    }

    @Test("With a wildcard rule, a folder that can't be checked is kept")
    func keepsUnreadableFolderUnderWildcard() throws {
        let box = try Sandbox()
        let folder = box.root.appendingPathComponent("App"), locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        chmod(locked.path, 0o000)
        defer { chmod(locked.path, 0o755) }
        try box.whitelist.saveEntries(["\(box.root.path)/*/keep"])
        let result = try box.executor().execute(
            operation: "test", items: [DeletionRequestItem(path: folder.path, expectedSizeBytes: 1)], mode: .permanent, dryRun: false
        )
        #expect(result.failures.map(\.kind) == [.whitelisted])
        #expect(box.exists(locked.path))
    }

    @Test("Emptying the Trash keeps only what is protected inside it")
    func emptyTrashKeepsProtectedItems() throws {
        let box = try Sandbox()
        for name in ["old", "folder/keep"] {
            try FileManager.default.createDirectory(at: box.trash.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try box.whitelist.saveEntries([box.trash.appendingPathComponent("folder/keep").path])
        let result = try box.executor().execute(
            operation: "test",
            items: [DeletionRequestItem(path: box.trash.path, expectedSizeBytes: 1, modeOverride: .permanent)],
            mode: .permanent, dryRun: false
        )
        #expect(result.failures.map(\.kind) == [.whitelisted])
        #expect(box.exists(box.trash.appendingPathComponent("folder/keep").path))
        #expect(!box.exists(box.trash.appendingPathComponent("old").path))
    }

    @Test("Items the user cannot move are reported as needing an administrator and stay in place")
    func reportsAdministratorNeed() throws {
        let box = try Sandbox()
        let locked = try box.lockedFolder("node-gyp")
        #expect(DeletionAccess.requiresAdministrator(locked))
        #expect(!DeletionAccess.requiresAdministrator(box.trash.path))

        for mode in DeletionMode.allCases {
            let result = try box.executor().execute(
                operation: "test", items: [DeletionRequestItem(path: locked, expectedSizeBytes: 4096)], mode: mode, dryRun: false
            )
            #expect(result.processedPaths.isEmpty)
            #expect(result.failures.map(\.kind) == [.needsAdministrator])
            #expect(result.summary == "Nothing was removed · 1 not removed")
            #expect(box.exists(locked + "/blob"))
        }
    }

    @Test("Ownership decides who may write when macOS hides it behind a privacy error")
    func ownershipRules() {
        func allowed(_ owner: uid_t, _ group: gid_t, _ mode: mode_t) -> Bool {
            DeletionAccess.ownershipAllowsWrite(owner: owner, group: group, mode: mode, uid: 501, groups: [20, 80])
        }
        #expect(!allowed(0, 0, 0o755))   // App Store and pkg installs
        #expect(!allowed(0, 0, 0o775))   // group-writable, but for a group the user is not in
        #expect(!allowed(0, 80, 0o755))
        #expect(allowed(0, 80, 0o775))
        #expect(allowed(501, 20, 0o755))
        #expect(!allowed(501, 20, 0o555))
        #expect(allowed(0, 0, 0o777))
    }

    @Test("Administrator route moves to Trash, keeps names apart and survives shell metacharacters")
    func administratorTrash() throws {
        let box = try Sandbox()
        let odd = try box.lockedFolder("it's \"odd\" $HOME `id` \\ ; rm.app")
        let plain = try box.lockedFolder("PanGPS")
        try FileManager.default.createDirectory(at: box.trash.appendingPathComponent("PanGPS"), withIntermediateDirectories: true)

        let result = try box.executor(admin: box.grantAndRun(unlocking: [odd, plain])).execute(
            operation: "test",
            items: [odd, plain].map { DeletionRequestItem(path: $0, expectedSizeBytes: 4096) },
            mode: .moveToTrash, dryRun: false, privilege: .administrator
        )
        #expect(result.failures.isEmpty)
        #expect(result.processedPaths == [odd, plain])
        #expect(result.bytesMovedToTrash == 8192 && result.bytesFreed == 0)
        #expect(box.exists(box.trash.path + "/" + (odd as NSString).lastPathComponent + "/blob"))
        #expect(box.exists(box.trash.path + "/PanGPS 2/blob"))
        #expect(!box.exists(odd) && !box.exists(plain))
    }

    @Test("Administrator route deletes permanently")
    func administratorPermanent() throws {
        let box = try Sandbox()
        let locked = try box.lockedFolder("gone")
        let result = try box.executor(admin: box.grantAndRun(unlocking: [locked])).execute(
            operation: "test", items: [DeletionRequestItem(path: locked, expectedSizeBytes: 4096)],
            mode: .permanent, dryRun: false, privilege: .administrator
        )
        #expect(result.processedPaths == [locked] && result.bytesFreed == 4096)
        #expect(!box.exists(locked))
    }

    @Test("Administrator route leaves an item alone when it was swapped during the password prompt")
    func administratorIdentityCheck() throws {
        let box = try Sandbox()
        let locked = try box.lockedFolder("swapped")
        let run = box.grantAndRun(unlocking: [locked])
        for mode in DeletionMode.allCases {
            let result = try box.executor(admin: { command in
                chmod(locked, 0o755)
                try? FileManager.default.moveItem(atPath: locked, toPath: locked + "-original-\(mode.id.count)")
                try? FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: true)
                return run(command)
            }).execute(
                operation: "test", items: [DeletionRequestItem(path: locked, expectedSizeBytes: 1)],
                mode: mode, dryRun: false, privilege: .administrator
            )
            #expect(result.failures.map(\.kind) == [.changed])
            #expect(box.exists(locked))
        }
    }

    @Test("Cancelling the password prompt removes nothing and can be retried")
    func administratorCancelled() throws {
        let box = try Sandbox()
        let locked = try box.lockedFolder("kept")
        let result = try box.executor(admin: { _ in
            ShellRunner.CommandOutput(exitCode: 1, stdout: "", stderr: "execution error: User canceled. (-128)")
        }).execute(
            operation: "test", items: [DeletionRequestItem(path: locked, expectedSizeBytes: 1)],
            mode: .moveToTrash, dryRun: false, privilege: .administrator
        )
        #expect(result.failures.first?.kind == .needsAdministrator)
        #expect(result.failures.first?.reason == "Administrator request was cancelled")
        #expect(box.exists(locked))
    }

    @Test("Administrator route is limited to the places Chonk cleans")
    func administratorAllowlist() {
        let home = "/Users/tester"
        func check(_ path: String) -> PathSafetyDecision {
            PathSafetyValidator.validateForAdministratorDeletion(path, homeDirectory: home)
        }
        for path in [
            "/Applications/Cloudflare WARP.app", "/Applications/Vendor/Tool.app", "\(home)/Library/Caches/node-gyp",
            "/Library/LaunchDaemons/com.vendor.daemon.plist", "/Library/PrivilegedHelperTools/com.vendor.helper"
        ] {
            #expect(check(path) == .allowed, "\(path)")
        }
        for path in [
            "/Library/Application Support", "/Library/LaunchDaemons", "/Library/Application Support/Vendor", "/usr/local",
            "/private/var/root", "/Users/Shared", "/Users/other/Library", "/opt/homebrew", "/Applications/Utilities",
            "/Applications/A.app/Contents/Frameworks/B.app", "\(home)/.ssh/id_rsa", "\(home)/a\nb", home
        ] {
            #expect(check(path) != .allowed, "\(path)")
        }
    }

    @Test("Emptying the Trash removes its contents, keeps the folder and never moves it")
    func emptiesTrash() throws {
        let box = try Sandbox()
        let old = box.trash.appendingPathComponent("old")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 50_000).write(to: old.appendingPathComponent("a"))

        let refused = try box.executor().execute(
            operation: "test", items: [DeletionRequestItem(path: box.trash.path, expectedSizeBytes: 1)], mode: .moveToTrash, dryRun: false
        )
        #expect(refused.failures.map(\.kind) == [.refused])
        #expect(box.exists(old.path))

        let emptied = try box.executor().execute(
            operation: "test",
            items: [DeletionRequestItem(path: box.trash.path, expectedSizeBytes: 1, modeOverride: .permanent)],
            mode: .moveToTrash, dryRun: false
        )
        #expect(emptied.failures.isEmpty && emptied.processedPaths == [box.trash.path])
        #expect(emptied.bytesFreed >= 50_000 && emptied.bytesMovedToTrash == 0)
        #expect(box.exists(box.trash.path) && !box.exists(old.path))
        #expect(box.logger.loadEntries().first?.freedBytes == emptied.bytesFreed)
    }

    @Test("A full disk is told apart from missing permission")
    func classifiesNoSpace() {
        func kind(_ error: NSError) -> DeletionSkipKind {
            DeletionAccess.classify(error, path: "/nonexistent/chonk", mode: .moveToTrash).kind
        }
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        ])
        #expect(kind(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)) == .noSpace)
        #expect(kind(NSError(domain: NSOSStatusErrorDomain, code: -34)) == .noSpace)
        #expect(kind(wrapped) == .noSpace)
        #expect(kind(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)) == .blockedBySystem)
        #expect(kind(NSError(domain: NSCocoaErrorDomain, code: 4)) == .failed)
    }

    @Test("Log lines from earlier versions still load and Trash moves do not count as freed")
    func oldLogLines() throws {
        let box = try Sandbox()
        let line = { (mode: String) in
            #"{"id":"\#(UUID().uuidString)","timestamp":"2026-12-23T04:08:06Z","action":"clean","dryRun":false,"mode":"\#(mode)","itemCount":1,"bytesReclaimed":100,"paths":[],"notes":[]}"#
        }
        let text = [DeletionMode.moveToTrash, .permanent].map { line($0.rawValue) }.joined(separator: "\n") + "\n"
        try text.write(to: box.logger.logFileURL, atomically: true, encoding: .utf8)
        #expect(box.logger.loadEntries().map(\.freedBytes) == [100, 0])
    }
}

@Suite("AI session cleanup")
struct AISessionCleanupTests {
    @Test("Only idle transcripts are removed; memory and active sessions stay")
    func keepsMemoryAndActiveSessions() throws {
        let box = try Sandbox()
        let fm = FileManager.default
        let home = box.root.appendingPathComponent("home")
        let project = home.appendingPathComponent(".claude/projects/-Users-tester-app")
        let old = Date().addingTimeInterval(-40 * 86_400)
        let expired = UUID().uuidString.lowercased(), active = UUID().uuidString.lowercased(), later = UUID().uuidString.lowercased()

        func write(_ relative: String, modified: Date?) throws {
            let url = project.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 9, count: 40_000).write(to: url)
            guard let modified else { return }
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            let folder = url.deletingLastPathComponent()
            if folder != project { try fm.setAttributes([.modificationDate: modified], ofItemAtPath: folder.path) }
        }
        try write("memory/MEMORY.md", modified: old)
        try write("notes/keep.md", modified: old)
        try write("\(expired).jsonl", modified: old)
        try write("\(expired)/result.txt", modified: old)
        // Transcript looks old, but its side folder was written today.
        try write("\(active).jsonl", modified: old)
        try write("\(active)/result.txt", modified: nil)
        try write("\(later).jsonl", modified: old)

        let found = try AICareScanner(whitelistStore: box.whitelist, homeDirectory: home.path).scan(retentionWindow: .days30)
        let item = try #require(found.first { $0.group == .expiredSessions })
        #expect(found.filter { $0.group == .expiredSessions }.count == 1)
        #expect(!item.isSelected)
        let names = Set(item.deletionEntries.map { ($0.path as NSString).lastPathComponent })
        #expect(names == ["\(expired).jsonl", expired, "\(later).jsonl"])

        // The session is resumed between the scan and the click.
        try write("\(later).jsonl", modified: nil)
        let result = try box.executor().execute(
            operation: "ai-care", items: item.deletionEntries.map { $0.request() }, mode: .permanent, dryRun: false
        )
        #expect(result.processedPaths.count == 2)
        #expect(result.failures.map(\.kind) == [.changed])
        for kept in ["memory/MEMORY.md", "notes/keep.md", "\(active).jsonl", "\(active)/result.txt", "\(later).jsonl"] {
            #expect(box.exists(project.appendingPathComponent(kept).path), "\(kept)")
        }

        let remaining = try #require(item.removing(result.gone))
        #expect(remaining.sessions.count == 1 && remaining.id == item.id && remaining.sizeBytes < item.sizeBytes)
    }

    @Test("Validator refuses Claude memory and any project folder that contains it")
    func validatorProtectsMemory() throws {
        let box = try Sandbox()
        let home = box.root.path
        let project = "\(home)/.claude/projects/p"
        try FileManager.default.createDirectory(atPath: "\(project)/memory", withIntermediateDirectories: true)
        func allowed(_ path: String) -> Bool { PathSafetyValidator.validateForDeletion(path, homeDirectory: home) == .allowed }
        for path in ["\(home)/.claude", "\(home)/.claude/projects", project, "\(project)/memory", "\(project)/memory/MEMORY.md"] {
            #expect(!allowed(path), "\(path)")
        }
        #expect(allowed("\(project)/session.jsonl"))
        #expect(allowed("\(home)/.claude/projects/without-memory"))
        #expect(allowed("\(home)/.claude/debug"))
    }
}

@Suite("Docker's data on disk")
struct DockerDataTests {
    @Test("Docker's data can't be removed as a file, wherever it is reached from")
    func validatorProtectsDockerData() throws {
        let box = try Sandbox()
        let home = box.root.path, container = "\(home)/Library/Containers/com.docker.docker"
        try FileManager.default.createDirectory(atPath: "\(container)/Data/vms/0/data", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: "\(home)/link", withDestinationPath: "\(container)/Data")
        func decision(_ path: String, allowed: Bool = false) -> PathSafetyDecision {
            PathSafetyValidator.validateForDeletion(path, homeDirectory: home, allowingDockerData: allowed)
        }
        let data = [
            container, "\(container)/Data", "\(container)/Data/vms", "\(container)/Data/vms/0", "\(container)/Data/vms/0/data/Docker.raw",
            "\(container)/data/VMS/0/data/docker.RAW", "\(home)/link/vms", "\(home)/link/vms/0",
            "/Volumes/Big/DockerDesktop/Docker.raw", "/Volumes/Big/Docker.qcow2"
        ]
        for path in data {
            #expect(decision(path) != .allowed, "\(path)")
            #expect(decision(path, allowed: true) == .allowed, "\(path)")
            #expect(PathSafetyValidator.validateForAdministratorDeletion(path, homeDirectory: home) != .allowed, "\(path)")
        }
        let others = [
            "\(container)/Data/log", "\(container)-extra", "\(home)/Library/Containers/com.example.app",
            // Already thrown away by the user
            "\(home)/.Trash/Docker.raw"
        ]
        for path in others { #expect(decision(path) == .allowed, "\(path)") }
        // The permission covers Docker's data and nothing else
        #expect(decision("\(home)/.ssh", allowed: true) != .allowed)
    }

    @Test("Only a request that says so can remove Docker's data, also when it is tried again")
    func dockerDataNeedsPermission() throws {
        let box = try Sandbox()
        let file = box.root.appendingPathComponent("Docker.raw").path
        try Data(count: 10).write(to: URL(fileURLWithPath: file))

        let plain = DeletionRequestItem(path: file, expectedSizeBytes: 10)
        for (item, mode) in [(plain, DeletionMode.moveToTrash), (plain.deletingPermanently(), .permanent)] {
            let refused = try box.executor().execute(operation: "test", items: [item], mode: mode, dryRun: false)
            #expect(refused.failures.map(\.kind) == [.refused] && box.exists(file))
        }
        let uninstall = DeletionRequestItem(path: file, expectedSizeBytes: 10, allowsDockerData: true).deletingPermanently()
        let result = try box.executor().execute(operation: "test", items: [uninstall], mode: .moveToTrash, dryRun: false)
        #expect(result.failures.isEmpty && !box.exists(file))
    }

    @Test("A folder that holds a moved disk image stays, whether Docker is running or not")
    func movedDockerData() throws {
        let box = try Sandbox()
        let fm = FileManager.default, home = box.root.appendingPathComponent("home").path
        let folder = box.root.appendingPathComponent("Big"), inner = folder.appendingPathComponent("VMs/DockerDesktop")
        let image = inner.appendingPathComponent("Docker.raw")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(count: 10).write(to: image)
        func kinds(_ url: URL, allowed: Bool = false, dryRun: Bool = true) throws -> [DeletionSkipKind] {
            let item = DeletionRequestItem(path: url.path, expectedSizeBytes: 10, allowsDockerData: allowed)
            return try box.executor(home: home).execute(operation: "test", items: [item], mode: .permanent, dryRun: dryRun)
                .failures.map(\.kind)
        }
        // No Docker on this Mac, so nothing is searched.
        #expect(try kinds(folder) == [])

        // Docker was used here, isn't running, and its usual place is empty.
        try fm.createDirectory(atPath: "\(home)/Library/Containers/com.docker.docker", withIntermediateDirectories: true)
        for url in [folder, inner, image] { #expect(try kinds(url, dryRun: false) == [.refused], "\(url.path)") }
        #expect(try kinds(folder, allowed: true) == [])
        // Removing a link leaves what it points to.
        let link = box.root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        #expect(try kinds(link) == [])
        // What the user threw away can still be emptied.
        let thrownAway = box.trash.appendingPathComponent("DockerDesktop")
        try fm.copyItem(at: inner, to: thrownAway)
        #expect(try kinds(box.trash, dryRun: false) == [] && !box.exists(thrownAway.path))

        // Docker is running with the moved image.
        try fm.removeItem(atPath: home)
        let handle = try FileHandle(forReadingFrom: image)
        for url in [folder, inner] { #expect(try kinds(url, dryRun: false) == [.refused], "\(url.path)") }
        try handle.close()
        #expect(box.exists(image.path))
    }

    @Test("Uninstalling Docker can offer the administrator route for its data")
    func dockerDataAsAdministrator() {
        let data = "\(DockerDesktop.userHome)/Library/Containers/com.docker.docker"
        #expect(DeletionAccess.administratorRequirement(for: data).kind == .blockedBySystem)
        #expect(DeletionAccess.administratorRequirement(for: data, allowingDockerData: true).kind == .needsAdministrator)
    }

    @Test("What is left of Docker after the app is gone is listed but can't be ticked")
    func leftoverDockerData() throws {
        let box = try Sandbox()
        let old = Date().addingTimeInterval(-60 * 86_400)
        for id in ["com.docker.docker", "com.example.removed"] {
            let folder = box.root.appendingPathComponent("Library/Containers/\(id)/Data/vms")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("disk.img")
            try Data(repeating: 1, count: 200_000).write(to: file)
            var url = folder
            for path in [file.path] + (0..<3).map({ _ in defer { url.deleteLastPathComponent() }; return url.path }) {
                try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: path)
            }
        }
        let found = CleanScanner(whitelistStore: box.whitelist)
            .scanOrphanedLeftovers(home: box.root.path, installedBundleIDs: [], whitelist: [])
        #expect(found.count == 2 && !found.contains(where: \.isSelected))
        #expect(found.first { $0.title == "com.docker.docker" }?.skipReason == "Holds Docker data")
        #expect(found.first { $0.title == "com.example.removed" }?.skipReason == nil)
    }
}
