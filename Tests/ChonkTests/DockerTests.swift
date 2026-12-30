import Testing
import Foundation
@testable import ChonkCore

private func imageID(_ digit: Character) -> String { "sha256:" + String(repeating: digit, count: 64) }
private func containerID(_ digit: Character) -> String { String(repeating: digit, count: 64) }

/// Answers like Docker and remembers every request. Nothing here reaches the real Docker.
private final class FakeDocker: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    /// What the lists look like now. Tests change it to act out something that happened after the scan.
    var images: [[String: Any]]
    var containers: [[String: Any]]
    var cacheBytes = 1_500
    var system = "Docker Desktop"
    var driverStatus = [["Backing Filesystem", "extfs"]]
    /// Answers for one path, instead of the normal one.
    var answers: [String: (Int, String)] = [:]
    var failures: [String: DockerError] = [:]

    init() {
        images = [
            ["Id": imageID("a"), "RepoTags": ["shop:dev"], "Created": 1_700_000_000, "Size": 1_000, "SharedSize": 600, "Containers": 0],
            ["Id": imageID("b"), "RepoTags": ["db:15", "db:latest"], "RepoDigests": ["db@sha256:1"], "Size": 900, "SharedSize": 0, "Containers": 0],
            ["Id": imageID("c"), "RepoTags": NSNull(), "Size": 50, "SharedSize": -1, "Containers": 0],
            ["Id": imageID("d"), "RepoTags": ["web:1"], "Size": 5_000, "SharedSize": 600, "Containers": 1]
        ]
        containers = [
            ["Id": containerID("1"), "Names": ["/web"], "Image": "web:1", "ImageID": imageID("d"), "State": "running", "SizeRw": 7],
            ["Id": containerID("2"), "Names": ["/old-job"], "Image": "web:1", "ImageID": imageID("d"), "State": "exited", "SizeRw": 30],
            ["Id": containerID("3"), "Names": ["/new"], "Image": "web:1", "ImageID": imageID("d"), "State": "created"],
            ["Id": containerID("4"), "Names": ["/nap"], "Image": "web:1", "ImageID": imageID("d"), "State": "paused"],
            ["Id": containerID("5"), "Names": ["/odd"], "Image": "web:1", "ImageID": imageID("d"), "State": "something-new"]
        ]
    }

    var requests: [String] { lock.withLock { log } }
    var changes: [String] { requests.filter { !$0.hasPrefix("GET") } }
    var engine: DockerEngine { DockerEngine(sender: { try self.reply(to: $0) }) }

    func reply(to request: DockerRequest) throws -> DockerEngine.Reply {
        let line = "\(request.method) \(try request.path())"
        lock.withLock { log.append(line) }
        if let error = failures[line] { throw error }
        if let (status, body) = answers[line] { return .init(status: status, body: body) }
        switch request {
        case .info: return json(["OperatingSystem": system, "DriverStatus": driverStatus])
        case .usage:
            return json([
                "LayersSize": images.reduce(600) { $0 + ($1["Size"] as! Int) - max(0, $1["SharedSize"] as! Int) },
                "Images": images, "Containers": containers,
                "Volumes": [
                    ["Name": "pgdata", "Labels": NSNull(), "UsageData": ["Size": 4_000, "RefCount": 1]],
                    ["Name": containerID("e"), "Labels": ["com.docker.volume.anonymous": ""], "UsageData": ["Size": -1, "RefCount": 0]],
                    ["Name": "unknown"]
                ],
                "BuildCache": [
                    ["Size": cacheBytes, "InUse": false, "Shared": false],
                    ["Size": 70, "InUse": true, "Shared": false],
                    ["Size": 900, "InUse": false, "Shared": true]
                ]
            ])
        case .inspectImage(let tag):
            guard let image = images.first(where: { ($0["RepoTags"] as? [String] ?? []).contains(tag) }) else {
                return .init(status: 404, body: #"{"message":"No such image"}"#)
            }
            return json(["Id": image["Id"] as! String])
        case .pruneBuildCache: cacheBytes = 0
        case .removeImage(let reference):
            images = images.compactMap { image in
                let tags = (image["RepoTags"] as? [String] ?? []).filter { $0 != reference }
                if image["Id"] as! String == reference || (tags.isEmpty && image["RepoTags"] is [String]) { return nil }
                return image.merging(["RepoTags": tags]) { old, new in old is NSNull ? old : new }
            }
        case .removeContainer(let id): containers.removeAll { $0["Id"] as! String == id }
        }
        return .init(status: 200, body: "[]")
    }

    private func json(_ value: [String: Any]) -> DockerEngine.Reply {
        .init(status: 200, body: String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self))
    }
}

