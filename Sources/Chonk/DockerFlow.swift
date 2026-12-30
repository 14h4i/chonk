import SwiftUI
import AppKit
import ChonkCore

public enum DockerScanState: Equatable, Sendable {
    case notScanned
    case scanning
    case done
    case failed(DockerError)
}

extension DockerImage: SelectableItem {}
extension DockerContainer: SelectableItem {}

extension AppState {
    /// Docker Desktop is installed, or its data is still here after it was removed.
    var hasDocker: Bool { hasDockerApp || dockerDiskBytes != nil }

    /// Cheap enough to run whenever Chonk comes to the front. Doesn't talk to Docker.
    func refreshDockerPresence() {
        hasDockerApp = dockerAppURL != nil
        dockerDiskBytes = DockerDesktop.diskImageBytes()
    }

    private var dockerAppURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: DockerDesktop.bundleIdentifier)
    }

    func openDockerApp() {
        guard let url = dockerAppURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Scanning

    /// `keepsResult` leaves the list of what the last cleanup couldn't remove on the screen.
    func runDockerScan(keepsResult: Bool = false) {
        guard dockerScan != .scanning else { return }
        dockerScan = .scanning
        if !keepsResult { dockerResult = nil }
        refreshDockerPresence()
        Task {
            do {
                show(try await Task.detached(priority: .userInitiated) { try DockerScanner().scan() }.value)
            } catch {
                dockerScan = .failed(error as? DockerError ?? .unreadable)
            }
        }
    }

    func show(_ usage: DockerUsage) {
        dockerImages = usage.unusedImages
        dockerContainers = usage.stoppedContainers
        dockerVolumes = usage.volumes
        dockerCacheBytes = usage.buildCacheBytes
        cleansDockerCache = true
        dockerScan = .done
    }

    // MARK: Selection

    /// Only the build cache starts selected, because Docker can make it again.
    var selectedDockerItems: [DockerRemoval] {
        (cleansDockerCache && dockerCacheBytes > 0 ? [.buildCache] : [])
            + dockerImages.filter(\.isSelected).map(DockerRemoval.image)
            + dockerContainers.filter(\.isSelected).map(DockerRemoval.container)
    }

    /// Images share data, so with an image selected this is the least that comes back.
    var selectedDockerBytes: UInt64 {
        selectedDockerItems.reduce(0) { total, item in
            switch item {
            case .buildCache: return total + dockerCacheBytes
            case .image(let image): return total + image.ownBytes
            case .container(let container): return total + container.sizeBytes
            }
        }
    }

    // MARK: Cleaning

    func cleanDocker() {
        let items = selectedDockerItems
        guard !items.isEmpty else { return }
        if dryRunMode {
            runDockerClean(items)
            return
        }
        pendingConfirmation = DeletionConfirmation(wording: Self.dockerConfirmation(for: items)) { [weak self] in
            self?.runDockerClean(items)
        }
    }

    static func dockerConfirmation(for items: [DockerRemoval]) -> DeletionConfirmation.Wording {
        var images = 0, notDownloadable = 0, containers = 0, cache = false
        for item in items {
            switch item {
            case .buildCache: cache = true
            case .container: containers += 1
            case .image(let image):
                images += 1
                if image.origin != .registry { notDownloadable += 1 }
            }
        }
        func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }
        var parts: [String] = []
        if cache { parts.append("the build cache") }
        if images > 0 { parts.append(count(images, "image")) }
        if containers > 0 { parts.append(count(containers, "stopped container")) }

        var sentences = ["Docker will delete \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) right away, without Trash."]
        if notDownloadable > 0 {
            let which = notDownloadable == images ? (images == 1 ? "The image" : "The images") : count(notDownloadable, "image")
            sentences.append("\(which) may have been built on this Mac, so you may not be able to download \(notDownloadable == 1 ? "it" : "them") again.")
        }
        if containers > 0 { sentences.append("Files saved only inside \(containers == 1 ? "that container go" : "those containers go") too.") }
        sentences.append("Volumes stay. You can’t undo this.")
        return DeletionConfirmation.Wording(
            title: "Delete from Docker?", message: sentences.joined(separator: " "), button: "Delete"
        )
    }

    private func runDockerClean(_ items: [DockerRemoval]) {
        guard beginCleanup("docker", paths: []) else { return }
        let cleaner = DockerCleaner(whitelistStore: whitelistStore, logger: logger)
        let isDry = dryRunMode
        let onProgress = cleanupProgress
        Task {
            defer { endCleanup() }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try cleaner.clean(items, dryRun: isDry, onProgress: onProgress)
                }.value
                dockerResult = result
                postBanner("\(isDry ? "Dry run: " : "")\(result.summary)")
                if !isDry { runDockerScan(keepsResult: true) }
            } catch {
                postBanner(error.localizedDescription)
                // Shows what is wrong with Docker on its screen as well.
                if let error = error as? DockerError, error != .protected { runDockerScan() }
            }
        }
    }
}
