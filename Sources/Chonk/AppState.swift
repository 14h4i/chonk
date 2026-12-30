import Foundation
import SwiftUI
import AppKit
import Observation
import ChonkCore

public struct SparklinePoint: Identifiable, Sendable {
    public let id: Int
    public let value: Double
}

@MainActor
@Observable
public final class AppState {
    // Navigation & Global Preferences
    public var selectedSection: AppSection = .overview
    public var dryRunMode = UserDefaults.standard.bool(forKey: "dryRunMode") {
        didSet { UserDefaults.standard.set(dryRunMode, forKey: "dryRunMode") }
    }
    /// Falls back to Trash when nothing valid is saved.
    public var cleanDeletionMode = UserDefaults.standard.string(forKey: "cleanDeletionMode")
        .flatMap(DeletionMode.init(rawValue:)) ?? .moveToTrash {
        didSet { UserDefaults.standard.set(cleanDeletionMode.rawValue, forKey: "cleanDeletionMode") }
    }
    /// CPU and memory next to the menu bar icon. Off by default, because menu bar space is scarce.
    public var showMenuBarNumbers = UserDefaults.standard.bool(forKey: "showMenuBarNumbers") {
        didSet { UserDefaults.standard.set(showMenuBarNumbers, forKey: "showMenuBarNumbers") }
    }
    var appearance = AppAppearance.saved {
        didSet { appearance.saveAndApply() }
    }
    public var statusBannerMessage: String?
    public var showDoctorSheet: Bool = false
    public var doctorChecks: [DoctorCheckItem] = []
    public var pendingConfirmation: DeletionConfirmation?
    public var deletionReport: DeletionReport?
    var runningCleanup: RunningCleanup?
    /// Adding up the size of the Trash, before asking whether to empty it.
    var isMeasuringTrash = false

    // Live Status & 60s Rolling History
    public var latestSnapshot: SystemStatusSnapshot?
    public var cpuHistory: [Double] = Array(repeating: 0, count: 30)
    public var memoryHistory: [Double] = Array(repeating: 0, count: 30)
    public var netDownHistory: [Double] = Array(repeating: 0, count: 30)
    public var netUpHistory: [Double] = Array(repeating: 0, count: 30)
    public var diskReadHistory: [Double] = Array(repeating: 0, count: 30)
    public var diskWriteHistory: [Double] = Array(repeating: 0, count: 30)
    public var pinnedPIDs: Set<Int32> = []
    public var privacyState: PrivacySensorState = PrivacySensorState()

    // Clean-up State
    public var cleanCandidates: [CleanupCandidate] = []
    public var manageSeparatelyItems: [ManageSeparatelyItem] = []
    public var aiRetentionWindow: AIRetentionWindow = .doNotList
    public var aiCareItems: [AICareItem] = []
    public var purgeRoots: [String] = PurgeScanner.defaultScanRoots()
    public var purgeCandidates: [PurgeArtifactCandidate] = []
    public var installerItems: [InstallerArtifactItem] = []
    public internal(set) var groupScans: [CleanupGroup: GroupScanState] = [:]
    /// Groups left out of the Overview's Clean. What is selected inside them does not change.
    public var groupsLeftOut: Set<CleanupGroup> = []
    public internal(set) var cleanupOutcome: CleanupOutcome?

    // Docker State
    public internal(set) var hasDockerApp = false
    public internal(set) var dockerDiskBytes: UInt64?
    public internal(set) var dockerScan: DockerScanState = .notScanned
    public var dockerImages: [DockerImage] = []
    public var dockerContainers: [DockerContainer] = []
    public internal(set) var dockerVolumes: [DockerVolume] = []
    public internal(set) var dockerCacheBytes: UInt64 = 0
    public var cleansDockerCache = true
    public internal(set) var dockerResult: DockerCleanResult?

