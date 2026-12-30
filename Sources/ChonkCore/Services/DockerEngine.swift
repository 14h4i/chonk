import Foundation
import Darwin

/// Where Docker Desktop keeps its data on this Mac.
public enum DockerDesktop {
    public static let bundleIdentifier = "com.docker.docker"
    public static let userHome = FileManager.default.homeDirectoryForCurrentUser.path

    /// Holds the disk image with every image, container and volume.
    public static func dataFolder(home: String = userHome) -> String {
        "\(home)/Library/Containers/\(bundleIdentifier)/Data/vms"
    }

    public static func diskImagePath(home: String = userHome) -> String { "\(dataFolder(home: home))/0/data/Docker.raw" }

    /// The space the disk image really takes. The file claims to be far larger than that.
    public static func diskImageBytes(home: String = userHome) -> UInt64? {
        var info = stat()
        guard lstat(diskImagePath(home: home), &info) == 0 else { return nil }
        return UInt64(max(0, info.st_blocks)) * 512
    }

    // MARK: A disk image the user moved

    /// Whatever folder it is in, Docker keeps one of these names. In lowercase.
    static let diskImageNames: Set<String> = ["docker.raw", "docker.qcow2"]

    /// Tells whether removing a path would remove a disk image the user moved out of its usual place.
    static func movedDataCheck(home: String = userHome) -> (String) -> Bool {
        let open = openDiskImages()
        // Searching a folder can take seconds. It is only needed when Docker was used here and its usual place is empty.
        var info = stat()
        let wasUsedHere = lstat("\(home)/Library/Containers/\(bundleIdentifier)", &info) == 0
        let mustSearch = wasUsedHere && diskImageBytes(home: home) == nil
        return { path in
            WhitelistStore.protectionReason(for: path, rules: open, homeDirectory: home) != nil
                || (mustSearch && isDiskImage(inside: path))
        }
    }

    /// True when a disk image is somewhere inside `folder`. Links aren't followed, because removing the folder
    /// leaves what they point to.
    static func isDiskImage(inside folder: String) -> Bool {
        guard let root = strdup(folder) else { return true }
        defer { free(root) }
        var roots: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT | FTS_XDEV, nil) else { return false }
        defer { fts_close(walk) }
        let lengths = Set(diskImageNames.map(\.utf8.count))
        guard let nameOffset = MemoryLayout<FTSENT>.offset(of: \.fts_name) else { return true }
        while let entry = fts_read(walk) {
            guard lengths.contains(Int(entry.pointee.fts_namelen)) else { continue }
            let name = String(cString: (UnsafeRawPointer(entry) + nameOffset).assumingMemoryBound(to: CChar.self))
            if diskImageNames.contains(name.lowercased()) { return true }
        }
        return false
    }

    /// The disk images that running programs of this user have open, which is where Docker really keeps its data.
    /// Docker's settings say it too, but macOS asks the user before an app may read them.
    public static func openDiskImages() -> [String] {
        var found: Set<String> = []
        for pid in numbers({ proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0, $1) }, of: pid_t.self) where pid > 0 {
            for file in numbers({ proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0, $1) }, of: proc_fdinfo.self)
            where file.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { continue }
                let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if diskImageNames.contains((path as NSString).lastPathComponent.lowercased()) { found.insert(path) }
            }
        }
        return found.sorted()
    }

    /// Asks the system for a list whose length it only tells when asked without a buffer.
    private static func numbers<Item>(_ ask: (UnsafeMutableRawPointer?, Int32) -> Int32, of type: Item.Type) -> [Item] {
        let stride = MemoryLayout<Item>.stride
        // Some room for what appears between the two calls.
        let capacity = Int(ask(nil, 0)) / stride + 32
        let buffer = UnsafeMutablePointer<Item>.allocate(capacity: capacity)
        defer { buffer.deallocate() }
        let bytes = Int(ask(buffer, Int32(capacity * stride)))
        return bytes > 0 ? Array(UnsafeBufferPointer(start: buffer, count: bytes / stride)) : []
    }
}

public enum DockerError: Error, Equatable, LocalizedError {
    case notRunning
    case timedOut
    case noAnswer
    case dockerTooOld
    case chonkTooOld
    case notDockerDesktop
    case protected
    case unknownLocation
    case tagMoved
    case invalidReference(String)
    case refused(status: Int, message: String)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .notRunning: return "Docker isn’t running."
        case .timedOut: return "Docker took too long to answer."
        case .noAnswer: return "Docker stopped answering."
        case .dockerTooOld: return "This version of Docker is too old. Update Docker Desktop, then try again."
        case .chonkTooOld: return "This version of Docker is newer than Chonk supports. Update Chonk, then try again."
        case .notDockerDesktop: return "Chonk only works with Docker Desktop on this Mac."
        case .protected: return "Docker’s data is in your protected list, so nothing was removed."
        case .unknownLocation: return "Chonk couldn’t find where Docker keeps its data, so it can’t check your protected list. Nothing was removed."
        case .tagMoved: return "Its tag belongs to a newer image now"
        case .invalidReference(let name): return "Docker gave “\(name)” a name Chonk doesn’t recognize, so it was left alone."
        case .refused(_, let message): return message
        case .unreadable: return "Docker’s answer couldn’t be read."
        }
    }
}

