import Testing
import Foundation
import CoreGraphics
@testable import ChonkCore

@Suite("ChonkCore Safety, Parsers & Telemetry Tests")
struct ChonkCoreTests {
    @Test("PathSafetyValidator blocks system, root, traversal, and credential paths")
    func pathSafetyBoundaries() {
        let fakeHome = "/Users/tester"
        #expect(PathSafetyValidator.validateForDeletion("/", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/System/Library/Caches", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/Users/tester", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/Users/tester/Documents", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/Users/tester/.ssh/id_ed25519", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/Users/tester/Library/Keychains/login.keychain-db", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/Users/tester/Library/Application Support/Chrome/Default/Login Data", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("relative/cache", homeDirectory: fakeHome) != .allowed)
        #expect(PathSafetyValidator.validateForDeletion("/Users/tester/Library/Caches/../../.ssh", homeDirectory: fakeHome) != .allowed)

        #expect(PathSafetyValidator.validateForDeletion("/Users/tester/Library/Caches/com.example.demo", homeDirectory: fakeHome) == .allowed)
    }

    @Test("WhitelistStore matches prefixes & wildcards and fails closed when unreadable")
    func whitelistMatchingAndFailClosed() throws {
        let home = "/Users/tester"
        let rules = ["~/Library/Caches/KeepMe", "/Volumes/*/Backups"]
        #expect(WhitelistStore.isWhitelisted(path: "/Users/tester/Library/Caches/KeepMe/sub", rules: rules, homeDirectory: home))
        #expect(WhitelistStore.isWhitelisted(path: "/Volumes/ExternalSSD/Backups", rules: rules, homeDirectory: home))
        #expect(!WhitelistStore.isWhitelisted(path: "/Users/tester/Library/Caches/OtherApp", rules: rules, homeDirectory: home))
        // A trailing slash, other capitals and the contents of a wildcard match are protected too
        #expect(WhitelistStore.isWhitelisted(path: "/Users/tester/Library/Caches/App/x", rules: ["~/Library/Caches/App/"], homeDirectory: home))
        #expect(WhitelistStore.isWhitelisted(path: "/Users/tester/Library/Caches/App", rules: ["~/library/caches/app"], homeDirectory: home))
        #expect(WhitelistStore.isWhitelisted(path: "/Volumes/ExternalSSD/Backups/2026", rules: rules, homeDirectory: home))
        #expect(!WhitelistStore.isWhitelisted(path: "/Volumes/ExternalSSD/Backups-old", rules: rules, homeDirectory: home))
        #expect(WhitelistStore.isWhitelisted(path: "/Users/tester/anything", rules: ["/"], homeDirectory: home))
        #expect(!WhitelistStore.isWhitelisted(path: "/Users/tester/anything", rules: ["", "anything"], homeDirectory: home))

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-wl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tempDir.appendingPathComponent("whitelist").path)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let wlFile = tempDir.appendingPathComponent("whitelist")
        let store = WhitelistStore(fileURL: wlFile)
        try store.saveEntries(["/tmp/protected"])
        let loaded = try store.loadEntries()
        #expect(loaded == ["/tmp/protected"])

