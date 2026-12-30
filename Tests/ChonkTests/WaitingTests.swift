import Testing
import Foundation
@testable import ChonkCore

/// Collects what a job reports while it runs on another thread.
final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []
    var all: [String] { lock.withLock { seen } }
    func add(_ step: String) { lock.withLock { seen.append(step) } }
    var handler: ProgressHandler { { current, total in self.add("\(current)/\(total)") } }
}

@Suite("Progress and waiting")
struct WaitingTests {
    @Test("A deletion reports each item, and emptying the Trash reports what is inside it")
    func deletionProgress() throws {
        let fm = FileManager.default
        let root = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/local.chonk.tests-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let trash = root.appendingPathComponent("FakeTrash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let paths = ["a", "b", "c"].map { root.appendingPathComponent($0).path }
        for path in paths { try Data("x".utf8).write(to: URL(fileURLWithPath: path)) }
        for name in ["one", "two"] { try Data("x".utf8).write(to: trash.appendingPathComponent(name)) }
        let whitelist = WhitelistStore(fileURL: root.appendingPathComponent("whitelist"))
        try whitelist.saveEntries([])
        let executor = FileDeletionExecutor(
            whitelistStore: whitelist,
            logger: OperationLogger(logFileURL: root.appendingPathComponent("operations.log")),
            trashDirectory: trash.path,
            runAsAdministrator: { _ in ShellRunner.CommandOutput(exitCode: 1, stdout: "", stderr: "") }
        )

        let items = Steps()
        let requests = paths.map { DeletionRequestItem(path: $0, expectedSizeBytes: 1) }
        _ = try executor.execute(operation: "test", items: requests, mode: .permanent, dryRun: false, onProgress: items.handler)
        #expect(items.all == ["1/3", "2/3", "3/3"])

        let inTrash = Steps()
        let everything = DeletionRequestItem(path: trash.path, expectedSizeBytes: 1, modeOverride: .permanent)
        _ = try executor.execute(operation: "test", items: [everything], mode: .permanent, dryRun: false, onProgress: inTrash.handler)
        #expect(inTrash.all == ["1/1", "1/2", "2/2"])
    }

    @Test("Maintenance counts only the selected tasks")
    func maintenanceProgress() {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-tests-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: log) }
        let service = OptimizeService(logger: OperationLogger(logFileURL: log))
        var tasks = service.defaultTasks()
        for index in tasks.indices { tasks[index].isSelected = index == 0 || index == 2 }
        let steps = Steps()
        _ = service.executeTasks(tasks, dryRun: true, onProgress: steps.handler)
        #expect(steps.all == ["1/2", "2/2"])
    }

    /// The command never reaches the real Wi-Fi: the administrator step is replaced.
    @Test("Low latency waits for the password without blocking, and is undone on quit")
    @MainActor
    func wifiDoesNotBlock() async {
        let commands = Steps()
        let passwordEntered = DispatchSemaphore(value: 0)
        let utilities = SystemUtilitiesService { command in
            commands.add(command)
            if command.hasSuffix("down") { passwordEntered.wait() }
            return ShellRunner.CommandOutput(exitCode: 0, stdout: "", stderr: "")
        }
        let change = Task { await utilities.setWiFiLowLatency(true) }
        while commands.all.isEmpty { await Task.yield() }
        // Reaching this line while the dialog is open shows that the main thread is free.
        #expect(!utilities.wifiLowLatencyEnabled)
        passwordEntered.signal()
        #expect(await change.value.success)
        #expect(utilities.wifiLowLatencyEnabled)

        utilities.restoreSystemStateOnTermination()
        #expect(commands.all == ["/sbin/ifconfig awdl0 down", "/sbin/ifconfig awdl0 up"])
        #expect(!utilities.wifiLowLatencyEnabled)
    }

    @Test("Cancelling the password keeps low latency off")
    @MainActor
    func wifiCancelled() async {
        let utilities = SystemUtilitiesService { _ in ShellRunner.CommandOutput(exitCode: 1, stdout: "", stderr: "") }
        #expect(await utilities.setWiFiLowLatency(true).success == false)
        #expect(!utilities.wifiLowLatencyEnabled)
    }
}
