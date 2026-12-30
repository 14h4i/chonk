import AppKit
import Foundation
import Testing
@testable import Chonk
@testable import ChonkCore

@Suite("What the buttons may start")
@MainActor
struct AppStateTests {
    private static func makeState() throws -> AppState {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-state-\(UUID().uuidString)")
        let list = WhitelistStore(fileURL: folder.appendingPathComponent("whitelist"))
        try list.saveEntries([])
        return AppState(whitelistStore: list, logger: OperationLogger(logFileURL: folder.appendingPathComponent("log")))
    }

    private func update(_ name: String, command: String) -> OutdatedSoftwareItem {
        OutdatedSoftwareItem(
            id: name, name: name, currentVersion: "1", latestVersion: "2", channel: .homebrewFormula, updateCommandPreview: command
        )
    }

    @Test("Cleanups, updates, slimming and maintenance never overlap")
    func oneLock() async throws {
        let state = try Self.makeState()
        let first = update("first", command: "/bin/sleep 0.3"), second = update("second", command: "/usr/bin/true")
        state.outdatedSoftware = [first, second]
        state.slimCandidates = [UniversalSlimCandidate(
            appName: "None", bundleIdentifier: "x", bundlePath: "/nonexistent/None.app", totalAppBytes: 1,
            estimatedIntelBytes: 1, signingAuthority: "", universalBinaryPaths: [], isSelected: true, skipReason: nil
        )]

        state.updateSoftware(first)
        #expect(state.isUpdating(first) && state.isDeleting)
        state.updateSoftware(second)
        state.executeSelectedSlim()
        state.runSelectedOptimizations()
        #expect(!state.beginCleanup("clean", paths: []))
        #expect(state.isUpdating(first) && !state.isUpdating(second) && !state.isRunningOptimize)
        #expect(state.statusBannerMessage == "Chonk is still busy with something else.")

        let deadline = Date().addingTimeInterval(10)
        while state.isDeleting && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!state.isDeleting && state.outdatedSoftware == [second])
        #expect(state.beginCleanup("clean", paths: []))
        state.endCleanup()
        #expect(!state.isDeleting)
    }

    @Test("Quitting waits for the Wi-Fi change")
    func quitWaits() throws {
        let state = try Self.makeState()
        #expect(state.shouldQuit() == .terminateNow && !state.quitsAfterWiFiChange)
        state.isChangingWiFi = true
        #expect(state.shouldQuit() == .terminateCancel && state.quitsAfterWiFiChange)
    }

    @Test("Only uninstalling Docker may remove Docker's data")
    func uninstallRequests() {
        func requests(_ bundleIdentifier: String) -> [DeletionRequestItem] {
            AppState.uninstallRequests(for: InstalledAppInfo(
                name: "App", bundleIdentifier: bundleIdentifier, version: "1", bundlePath: "/Applications/App.app",
                architecture: .universal, appSizeBytes: 1, lastUsedDate: nil, isSystemOrAppleApp: false, isRunning: false,
                associatedItems: [
                    AppAssociatedItem(kind: .container, path: "/nonexistent/a", sizeBytes: 1, isSelected: true),
                    AppAssociatedItem(kind: .container, path: "/nonexistent/b", sizeBytes: 1, isSelected: false)
                ]
            ))
        }
        // The unselected item is left out.
        #expect(requests("com.docker.docker").map(\.path) == ["/nonexistent/a"])
        #expect(requests("com.docker.docker").map(\.allowsDockerData) == [true])
        #expect(requests("com.docker.docker.helper").map(\.allowsDockerData) == [false])
    }

    @Test("The Docker question names what goes and what can't come back")
    func dockerQuestion() {
        func image(_ origin: DockerImageOrigin) -> DockerRemoval {
            .image(DockerImage(id: "sha256:\(origin)", tags: ["a"], createdAt: nil, ownBytes: 1, sharedBytes: 0, origin: origin))
        }
        let container = DockerRemoval.container(DockerContainer(id: "c", name: "c", imageName: "a", createdAt: nil, sizeBytes: 1))
        #expect(AppState.dockerConfirmation(for: [.buildCache]).message
            == "Docker will delete the build cache right away, without Trash. Volumes stay. You can’t undo this.")
        let all = AppState.dockerConfirmation(for: [.buildCache, image(.registry), image(.builtHere), container]).message
        #expect(all.contains("the build cache, 2 images, and 1 stopped container"))
        #expect(all.contains("1 image may have been built on this Mac"))
        #expect(all.contains("Files saved only inside that container go too."))
    }

    @Test("Every icon exists on the oldest macOS Chonk supports")
    func iconsExist() throws {
        let list = "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist"
        // Apple may move this list. The check is only for whoever adds an icon.
        guard let names = NSDictionary(contentsOfFile: list), let years = names["symbols"] as? [String: String],
              let releases = names["year_to_release"] as? [String: [String: String]] else { return }
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources").standardizedFileURL
        let files = try FileManager.default.subpathsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        #expect(files.count > 20)
        for file in files {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for match in text.matches(of: /"([a-z0-9]+(?:\.[a-z0-9]+)*)"/) {
                guard let year = years[String(match.1)], let version = releases[year]?["macOS"] else { continue }
                #expect(version.compare("14.0", options: .numeric) != .orderedDescending, "\(match.1) in \(file) needs macOS \(version)")
            }
        }
    }
}