    // Software State
    public var installedApps: [InstalledAppInfo] = []
    public var isScanningApps: Bool = false
    public var includePersonalDataOnUninstall: Bool = false
    public var outdatedSoftware: [OutdatedSoftwareItem] = []
    public var isCheckingUpdates: Bool = false
    public var startupItems: [StartupItemInfo] = []
    var changingStartupItemID: StartupItemInfo.ID?

    // Optimize State
    public var optimizeTasks: [OptimizeTaskItem] = []
    public var isRunningOptimize: Bool { runningCleanup?.operation == Self.optimizeOperation }

    // Analyze State
    public var analyzeTargets: [QuickAnalyzeTarget] = []
    public var currentDiskNode: DiskEntryNode?
    public var largestFiles: [LargeFileItem] = []
    public var analyzePathStack: [String] = []
    public var isScanningDisk: Bool = false

    // Slim State
    public var slimCandidates: [UniversalSlimCandidate] = []
    public var isScanningSlim: Bool = false

    // Wi-Fi low latency
    var isChangingWiFi = false
    /// The user quit while the change was still running.
    var quitsAfterWiFiChange = false

    // Whitelist & History
    public var whitelistRules: [String] = []
    public var historyEntries: [OperationLogEntry] = []

    // Services
    public let monitor = SystemStatusMonitor()
    public let whitelistStore: WhitelistStore
    public let logger: OperationLogger
    public let utilities = SystemUtilitiesService()
    public let overlayController = CleanScreenOverlayController()

    private var telemetryTask: Task<Void, Never>?

    public init(whitelistStore: WhitelistStore = WhitelistStore(), logger: OperationLogger = OperationLogger()) {
        self.whitelistStore = whitelistStore
        self.logger = logger
        let analyzeService = AnalyzeService()
        self.analyzeTargets = analyzeService.quickTargets()
        self.optimizeTasks = OptimizeService(logger: logger).defaultTasks()
        self.whitelistRules = (try? whitelistStore.loadEntries()) ?? WhitelistStore.defaultProtectedPatterns
        logger.importPreviousLog()
        self.historyEntries = logger.loadEntries()
        startLiveTelemetry()
    }