/// Every request Chonk can send to Docker. Nothing here touches volumes or forces a removal.
public enum DockerRequest: Hashable, Sendable {
    case info
    case usage
    /// Tells which image a tag belongs to right now.
    case inspectImage(String)
    case pruneBuildCache
    /// A tag or an image ID.
    case removeImage(String)
    case removeContainer(id: String)

    /// The newest version that Docker 25 to 29 all accept. Later ones drop the lists `usage` returns.
    static let apiVersion = "v1.44"

    var method: String {
        switch self {
        case .info, .usage, .inspectImage: return "GET"
        case .pruneBuildCache: return "POST"
        case .removeImage, .removeContainer: return "DELETE"
        }
    }

    func path() throws -> String {
        let root = "/\(Self.apiVersion)"
        switch self {
        case .info: return "\(root)/info"
        case .usage: return "\(root)/system/df"
        case .pruneBuildCache: return "\(root)/build/prune?all=true"
        case .inspectImage(let reference): return "\(root)/images/\(try Self.checked(reference))/json"
        case .removeImage(let reference): return "\(root)/images/\(try Self.checked(reference))"
        case .removeContainer(let id):
            guard id.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw DockerError.invalidReference(id) }
            return "\(root)/containers/\(id)"
        }
    }

    /// Only plain names, so nothing in one can change the address or add an option to it.
    private static func checked(_ reference: String) throws -> String {
        guard reference.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._:\/@-]*/) != nil,
              !reference.contains(".."), !reference.contains("//") else {
            throw DockerError.invalidReference(reference)
        }
        return reference
    }
}

/// Talks to Docker Desktop through its own socket on this Mac. The `docker` command isn't used, because it
/// follows the user's contexts and `DOCKER_HOST`, which can point to a server elsewhere.
public struct DockerEngine: Sendable {
    public struct Reply: Sendable {
        let status: Int
        let body: String
    }

    public typealias Sender = @Sendable (DockerRequest) throws -> Reply

    private let sender: Sender

    public init(home: String = DockerDesktop.userHome) {
        let socket = "\(home)/.docker/run/docker.sock"
        self.init { try Self.curl($0, socket: socket) }
    }

    init(sender: @escaping Sender) { self.sender = sender }

    /// The body of a successful answer. Anything else is thrown as a `DockerError`.
    @discardableResult
    func send(_ request: DockerRequest) throws -> String {
        let reply = try sender(request)
        if (200..<300).contains(reply.status) { return reply.body }
        struct Failure: Decodable { let message: String? }
        let message = (try? JSONDecoder().decode(Failure.self, from: Data(reply.body.utf8)))?.message ?? ""
        if reply.status == 400 && message.contains("is too new") { throw DockerError.dockerTooOld }
        if reply.status == 400 && message.contains("is too old") { throw DockerError.chonkTooOld }
        throw DockerError.refused(
            status: reply.status, message: message.isEmpty ? "Docker answered with error \(reply.status)." : message
        )
    }

    private static func curl(_ request: DockerRequest, socket: String) throws -> Reply {
        let path = try request.path()
        // Docker may have to wake up before it can answer, and removing a lot takes a while.
        let limit = request.method == "GET" ? 60 : 600
        let output = ShellRunner.run(
            executable: "/usr/bin/curl",
            arguments: [
                "-q", "--silent", "--noproxy", "*", "--globoff", "--path-as-is",
                "--max-time", "\(limit)", "--unix-socket", socket,
                "--request", request.method, "--write-out", "\n%{http_code}", "http://localhost\(path)"
            ],
            timeoutSeconds: TimeInterval(limit + 5)
        )
        switch output.exitCode {
        case 0: break
        case 7: throw DockerError.notRunning
        case 28, 124: throw DockerError.timedOut
        default: throw DockerError.noAnswer
        }
        guard let lineEnd = output.stdout.lastIndex(of: "\n"),
              let status = Int(output.stdout[output.stdout.index(after: lineEnd)...]) else { throw DockerError.unreadable }
        return Reply(status: status, body: String(output.stdout[..<lineEnd]))
    }
}