private final class DockerBox {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("chonk-docker-\(UUID().uuidString)")
    let docker = FakeDocker()
    let whitelist: WhitelistStore
    let logger: OperationLogger

    init() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        whitelist = WhitelistStore(fileURL: home.appendingPathComponent("whitelist"))
        try whitelist.saveEntries([])
        logger = OperationLogger(logFileURL: home.appendingPathComponent("operations.log"))
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var cleaner: DockerCleaner { cleaner(engine: docker.engine) }

    /// `images` is where the running Docker keeps its data. Nil means the usual place.
    func cleaner(engine: DockerEngine, images: [String]? = nil) -> DockerCleaner {
        let images = images ?? [DockerDesktop.diskImagePath(home: home.path)]
        return DockerCleaner(engine: engine, whitelistStore: whitelist, logger: logger, home: home.path, openDiskImages: { images })
    }

    /// Everything a user could tick, in the order the screen lists it.
    func everything() throws -> [DockerRemoval] {
        let usage = try DockerScanner(engine: docker.engine).scan()
        return [.buildCache] + usage.unusedImages.map(DockerRemoval.image) + usage.stoppedContainers.map(DockerRemoval.container)
    }
}

@Suite("Docker")
struct DockerTests {
    @Test("Lists only what nothing uses, with honest sizes")
    func scan() throws {
        let docker = FakeDocker()
        let usage = try DockerScanner(engine: docker.engine).scan()

        #expect(usage.unusedImages.map(\.title) == ["db:15", "shop:dev", "Untagged cccccccccccc"])
        #expect(usage.unusedImages.map(\.ownBytes) == [900, 400, 50])
        #expect(usage.unusedImages.map(\.sharedBytes) == [0, 600, 0])
        #expect(usage.unusedImages.map(\.origin) == [.registry, .builtHere, .builtHere])
        // Paused and unknown states count as in use
        #expect(usage.stoppedContainers.map(\.name) == ["old-job", "new"])
        #expect(usage.stoppedContainers.map(\.sizeBytes) == [30, 0])
        #expect(usage.volumes.map(\.title) == ["pgdata", "Unnamed eeeeeeeeeeee", "unknown"])
        #expect(usage.volumes.map(\.sizeBytes) == [4_000, nil, nil])
        #expect(usage.volumes.map(\.isInUse) == [true, false, true])
        #expect(usage.buildCacheBytes == 1_500)
        #expect(usage.totalBytes == 600 + 400 + 900 + 50 + 4_400 + 37 + 1_570)
        #expect(docker.changes.isEmpty)
    }

    @Test("Nothing is preselected in the lists, and an image a container names counts as used")
    func scanIsCareful() throws {
        let docker = FakeDocker()
        docker.containers.append(["Id": containerID("6"), "Image": "shop:dev", "ImageID": imageID("f"), "State": "exited"])
        let usage = try DockerScanner(engine: docker.engine).scan()
        #expect(!usage.unusedImages.contains { $0.title == "shop:dev" })
        docker.containers[1]["Image"] = imageID("d")
        #expect(try DockerScanner(engine: docker.engine).scan().stoppedContainers.first { $0.name == "old-job" }?.imageName == "dddddddddddd")
        #expect(usage.stoppedContainers.contains { $0.name == "666666666666" })
        #expect(!usage.unusedImages.contains(where: \.isSelected) && !usage.stoppedContainers.contains(where: \.isSelected))
    }

    @Test("With the containerd store no image claims it can be downloaded again")
    func containerdOrigin() throws {
        let docker = FakeDocker()
        docker.driverStatus = [["driver-type", "io.containerd.snapshotter.v1"]]
        let usage = try DockerScanner(engine: docker.engine).scan()
        #expect(usage.unusedImages.allSatisfy { $0.origin == .unknown })
    }

