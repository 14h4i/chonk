import Foundation

/// The only place that removes anything from Docker. Docker has no Trash, so what goes here is gone.
public struct DockerCleaner: Sendable {
    private let engine: DockerEngine
    private let whitelistStore: WhitelistStore
    private let logger: OperationLogger
    private let home: String
    private let openDiskImages: @Sendable () -> [String]

    public init(
        engine: DockerEngine = DockerEngine(),
        whitelistStore: WhitelistStore = WhitelistStore(),
        logger: OperationLogger = OperationLogger(),
        home: String = DockerDesktop.userHome,
        openDiskImages: @escaping @Sendable () -> [String] = DockerDesktop.openDiskImages
    ) {
        self.engine = engine
        self.whitelistStore = whitelistStore
        self.logger = logger
        self.home = home
        self.openDiskImages = openDiskImages
    }

    public func clean(
        _ items: [DockerRemoval],
        dryRun: Bool,
        onProgress: ProgressHandler? = nil
    ) throws -> DockerCleanResult {
        // Fail-closed if whitelist is unreadable
        let rules = try whitelistStore.loadEntries()
        let usualImage = DockerDesktop.diskImagePath(home: home)
        func stopIfProtected(_ path: String) throws {
            let reason = WhitelistStore.protectionReason(for: path, rules: rules, homeDirectory: home)
            guard reason == nil else { throw DockerError.protected }
        }
        try stopIfProtected(usualImage)

        let scanner = DockerScanner(engine: engine)
        let before = try scanner.scan()
        // Docker just answered, so its disk image is open, also when the user moved it.
        let images = openDiskImages()
        guard !images.isEmpty || DockerDesktop.diskImageBytes(home: home) != nil else { throw DockerError.unknownLocation }
        try images.forEach(stopIfProtected)

        var removed: [String] = []
        var skipped: [DockerCleanResult.Skipped] = []
        var estimate: UInt64 = 0
        var lostDocker = false

        // Containers first, because Docker keeps an image for as long as a container refers to it.
        for (index, item) in items.sorted(by: { $0.order < $1.order }).enumerated() {
            onProgress?(index + 1, items.count)
            func skip(_ reason: String) { skipped.append(.init(name: item.name, reason: reason)) }
            if lostDocker {
                skip("Not tried, because Docker stopped answering")
                continue
            }
            switch Self.check(item, against: before) {
            case .gone: continue
            case .changed(let reason): skip(reason)
            case .ready(let bytes):
                var removedTags: [String] = []
                do {
                    if !dryRun { try remove(item, removedTags: &removedTags) }
                    removed.append(item.name)
                    estimate += bytes
                    continue
                } catch DockerError.refused(status: 404, message: _) {
                    // Already gone
                } catch let error as DockerError where error == .notRunning || error == .timedOut || error == .noAnswer {
                    lostDocker = true
                    skip("\(error.localizedDescription) This may or may not have been removed")
                } catch {
                    skip(error.localizedDescription)
                }
                // Some tags went before Docker refused the next one.
                removed += removedTags.map { "Tag \($0)" }
            }
        }

        var bytesFreed: UInt64? = dryRun ? estimate : 0
        if !dryRun && !(removed.isEmpty && skipped.isEmpty) {
            let after = try? scanner.scan().totalBytes
            bytesFreed = after.map { before.totalBytes - min($0, before.totalBytes) }
        }
        logger.record(
            OperationLogEntry(
                action: "docker",
                dryRun: dryRun,
                mode: DeletionMode.permanent.rawValue,
                itemCount: removed.count,
                bytesReclaimed: bytesFreed ?? 0,
                bytesFreed: bytesFreed ?? 0,
                paths: removed,
                notes: skipped.map { "\($0.name): \($0.reason)" }
            )
        )
        return DockerCleanResult(dryRun: dryRun, removed: removed, skipped: skipped, bytesFreed: bytesFreed)
    }

    private enum Check {
        case ready(UInt64)
        case changed(String)
        case gone
    }

    /// Compares the item with what Docker holds now, which may differ from what the user saw.
    private static func check(_ item: DockerRemoval, against now: DockerUsage) -> Check {
        switch item {
        case .buildCache:
            return now.buildCacheBytes > 0 ? .ready(now.buildCacheBytes) : .gone
        case .image(let image):
            guard now.imageIDs.contains(image.id) else { return .gone }
            guard let current = now.unusedImages.first(where: { $0.id == image.id }) else {
                return .changed("A container uses it now")
            }
            guard Set(current.tags) == Set(image.tags) else { return .changed("Its tags changed since the scan") }
            return .ready(current.ownBytes)
        case .container(let container):
            guard now.containerIDs.contains(container.id) else { return .gone }
            guard let current = now.stoppedContainers.first(where: { $0.id == container.id }) else {
                return .changed("It is running again")
            }
            return .ready(current.sizeBytes)
        }
    }

    private func remove(_ item: DockerRemoval, removedTags: inout [String]) throws {
        switch item {
        case .buildCache: try engine.send(.pruneBuildCache)
        case .container(let container): try engine.send(.removeContainer(id: container.id))
        case .image(let image) where image.tags.isEmpty: try engine.send(.removeImage(image.id))
        case .image(let image):
            // Docker refuses an ID with several tags unless it is forced, so the tags go one by one.
            for tag in image.tags {
                do {
                    // A build that finished since the scan may have given the tag to a new image.
                    guard try DockerScanner(engine: engine).imageID(of: tag) == image.id else { throw DockerError.tagMoved }
                    try engine.send(.removeImage(tag))
                    removedTags.append(tag)
                } catch DockerError.refused(status: 404, message: _) {
                    continue
                }
            }
            if removedTags.isEmpty { throw DockerError.refused(status: 404, message: "Already gone") }
        }
    }
}

extension DockerRemoval {
    fileprivate var order: Int {
        switch self {
        case .container: return 0
        case .image: return 1
        case .buildCache: return 2
        }
    }
}
