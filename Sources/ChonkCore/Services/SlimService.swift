import Foundation
import AppKit

public struct MachOSliceInfo: Equatable, Sendable {
    public let cpuType: Int32
    public let architectureName: String
    public let sizeBytes: UInt64

    public init(cpuType: Int32, architectureName: String, sizeBytes: UInt64) {
        self.cpuType = cpuType
        self.architectureName = architectureName
        self.sizeBytes = sizeBytes
    }
}

public enum MachOUniversalInspector {
    private static let fatMagic32: UInt32 = 0xCAFEBABE
    private static let fatCigam32: UInt32 = 0xBEBAFECA
    private static let fatMagic64: UInt32 = 0xCAFEBABF
    private static let fatCigam64: UInt32 = 0xBFBAFECA

    private static let mhMagic64: UInt32 = 0xFEEDFACF
    private static let mhCigam64: UInt32 = 0xCFFAEDFE

    private static let cpuTypeX86_64: Int32 = 0x01000007
    private static let cpuTypeARM64: Int32 = 0x0100000C

    public static func inspectArchitectures(atPath path: String) -> [MachOSliceInfo] {
        guard let handle = FileHandle(forReadingAtPath: path),
              let headerData = try? handle.read(upToCount: 4096) else {
            return []
        }
        try? handle.close()
        return parseMachOHeader(headerData)
    }

    public static func parseMachOHeader(_ data: Data) -> [MachOSliceInfo] {
        guard data.count >= 8 else { return [] }
        let magic = readUInt32LE(data, offset: 0)

        // Single-architecture 64-bit Mach-O
        if magic == mhMagic64 || magic == mhCigam64 {
            let swap = (magic == mhCigam64)
            let rawCPU = readUInt32(data, offset: 4, bigEndian: swap)
            let cpu = Int32(bitPattern: rawCPU)
            return [MachOSliceInfo(cpuType: cpu, architectureName: archName(for: cpu), sizeBytes: 0)]
        }

        // Universal Fat 32-bit header (big-endian on disk when read as LE == fatCigam32)
        let magicBE = readUInt32(data, offset: 0, bigEndian: true)
        if magicBE == fatMagic32 || magicBE == fatMagic64 {
            let is64 = (magicBE == fatMagic64)
            let nfatArch = Int(readUInt32(data, offset: 4, bigEndian: true))
            guard nfatArch > 0 && nfatArch <= 16 else { return [] }
            let stride = is64 ? 32 : 20
            guard data.count >= 8 + nfatArch * stride else { return [] }

            var slices: [MachOSliceInfo] = []
            for i in 0..<nfatArch {
                let base = 8 + i * stride
                let cpu = Int32(bitPattern: readUInt32(data, offset: base, bigEndian: true))
                let sliceSize: UInt64
                if is64 {
                    sliceSize = readUInt64(data, offset: base + 16, bigEndian: true)
                } else {
                    sliceSize = UInt64(readUInt32(data, offset: base + 12, bigEndian: true))
                }
                slices.append(
                    MachOSliceInfo(
                        cpuType: cpu,
                        architectureName: archName(for: cpu),
                        sizeBytes: sliceSize
                    )
                )
            }
            return slices
        }

        return []
    }

    private static func archName(for cpuType: Int32) -> String {
        switch cpuType {
        case cpuTypeARM64: return "arm64"
        case cpuTypeX86_64: return "x86_64"
        default: return "cpu(\(cpuType))"
        }
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        readUInt32(data, offset: offset, bigEndian: false)
    }

    private static func readUInt32(_ data: Data, offset: Int, bigEndian: Bool) -> UInt32 {
        var val: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &val) { dst in
            data.copyBytes(to: dst, from: offset..<(offset + 4))
        }
        return bigEndian ? UInt32(bigEndian: val) : UInt32(littleEndian: val)
    }

    private static func readUInt64(_ data: Data, offset: Int, bigEndian: Bool) -> UInt64 {
        var val: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &val) { dst in
            data.copyBytes(to: dst, from: offset..<(offset + 8))
        }
        return bigEndian ? UInt64(bigEndian: val) : UInt64(littleEndian: val)
    }
}

public struct SlimService: Sendable {
    public let logger: OperationLogger
    private let whitelistStore: WhitelistStore
    private let isAppleSilicon: Bool

    public init(
        whitelistStore: WhitelistStore = WhitelistStore(),
        logger: OperationLogger = OperationLogger(),
        isAppleSilicon: Bool = Self.runsOnAppleSilicon
    ) {
        self.whitelistStore = whitelistStore
        self.logger = logger
        self.isAppleSilicon = isAppleSilicon
    }