    @Test("An empty Docker is fine")
    func emptyDocker() throws {
        let docker = FakeDocker()
        docker.answers["GET /v1.44/system/df"] = (200, #"{"LayersSize":0,"Images":null,"Containers":null,"Volumes":null,"BuildCache":null}"#)
        let usage = try DockerScanner(engine: docker.engine).scan()
        #expect(usage.unusedImages.isEmpty && usage.volumes.isEmpty && usage.totalBytes == 0)
    }

    @Test("Says what is wrong when Docker can't be read")
    func scanErrors() {
        let usage = "GET /v1.44/system/df"
        func error(_ prepare: (FakeDocker) -> Void) -> DockerError? {
            let docker = FakeDocker()
            prepare(docker)
            return #expect(throws: DockerError.self) { try DockerScanner(engine: docker.engine).scan() }
        }
        #expect(error { $0.answers[usage] = (400, #"{"message":"client version 1.44 is too new. Maximum supported API version is 1.43"}"#) } == .dockerTooOld)
        #expect(error { $0.answers[usage] = (400, #"{"message":"client version 1.44 is too old. Minimum supported API version is 1.50"}"#) } == .chonkTooOld)
        #expect(error { $0.answers[usage] = (500, #"{"message":"starting"}"#) } == .refused(status: 500, message: "starting"))
        #expect(error { $0.answers[usage] = (502, "") } == .refused(status: 502, message: "Docker answered with error 502."))
        #expect(error { $0.answers[usage] = (200, "not json") } == .unreadable)
        #expect(error { $0.failures[usage] = .notRunning } == .notRunning)
        #expect(error { $0.system = "Ubuntu 24.04" } == .notDockerDesktop)
        #expect(error { $0.system = "" } == .notDockerDesktop)
    }

    @Test("Without a socket Docker isn't running")
    func missingSocket() {
        let engine = DockerEngine(home: "/tmp/chonk-no-home-\(UUID().uuidString)")
        #expect(throws: DockerError.notRunning) { try DockerScanner(engine: engine).scan() }
    }

    @Test("The requests are exactly these")
    func requestPaths() throws {
        let id = containerID("a")
        let all: [(DockerRequest, String)] = [
            (.info, "GET /v1.44/info"),
            (.usage, "GET /v1.44/system/df"),
            (.inspectImage("team/app_1:v1.0-rc"), "GET /v1.44/images/team/app_1:v1.0-rc/json"),
            (.pruneBuildCache, "POST /v1.44/build/prune?all=true"),
            (.removeImage("registry.example.com:5000/team/app_1:v1.0-rc"), "DELETE /v1.44/images/registry.example.com:5000/team/app_1:v1.0-rc"),
            (.removeImage(imageID("a")), "DELETE /v1.44/images/\(imageID("a"))"),
            (.removeContainer(id: id), "DELETE /v1.44/containers/\(id)")
        ]
        for (request, line) in all { #expect(try "\(request.method) \(request.path())" == line) }
    }

    @Test("A name that could change the request is refused", arguments: [
        "", "a?force=1", "a#b", "../volumes/pgdata", "a/../../volumes/pgdata", "a b", "a%2e%2e", "/a", "a//b", "a\nb", "{a,b}", "[1-9]", "-a"
    ])
    func refusesOddNames(name: String) {
        #expect(throws: DockerError.invalidReference(name)) { try DockerRequest.removeImage(name).path() }
        #expect(throws: DockerError.invalidReference(name)) { try DockerRequest.inspectImage(name).path() }
        #expect(throws: DockerError.invalidReference(name)) { try DockerRequest.removeContainer(id: name).path() }
    }

    @Test("Removes in a safe order, never forces and never touches volumes")
    func clean() throws {
        let box = try DockerBox()
        let steps = Steps(), items = try box.everything()
        let result = try box.cleaner.clean(items, dryRun: false, onProgress: steps.handler)
        #expect(steps.all == (1...items.count).map { "\($0)/\(items.count)" })

        #expect(box.docker.changes == [
            "DELETE /v1.44/containers/\(containerID("2"))",
            "DELETE /v1.44/containers/\(containerID("3"))",
            "DELETE /v1.44/images/db:15",
            "DELETE /v1.44/images/db:latest",
            "DELETE /v1.44/images/shop:dev",
            "DELETE /v1.44/images/\(imageID("c"))",
            "POST /v1.44/build/prune?all=true"
        ])
        for word in ["volume", "force", "v="] { #expect(!box.docker.requests.contains { $0.contains(word) }) }
        #expect(result.removed.count == 6 && result.skipped.isEmpty)
        #expect(result.bytesFreed == 30 + 900 + 400 + 50 + 1_500)

        let entry = try #require(box.logger.loadEntries().first)
        #expect(entry.action == "docker" && entry.mode == DeletionMode.permanent.rawValue && !entry.dryRun)
        #expect(entry.itemCount == 6 && entry.freedBytes == 2_880 && entry.paths.contains("Image shop:dev"))
    }

    @Test("Dry run changes nothing")
    func dryRun() throws {
        let box = try DockerBox()
        let result = try box.cleaner.clean(try box.everything(), dryRun: true)
        #expect(box.docker.changes.isEmpty)
        #expect(result.removed.count == 6 && result.bytesFreed == 2_880)
        let entry = try #require(box.logger.loadEntries().first)
        #expect(entry.dryRun && entry.freedBytes == 0)
    }

    @Test("Keeps what changed after the scan")
    func changedSinceScan() throws {
        let box = try DockerBox()
        let items = try box.everything()
        // shop:dev gets a container, db loses a tag, the untagged image disappears, old-job starts again
        box.docker.containers.append(["Id": containerID("7"), "Image": "shop:dev", "ImageID": imageID("a"), "State": "created"])
        box.docker.images[1]["RepoTags"] = ["db:latest"]
        box.docker.images.remove(at: 2)
        box.docker.containers[1]["State"] = "running"
        box.docker.cacheBytes = 0

        let result = try box.cleaner.clean(items, dryRun: false)
        #expect(box.docker.changes == ["DELETE /v1.44/containers/\(containerID("3"))"])
        #expect(result.removed == ["Container new"])
        #expect(result.skipped == [
            .init(name: "Container old-job", reason: "It is running again"),
            .init(name: "Image db:15", reason: "Its tags changed since the scan"),
            .init(name: "Image shop:dev", reason: "A container uses it now")
        ])
    }

    @Test("A build that takes over a tag during the cleaning keeps its new image")
    func tagMovesDuringClean() throws {
        let box = try DockerBox()
        let items = try box.everything()
        let docker = box.docker
        let engine = DockerEngine(sender: { request in
            // `docker build -t shop:dev .` finishes while the first container is being removed.
            if request == .removeContainer(id: containerID("2")) {
                docker.images[0]["RepoTags"] = NSNull()
                docker.images.append(["Id": imageID("f"), "RepoTags": ["shop:dev"], "Size": 2_000, "SharedSize": 0, "Containers": 0])
            }
            return try docker.reply(to: request)
        })
        let result = try box.cleaner(engine: engine).clean(items, dryRun: false)
        #expect(!docker.changes.contains { $0.contains("shop:dev") })
        #expect(docker.images.contains { $0["Id"] as! String == imageID("f") })
        #expect(result.skipped == [.init(name: "Image shop:dev", reason: "Its tag belongs to a newer image now")])
    }

    @Test("Says which tags went when Docker refuses the next one")
    func partlyRemovedImage() throws {
        let box = try DockerBox()
        let image = try #require(try box.everything().first { $0.name == "Image db:15" })
        box.docker.answers["DELETE /v1.44/images/db:latest"] = (409, #"{"message":"conflict"}"#)
        let result = try box.cleaner.clean([image], dryRun: false)
        #expect(result.removed == ["Tag db:15"])
        #expect(result.skipped == [.init(name: "Image db:15", reason: "conflict")])
        #expect(try #require(box.logger.loadEntries().first).paths == ["Tag db:15"])
        // A tag that is already gone doesn't stop the others.
        let second = try DockerBox()
        second.docker.answers["GET /v1.44/images/db:15/json"] = (404, "")
        #expect(try second.cleaner.clean([image], dryRun: false).removed == ["Image db:15"])
        #expect(second.docker.changes == ["DELETE /v1.44/images/db:latest"])
    }

    @Test("Protection also counts where the user moved Docker's data")
    func protectedMovedData() throws {
        let box = try DockerBox()
        let items = try box.everything()
        try box.whitelist.saveEntries(["/Volumes/Big"])
        let moved = box.cleaner(engine: box.docker.engine, images: ["/Volumes/Big/DockerDesktop/Docker.raw"])
        #expect(throws: DockerError.protected) { try moved.clean(items, dryRun: false) }
        // Not knowing where the data is means not knowing whether it is protected.
        #expect(throws: DockerError.unknownLocation) { try box.cleaner(engine: box.docker.engine, images: []).clean(items, dryRun: false) }
        #expect(box.docker.changes.isEmpty)
    }

    @Test("Finds the disk image a program has open, whatever the folder is called")
    func openDiskImages() throws {
        let box = try DockerBox()
        let folder = box.home.appendingPathComponent("Dữ liệu * Docker")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Docker.raw")
        try Data(count: 10).write(to: file)
        func isFound() -> Bool { DockerDesktop.openDiskImages().contains { $0.contains("/Dữ liệu * Docker/Docker.raw") } }
        #expect(!isFound())
        let handle = try FileHandle(forReadingFrom: file)
        #expect(isFound())
        try handle.close()
    }

    @Test("A protected Docker folder stops everything", arguments: [
        "Library/Containers/com.docker.docker", "Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", "Library/Containers/*docker*"
    ])
    func protectedData(rule: String) throws {
        let box = try DockerBox()
        let items = try box.everything()
        try box.whitelist.saveEntries(["\(box.home.path)/\(rule)"])
        for dryRun in [true, false] {
            #expect(throws: DockerError.protected) { try box.cleaner.clean(items, dryRun: dryRun) }
        }
        #expect(box.docker.changes.isEmpty)
    }

    @Test("An unreadable protected list stops everything")
    func unreadableList() throws {
        let box = try DockerBox()
        let items = try box.everything()
        chmod(box.whitelist.fileURL.path, 0o000)
        #expect(throws: WhitelistError.self) { try box.cleaner.clean(items, dryRun: false) }
        #expect(box.docker.changes.isEmpty)
    }

    @Test("Carries on after a refusal and stays quiet about what was already gone")
    func refusals() throws {
        let box = try DockerBox()
        let items = try box.everything()
        box.docker.answers["DELETE /v1.44/images/db:15"] = (409, #"{"message":"conflict: image is being used"}"#)
        box.docker.answers["DELETE /v1.44/images/shop:dev"] = (404, #"{"message":"No such image"}"#)
        let result = try box.cleaner.clean(items, dryRun: false)
        #expect(!box.docker.changes.contains("DELETE /v1.44/images/db:latest"))
        #expect(box.docker.changes.last == "POST /v1.44/build/prune?all=true")
        #expect(result.skipped == [.init(name: "Image db:15", reason: "conflict: image is being used")])
        #expect(!result.removed.contains("Image shop:dev"))
    }

    @Test("Stops when Docker goes away, without guessing what was freed")
    func dockerGoesAway() throws {
        let box = try DockerBox()
        let items = try box.everything()
        box.docker.failures["DELETE /v1.44/images/db:15"] = .noAnswer
        let asked = Counter()
        let docker = box.docker
        let engine = DockerEngine(sender: { request in
            // The first look works. By the second one Docker has quit.
            if request == .usage && asked.next() > 1 { throw DockerError.notRunning }
            return try docker.reply(to: request)
        })
        let result = try box.cleaner(engine: engine).clean(items, dryRun: false)
        #expect(docker.changes.last == "DELETE /v1.44/images/db:15")
        #expect(result.removed == ["Container old-job", "Container new"])
        #expect(result.skipped.count == 4 && result.skipped[1].reason == "Not tried, because Docker stopped answering")
        #expect(result.bytesFreed == nil)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}