        // Make unreadable -> must throw fail-closed if running as non-root
        if getuid() != 0 {
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: wlFile.path)
            #expect(throws: WhitelistError.self) {
                _ = try store.loadEntries()
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: wlFile.path)
        }
    }

    @Test("Whitelist and history saved under the earlier app name stay in force")
    func earlierNameDataIsKept() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("chonk-rename-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let old = root.appendingPathComponent("old-whitelist")
        let current = root.appendingPathComponent("new/whitelist")
        try "# list\n/tmp/keep-me\n".write(to: old, atomically: true, encoding: .utf8)
        let store = WhitelistStore(fileURL: current, previousFileURL: old)
        #expect(try store.loadEntries() == ["/tmp/keep-me"])

        // An old list that can't be read must stop cleanup, not fall back to the defaults.
        if getuid() != 0 {
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: old.path)
            #expect(throws: WhitelistError.self) { _ = try store.loadEntries() }
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: old.path)
        }

        try store.saveEntries(["/tmp/keep-me", "/tmp/new"])
        #expect(try store.loadEntries() == ["/tmp/keep-me", "/tmp/new"])
        #expect(try String(contentsOf: old, encoding: .utf8).contains("/tmp/keep-me"))

        let oldLog = root.appendingPathComponent("old.log")
        let logger = OperationLogger(logFileURL: root.appendingPathComponent("logs/operations.log"))
        guard !logger.isLoggingDisabledByEnv else { return }
        OperationLogger(logFileURL: oldLog).record(
            OperationLogEntry(action: "clean", dryRun: false, mode: "trash", itemCount: 1, bytesReclaimed: 1, paths: ["/a"], notes: [])
        )
        logger.importPreviousLog(from: oldLog)
        logger.importPreviousLog(from: oldLog)
        #expect(logger.loadEntries().count == 1)
        #expect(fm.fileExists(atPath: oldLog.path))
    }

    @Test("Slim down never removes Intel code on an Intel Mac")
    func slimDownStopsOnIntel() throws {
        let fm = FileManager.default
        let app = fm.temporaryDirectory.appendingPathComponent("chonk-slim-\(UUID().uuidString).app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: app) }
        let binary = app.appendingPathComponent("tool")
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        let before = try Data(contentsOf: binary)

        let service = SlimService(logger: OperationLogger(logFileURL: app.appendingPathComponent("log")), isAppleSilicon: false)
        let candidate = UniversalSlimCandidate(
            appName: "Tool", bundleIdentifier: "com.example.tool", bundlePath: app.path, totalAppBytes: 1,
            estimatedIntelBytes: 1, signingAuthority: "Local", universalBinaryPaths: [binary.path], isSelected: true, skipReason: nil
        )
        #expect(service.scanUniversalCandidates().isEmpty)
        #expect(!service.slimCandidate(candidate, dryRun: false).success)
        #expect(try Data(contentsOf: binary) == before)
    }

    @Test("Slimming leaves a protected app alone, and stops when the protected list can't be read")
    func slimRespectsProtectedApps() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("chonk-slim-test-\(UUID().uuidString)")
        let app = root.appendingPathComponent("Tool.app"), binary = app.appendingPathComponent("Contents/MacOS/Tool")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        let candidate = UniversalSlimCandidate(
            appName: "Tool", bundleIdentifier: "com.example.tool", bundlePath: app.path, totalAppBytes: 1,
            estimatedIntelBytes: 1, signingAuthority: "Local", universalBinaryPaths: [binary.path], isSelected: true, skipReason: nil
        )
        let list = WhitelistStore(fileURL: root.appendingPathComponent("whitelist"))
        let service = SlimService(
            whitelistStore: list, logger: OperationLogger(logFileURL: root.appendingPathComponent("log")), isAppleSilicon: true
        )
        let before = SlimService.identities(of: candidate)

        for rule in [app.path, binary.path] {
            try list.saveEntries([rule])
            for dryRun in [true, false] { #expect(!service.slimCandidate(candidate, dryRun: dryRun).success, "\(rule)") }
        }
        try list.saveEntries([])
        #expect(service.slimCandidate(candidate, dryRun: true).success)
        chmod(list.fileURL.path, 0o000)
        #expect(!service.slimCandidate(candidate, dryRun: true).success)
        #expect(SlimService.identities(of: candidate) == before)

        // Homebrew keeps the folder and replaces what is inside.
        try fm.removeItem(at: binary)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: binary)
        #expect(SlimService.identities(of: candidate) != before)
    }

    @Test("FileDeletionExecutor honors dry-run, whitelist, and file identity verification")
    func deletionExecutorSafety() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-exec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let wlURL = tempRoot.appendingPathComponent("whitelist")
        let logURL = tempRoot.appendingPathComponent("operations.log")
        let targetFile = tempRoot.appendingPathComponent("cache.bin")
        let protectedFile = tempRoot.appendingPathComponent("keep.bin")

        try Data(repeating: 0xAB, count: 2048).write(to: targetFile)
        try Data(repeating: 0xCD, count: 1024).write(to: protectedFile)

        let wlStore = WhitelistStore(fileURL: wlURL)
        try wlStore.saveEntries([protectedFile.path])
        let logger = OperationLogger(logFileURL: logURL)
        let executor = FileDeletionExecutor(whitelistStore: wlStore, logger: logger)

        // Dry run keeps targetFile intact
        let dryRes = try executor.execute(
            operation: "test-clean",
            items: [
                DeletionRequestItem(path: targetFile.path, expectedSizeBytes: 2048),
                DeletionRequestItem(path: protectedFile.path, expectedSizeBytes: 1024)
            ],
            mode: .permanent,
            dryRun: true
        )
        #expect(dryRes.processedPaths.count == 1)
        #expect(dryRes.skippedPaths.count == 1)
        #expect(FileManager.default.fileExists(atPath: targetFile.path))

        // Identity mismatch skips deletion when file is replaced after scan
        let staleIdentity = FileIdentitySnapshot(device: 1, inode: 999_999_999, isSymbolicLink: false)
        let mismatchRes = try executor.execute(
            operation: "test-mismatch",
            items: [DeletionRequestItem(path: targetFile.path, expectedSizeBytes: 2048, capturedIdentity: staleIdentity)],
            mode: .permanent,
            dryRun: false
        )
        #expect(mismatchRes.processedPaths.isEmpty)
        #expect(FileManager.default.fileExists(atPath: targetFile.path))

        // Real permanent deletion with valid identity removes targetFile and logs operation
        let realRes = try executor.execute(
            operation: "test-real",
            items: [DeletionRequestItem(path: targetFile.path, expectedSizeBytes: 2048)],
            mode: .permanent,
            dryRun: false
        )
        #expect(realRes.processedPaths == [(targetFile.path as NSString).standardizingPath])
        #expect(!FileManager.default.fileExists(atPath: targetFile.path))
        #expect(!logger.loadEntries().isEmpty)
    }

    @Test("Squarified Treemap covers full bounding rectangle without zero-area tiles")
    func treemapGeometry() {
        let nodes = [
            DiskEntryNode(name: "A", path: "/a", isDirectory: true, sizeBytes: 500, itemCount: 5, lastModified: nil, scanStatus: .complete),
            DiskEntryNode(name: "B", path: "/b", isDirectory: true, sizeBytes: 300, itemCount: 3, lastModified: nil, scanStatus: .complete),
            DiskEntryNode(name: "C", path: "/c", isDirectory: false, sizeBytes: 200, itemCount: 1, lastModified: nil, scanStatus: .complete)
        ]
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        let tiles = AnalyzeService.computeTreemap(children: nodes, in: bounds)
        #expect(tiles.count == 3)

        let totalArea = tiles.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        #expect(abs(totalArea - Double(bounds.width * bounds.height)) < 0.5)
    }

    @Test("MachOUniversalInspector parses fat headers and real system Mach-O binaries")
    func machOFatHeaderParsing() {
        // Construct synthetic 32-bit Universal Fat header (big-endian):
        // magic = 0xCAFEBABE, nfat_arch = 2
        // arch[0]: x86_64 (0x01000007), cpusubtype=3, offset=4096, size=131072, align=14
        // arch[1]: arm64  (0x0100000C), cpusubtype=0, offset=139264, size=98304, align=14
        var bytes = Data()
        func appendBE32(_ v: UInt32) {
            var be = v.bigEndian
            withUnsafeBytes(of: &be) { bytes.append(contentsOf: $0) }
        }
        appendBE32(0xCAFEBABE)
        appendBE32(2)
        // x86_64
        appendBE32(0x01000007)
        appendBE32(3)
        appendBE32(4096)
        appendBE32(131_072)
        appendBE32(14)
        // arm64
        appendBE32(0x0100000C)
        appendBE32(0)
        appendBE32(139_264)
        appendBE32(98_304)
        appendBE32(14)

        let slices = MachOUniversalInspector.parseMachOHeader(bytes)
        #expect(slices.count == 2)
        #expect(slices.first(where: { $0.architectureName == "x86_64" })?.sizeBytes == 131_072)
        #expect(slices.first(where: { $0.architectureName == "arm64" })?.sizeBytes == 98_304)

        let usrBinTrueSlices = MachOUniversalInspector.inspectArchitectures(atPath: "/usr/bin/true")
        #expect(!usrBinTrueSlices.isEmpty)
    }

    @Test("SystemStatusMonitor produces bounded live hardware snapshot")
    func liveStatusSnapshot() async {
        let monitor = SystemStatusMonitor()
        let snap = await monitor.sampleSnapshot(includeProcesses: true)
        #expect((10...100).contains(snap.healthScore))
        #expect(snap.memory.totalBytes > 0)
        #expect(snap.disk.totalBytes > 0)
        #expect(snap.cpu.logicalCores >= 1)
    }

    @Test("PurgeScanner unselects <7d active projects and skips nested .git directories")
    func purgeScannerActivityAndGitProtection() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-purge-\(UUID().uuidString)")
        let recentProj = tempRoot.appendingPathComponent("recent-web")
        let staleProj = tempRoot.appendingPathComponent("old-web")
        let gitProtectedProj = tempRoot.appendingPathComponent("git-inside-nm")

        try FileManager.default.createDirectory(at: recentProj.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: staleProj.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gitProtectedProj.appendingPathComponent("node_modules/.git"), withIntermediateDirectories: true)

        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let payload = Data(repeating: 0x41, count: 200_000)
        try "{}".write(to: recentProj.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try payload.write(to: recentProj.appendingPathComponent("node_modules/pkg/index.js"))

        try "{}".write(to: staleProj.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        let staleFile = staleProj.appendingPathComponent("node_modules/pkg/index.js")
        try payload.write(to: staleFile)

        try "{}".write(to: gitProtectedProj.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try payload.write(to: gitProtectedProj.appendingPathComponent("node_modules/blob.bin"))

        let oldDate = Date().addingTimeInterval(-20 * 86_400)
        for url in [staleFile, staleProj.appendingPathComponent("node_modules/pkg"), staleProj.appendingPathComponent("node_modules"), staleProj] {
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
        }

        let wlFile = tempRoot.appendingPathComponent("whitelist")
        let wlStore = WhitelistStore(fileURL: wlFile)
        try wlStore.saveEntries([])

        let found = try PurgeScanner(whitelistStore: wlStore).scan(roots: [tempRoot.path])
        #expect(found.count == 2) // git-inside-nm must be excluded
        let recentHit = found.first { $0.projectName == "recent-web" }
        let staleHit = found.first { $0.projectName == "old-web" }
        #expect(recentHit?.isSelected == false)
        #expect(staleHit?.isSelected == true)
    }

    @Test("Doctor diagnostics and Largest Files scanner")
    func doctorAndLargestFiles() throws {
        let checks = OptimizeService().runDoctorChecks(snapshot: nil)
        #expect(checks.count == 6)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-large-\(UUID().uuidString)")
        let fakeApp = tempDir.appendingPathComponent("Demo.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: fakeApp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let bigFile = tempDir.appendingPathComponent("movie.mov")
        let insideBundleFile = fakeApp.appendingPathComponent("DemoBin")
        try Data(repeating: 0x5A, count: 2_000_000).write(to: bigFile)
        try Data(repeating: 0x5A, count: 2_000_000).write(to: insideBundleFile)

        let results = AnalyzeService().scanLargestFiles(at: tempDir.path, minSizeBytes: 1_000_000, limit: 10)
        #expect(results.contains(where: { $0.name == "movie.mov" }))
        #expect(!results.contains(where: { $0.name == "DemoBin" }))
    }

    @Test("Process names have no padding left over from ps columns")
    func processNamesAreTrimmed() {
        let names = SystemStatusMonitor.sampleProcesses(limit: 500).top.map(\.name)
        #expect(!names.isEmpty)
        #expect(names.allSatisfy { $0 == $0.trimmingCharacters(in: .whitespaces) })
    }
}