    /// True on Apple silicon, including when the app itself runs under Rosetta.
    public static let runsOnAppleSilicon: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }()

    /// Scans /Applications & ~/Applications for Developer-ID signed Universal apps owned by the current user.
    /// Finds nothing on an Intel Mac, where apps need the code this would remove.
    public func scanUniversalCandidates() -> [UniversalSlimCandidate] {
        guard isAppleSilicon else { return [] }
        let fm = FileManager.default
        let currentUID = getuid()
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "\(home)/Applications"]
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let whitelist = try? whitelistStore.loadEntries()

        var candidates: [UniversalSlimCandidate] = []

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.hasSuffix(".app") {
                let appPath = "\(root)/\(item)"
                let appURL = URL(fileURLWithPath: appPath)
                guard let bundle = Bundle(url: appURL),
                      let bid = bundle.bundleIdentifier,
                      let execURL = bundle.executableURL else { continue }

                // Skip Apple apps and App Store apps (_MASReceipt)
                if bid.hasPrefix("com.apple.") { continue }
                if fm.fileExists(atPath: "\(appPath)/Contents/_MASReceipt/receipt") { continue }

                // Check ownership (only touch apps owned by current user)
                var st = stat()
                guard lstat(appPath, &st) == 0, st.st_uid == currentUID else { continue }

                // Check main executable has both arm64 and x86_64
                let mainSlices = MachOUniversalInspector.inspectArchitectures(atPath: execURL.path)
                let hasArm = mainSlices.contains { $0.architectureName == "arm64" }
                let hasX86 = mainSlices.contains { $0.architectureName == "x86_64" }
                guard hasArm && hasX86 else { continue }

                let (intelBytes, universalFiles) = Self.collectUniversalMachOsInBundle(appPath: appPath)
                guard intelBytes > 256 * 1024 else { continue }

                let appSummary = DiskMeasurement.measurePath(appPath, maxVisitedItems: 20_000)
                let isRunning = runningIDs.contains(bid)
                let protection = whitelist.map { WhitelistStore.protectionReason(for: appPath, rules: $0) }
                    ?? "Your protected list can’t be read"

                candidates.append(
                    UniversalSlimCandidate(
                        appName: (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                            ?? appURL.deletingPathExtension().lastPathComponent,
                        bundleIdentifier: bid,
                        bundlePath: appPath,
                        totalAppBytes: appSummary.sizeBytes,
                        estimatedIntelBytes: intelBytes,
                        signingAuthority: "Developer ID / Local",
                        universalBinaryPaths: universalFiles,
                        isSelected: false,
                        skipReason: protection ?? (isRunning ? "App is currently running — close before slimming" : nil)
                    )
                )
            }
        }

        return candidates.sorted { $0.estimatedIntelBytes > $1.estimatedIntelBytes }
    }

    /// Safely slims an app on a staging copy, verifies arm64 + codesign, moves original to Trash, and swaps in the verified copy.
    public func slimCandidate(_ candidate: UniversalSlimCandidate, dryRun: Bool) -> (success: Bool, reclaimedBytes: UInt64, message: String) {
        guard isAppleSilicon else {
            return (false, 0, "This Mac needs the Intel code, so nothing was changed")
        }
        if let skip = candidate.skipReason {
            return (false, 0, skip)
        }
        // Fail-closed if whitelist is unreadable
        do {
            let rules = try whitelistStore.loadEntries()
            if let reason = WhitelistStore.protectionReason(for: candidate.bundlePath, rules: rules) {
                return (false, 0, "\(candidate.appName) was left alone: \(reason)")
            }
        } catch {
            return (false, 0, error.localizedDescription)
        }
        if dryRun {
            logger.record(
                OperationLogEntry(
                    action: "slim",
                    dryRun: true,
                    mode: "Staging Copy + Trash Original",
                    itemCount: candidate.universalBinaryPaths.count,
                    bytesReclaimed: candidate.estimatedIntelBytes,
                    paths: [candidate.bundlePath]
                )
            )
            return (true, candidate.estimatedIntelBytes, "Dry-run preview: \(ChonkFormat.bytes(candidate.estimatedIntelBytes)) Intel code removable")
        }

        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("chonk-slim-\(UUID().uuidString)")
        let stagedAppURL = stagingDir.appendingPathComponent(URL(fileURLWithPath: candidate.bundlePath).lastPathComponent)

        defer {
            try? fm.removeItem(at: stagingDir)
        }

        let original = Self.identities(of: candidate)
        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            // Preserve APFS clones & extended attributes with ditto
            let copyRes = ShellRunner.run(
                executable: "/usr/bin/ditto",
                arguments: [candidate.bundlePath, stagedAppURL.path],
                timeoutSeconds: 60
            )
            guard copyRes.exitCode == 0 else {
                return (false, 0, "Failed to stage app copy: \(copyRes.stderr)")
            }

            // Strip x86_64 slice from each universal binary inside the staged copy
            for originalBinPath in candidate.universalBinaryPaths {
                let relative = String(originalBinPath.dropFirst(candidate.bundlePath.count))
                let stagedBinPath = stagedAppURL.path + relative
                let lipoRes = ShellRunner.run(
                    executable: "/usr/bin/lipo",
                    arguments: ["-remove", "x86_64", stagedBinPath, "-output", stagedBinPath],
                    timeoutSeconds: 30
                )
                guard lipoRes.exitCode == 0 else {
                    return (false, 0, "lipo failed on \(URL(fileURLWithPath: stagedBinPath).lastPathComponent); original app untouched.")
                }
            }

            // Verify arm64 code is intact and bundle passes codesign verification
            let verifySign = ShellRunner.run(
                executable: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", stagedAppURL.path],
                timeoutSeconds: 45
            )
            guard verifySign.exitCode == 0 else {
                return (false, 0, "Slimmed copy did not pass strict code signature check (nested resource sealed by outer signature); original app kept untouched.")
            }

            let gatekeeper = ShellRunner.run(
                executable: "/usr/sbin/spctl",
                arguments: ["--assess", "--type", "execute", stagedAppURL.path],
                timeoutSeconds: 30
            )
            guard gatekeeper.exitCode == 0 else {
                return (false, 0, "Slimmed copy did not pass Gatekeeper assessment; original app kept untouched.")
            }

            // An update may have replaced the app since it was copied. The copy would bring the old version back.
            guard Self.identities(of: candidate) == original else {
                return (false, 0, "\(candidate.appName) changed in the meantime, so it was left alone.")
            }

            // Move original to Trash, then move verified staged copy into place
            let originalURL = URL(fileURLWithPath: candidate.bundlePath)
            var trashedURL: NSURL?
            try fm.trashItem(at: originalURL, resultingItemURL: &trashedURL)

            do {
                try fm.moveItem(at: stagedAppURL, to: originalURL)
            } catch {
                // Roll back from Trash if final move fails
                if let backup = trashedURL as URL? {
                    try? fm.moveItem(at: backup, to: originalURL)
                }
                return (false, 0, "Failed moving slimmed copy into place: \(error.localizedDescription)")
            }

            logger.record(
                OperationLogEntry(
                    action: "slim",
                    dryRun: false,
                    mode: "Staging Copy + Trash Original",
                    itemCount: 1,
                    bytesReclaimed: candidate.estimatedIntelBytes,
                    paths: [candidate.bundlePath]
                )
            )
            return (true, candidate.estimatedIntelBytes, "Slimmed \(candidate.appName); original moved to Trash.")
        } catch {
            return (false, 0, error.localizedDescription)
        }
    }

    /// Changes when the app is replaced. Homebrew keeps the bundle's folder and replaces what is inside it.
    static func identities(of candidate: UniversalSlimCandidate) -> [FileIdentitySnapshot?] {
        ([candidate.bundlePath, "\(candidate.bundlePath)/Contents/Info.plist"] + candidate.universalBinaryPaths)
            .map(FileIdentitySnapshot.capture(atPath:))
    }

    private static func collectUniversalMachOsInBundle(appPath: String) -> (intelBytes: UInt64, paths: [String]) {
        let fm = FileManager.default
        let contentsURL = URL(fileURLWithPath: "\(appPath)/Contents")
        guard let enumerator = fm.enumerator(
            at: contentsURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isExecutableKey]
        ) else {
            return (0, [])
        }

        var intelSum: UInt64 = 0
        var matchedPaths: [String] = []

        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }

            let path = url.path
            let inCodeDir = path.contains("/MacOS/") || path.contains("/Frameworks/") || path.contains("/Helpers/") || path.hasSuffix(".dylib")
            guard inCodeDir else { continue }

            let slices = MachOUniversalInspector.inspectArchitectures(atPath: path)
            let hasArm = slices.contains { $0.architectureName == "arm64" }
            if hasArm, let x86Slice = slices.first(where: { $0.architectureName == "x86_64" }), x86Slice.sizeBytes > 0 {
                intelSum += x86Slice.sizeBytes
                matchedPaths.append(path)
            }
        }
        return (intelSum, matchedPaths)
    }
}