    public func startLiveTelemetry() {
        guard telemetryTask == nil else { return }
        telemetryTask = Task { [weak self] in
            guard let self else { return }
            // Warm-up sample for CPU delta baseline
            _ = await self.monitor.sampleSnapshot(includeProcesses: false)
            try? await Task.sleep(for: .milliseconds(350))

            var tick = 0
            while !Task.isCancelled {
                let includeProcs = (tick % 2 == 0) || self.latestSnapshot == nil
                var snap = await self.monitor.sampleSnapshot(includeProcesses: includeProcs)
                if !includeProcs, let prev = self.latestSnapshot {
                    snap = SystemStatusSnapshot(
                        timestamp: snap.timestamp,
                        machineModel: snap.machineModel,
                        chipBrand: snap.chipBrand,
                        macOSVersion: snap.macOSVersion,
                        uptimeSeconds: snap.uptimeSeconds,
                        healthScore: snap.healthScore,
                        cpu: snap.cpu,
                        memory: snap.memory,
                        disk: snap.disk,
                        network: snap.network,
                        power: snap.power,
                        topProcesses: prev.topProcesses,
                        zombieCount: prev.zombieCount
                    )
                }

                let privacy = await Task.detached(priority: .utility) {
                    SystemUtilitiesService.samplePrivacySensors()
                }.value

                self.latestSnapshot = snap
                self.privacyState = privacy
                Self.pushSample(&self.cpuHistory, value: snap.cpu.totalPercent, maxCount: 60)
                Self.pushSample(&self.memoryHistory, value: snap.memory.usedPercent, maxCount: 60)
                Self.pushSample(&self.netDownHistory, value: snap.network.downloadBytesPerSec, maxCount: 60)
                Self.pushSample(&self.netUpHistory, value: snap.network.uploadBytesPerSec, maxCount: 60)
                Self.pushSample(&self.diskReadHistory, value: snap.disk.readBytesPerSec, maxCount: 60)
                Self.pushSample(&self.diskWriteHistory, value: snap.disk.writeBytesPerSec, maxCount: 60)

                tick &+= 1
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private static func pushSample(_ array: inout [Double], value: Double, maxCount: Int) {
        array.append(value)
        if array.count > maxCount {
            array.removeFirst(array.count - maxCount)
        }
    }

    public func postBanner(_ message: String) {
        statusBannerMessage = message
        historyEntries = logger.loadEntries()
        AccessibilityNotification.Announcement(message).post()
    }

    public var lifetimeFreedBytes: UInt64 {
        historyEntries.reduce(0) { $0 + $1.freedBytes }
    }

    public func openDoctor() {
        doctorChecks = OptimizeService(logger: logger).runDoctorChecks(snapshot: latestSnapshot)
        showDoctorSheet = true
    }

    // MARK: - Software Actions

    public func runSoftwareScan() {
        guard !isScanningApps, changingStartupItemID == nil else { return }
        isScanningApps = true
        let includeData = includePersonalDataOnUninstall
        Task {
            let (apps, startups) = await Task.detached(priority: .userInitiated) {
                let svc = SoftwareService()
                return (
                    svc.scanInstalledApps(includePersonalDataByDefault: includeData),
                    svc.scanStartupItems()
                )
            }.value
            self.installedApps = apps
            self.startupItems = startups
            self.isScanningApps = false
        }
    }

    public func checkSoftwareUpdates() {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                SoftwareService().checkOutdatedSoftware()
            }.value
            self.outdatedSoftware = found
            self.isCheckingUpdates = false
            self.postBanner(found.isEmpty ? "All checked Homebrew & App Store packages are up to date." : "Found \(found.count) available software updates.")
        }
    }

    private static func uninstallOperation(_ app: InstalledAppInfo) -> String { "uninstall:\(app.name)" }

    func isUninstalling(_ app: InstalledAppInfo) -> Bool {
        runningCleanup?.operation == Self.uninstallOperation(app)
    }

    /// Only uninstalling Docker itself may remove Docker's data.
    static func uninstallRequests(for app: InstalledAppInfo) -> [DeletionRequestItem] {
        let isDocker = app.bundleIdentifier == DockerDesktop.bundleIdentifier
        return app.associatedItems.filter(\.isSelected).map {
            DeletionRequestItem(path: $0.path, expectedSizeBytes: $0.sizeBytes, allowsDockerData: isDocker)
        }
    }

    public func uninstallApp(_ app: InstalledAppInfo, permanent: Bool = false) {
        requestDeletion(
            operation: Self.uninstallOperation(app),
            items: Self.uninstallRequests(for: app),
            mode: permanent ? .permanent : .moveToTrash
        ) { result in
            self.refreshDockerPresence()
            guard let index = self.installedApps.firstIndex(where: { $0.id == app.id }) else { return }
            if result.gone.covers(app.bundlePath) {
                self.installedApps.remove(at: index)
            } else {
                self.installedApps[index].associatedItems.removeAll { result.gone.covers($0.path) }
            }
        }
    }

    // MARK: - Optimize Actions

    private static let optimizeOperation = "maintenance"

    public func runSelectedOptimizations() {
        guard beginCleanup(Self.optimizeOperation, paths: []) else { return }
        let tasksSnapshot = optimizeTasks
        let isDry = dryRunMode
        let log = logger
        let onProgress = cleanupProgress
        Task {
            defer { endCleanup() }
            let updated = await Task.detached(priority: .userInitiated) {
                OptimizeService(logger: log).executeTasks(tasksSnapshot, dryRun: isDry, onProgress: onProgress)
            }.value
            self.optimizeTasks = updated
            let appliedCount = updated.filter { $0.status == .completed }.count
            self.postBanner(isDry ? "Dry run: \(appliedCount) tasks would run." : "Maintenance finished: \(appliedCount) tasks done.")
        }
    }

    // MARK: - Analyze Actions

    public func openAnalyzeLocation(_ path: String, pushBreadcrumb: Bool = true) {
        guard !isScanningDisk else { return }
        isScanningDisk = true
        let standardized = (path as NSString).standardizingPath
        if pushBreadcrumb {
            if let idx = analyzePathStack.firstIndex(of: standardized) {
                analyzePathStack = Array(analyzePathStack.prefix(through: idx))
            } else {
                analyzePathStack.append(standardized)
            }
        } else {
            analyzePathStack = [standardized]
        }

        Task {
            let (node, bigFiles) = await Task.detached(priority: .userInitiated) {
                let svc = AnalyzeService()
                let tree = svc.scanDirectory(at: standardized)
                let large = svc.scanLargestFiles(at: standardized)
                return (tree, large)
            }.value
            self.currentDiskNode = node
            self.largestFiles = bigFiles
            self.isScanningDisk = false
        }
    }

    static let analyzeTrashOperation = "analyze-trash"

    public func trashAnalyzeEntry(_ entry: DiskEntryNode) {
        let request = DeletionRequestItem(path: entry.path, expectedSizeBytes: entry.sizeBytes)
        requestDeletion(operation: Self.analyzeTrashOperation, items: [request], mode: .moveToTrash) { result in
            if let parent = self.analyzePathStack.last, result.gone.covers(entry.path) {
                self.openAnalyzeLocation(parent, pushBreadcrumb: true)
            }
        }
    }

    // MARK: - Slim Actions

    public func runSlimScan() {
        guard !isScanningSlim else { return }
        isScanningSlim = true
        let store = whitelistStore, log = logger
        Task {
            let found = await Task.detached(priority: .userInitiated) {
                SlimService(whitelistStore: store, logger: log).scanUniversalCandidates()
            }.value
            self.slimCandidates = found
            self.isScanningSlim = false
            self.postBanner("Found \(found.count) apps with Intel code you can remove.")
        }
    }

    public func executeSelectedSlim() {
        let selected = slimCandidates.filter { $0.isSelected && $0.skipReason == nil }
        guard !selected.isEmpty, beginCleanup("slim", paths: selected.map(\.bundlePath)) else { return }
        let isDry = dryRunMode
        let store = whitelistStore, log = logger
        Task {
            defer { endCleanup() }
            var reclaimed: UInt64 = 0
            var succeededIDs = Set<String>()
            var lastNote = ""
            for (index, candidate) in selected.enumerated() {
                runningCleanup?.step = WorkStep(current: index + 1, total: selected.count)
                let outcome = await Task.detached(priority: .userInitiated) {
                    SlimService(whitelistStore: store, logger: log).slimCandidate(candidate, dryRun: isDry)
                }.value
                lastNote = outcome.message
                if outcome.success {
                    reclaimed += outcome.reclaimedBytes
                    if !isDry { succeededIDs.insert(candidate.id) }
                }
            }
            self.slimCandidates.removeAll { succeededIDs.contains($0.id) }
            self.postBanner("\(isDry ? "[Dry-Run]" : "Slimmed:") \(ChonkFormat.bytes(reclaimed)) (\(lastNote))")
        }
    }

    // MARK: - Whitelist Management

    public func addWhitelistRule(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !whitelistRules.contains(trimmed) else { return }
        if saveWhitelist(whitelistRules + [trimmed]) {
            postBanner("Added to protection whitelist: \(trimmed)")
        }
    }

    public func removeWhitelistRule(_ path: String) {
        _ = saveWhitelist(whitelistRules.filter { $0 != path })
    }

    private func saveWhitelist(_ rules: [String]) -> Bool {
        do {
            // A list that can't be read must not be replaced by a shorter one.
            _ = try whitelistStore.loadEntries()
            try whitelistStore.saveEntries(rules)
            whitelistRules = rules
            return true
        } catch {
            postBanner("Protected paths were not saved. \(error.localizedDescription)")
            return false
        }
    }

    public func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
