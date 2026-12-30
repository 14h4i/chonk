import Foundation

/// Reads what Docker Desktop holds. Never changes anything.
public struct DockerScanner: Sendable {
    private let engine: DockerEngine

    public init(engine: DockerEngine = DockerEngine()) { self.engine = engine }

    public func scan() throws -> DockerUsage {
        // Asked first, because it is the request that says clearly when the versions don't match.
        let usage: Usage = try decode(engine.send(.usage))
        let info: Info = try decode(engine.send(.info))
        guard info.OperatingSystem == "Docker Desktop" else { throw DockerError.notDockerDesktop }
        let usesContainerd = (info.DriverStatus ?? []).joined().contains("io.containerd.snapshotter.v1")
        return Self.usage(from: usage, usesContainerd: usesContainerd)
    }

    /// The image a tag belongs to right now.
    func imageID(of tag: String) throws -> String {
        struct Image: Decodable { let Id: String }
        let image: Image = try decode(engine.send(.inspectImage(tag)))
        return image.Id
    }

    private func decode<Output: Decodable>(_ body: String) throws -> Output {
        do { return try JSONDecoder().decode(Output.self, from: Data(body.utf8)) } catch { throw DockerError.unreadable }
    }

    private static func usage(from raw: Usage, usesContainerd: Bool) -> DockerUsage {
        let containers = raw.Containers ?? []
        let images = raw.Images ?? []
        let cache = raw.BuildCache ?? []
        let usedReferences = Set(containers.flatMap { [$0.ImageID, $0.Image].compactMap(\.self) })

        let unused = images.compactMap { image -> DockerImage? in
            let tags = (image.RepoTags ?? []).filter { !$0.contains("<none>") }
            guard (image.Containers ?? 0) <= 0, usedReferences.isDisjoint(with: tags + [image.Id]) else { return nil }
            let shared = bytes(image.SharedSize)
            let origin: DockerImageOrigin = if usesContainerd {
                .unknown
            } else {
                (image.RepoDigests ?? []).contains { !$0.contains("<none>") } ? .registry : .builtHere
            }
            return DockerImage(
                id: image.Id, tags: tags, createdAt: date(image.Created),
                ownBytes: bytes(image.Size) - min(shared, bytes(image.Size)), sharedBytes: shared, origin: origin
            )
        }

        // Any other state, including one this version doesn't know, counts as in use.
        let stopped = containers.filter { ["created", "exited", "dead"].contains($0.State) }.map { container in
            DockerContainer(
                id: container.Id,
                name: container.Names?.first.map { String($0.drop { $0 == "/" }) } ?? DockerImage.shortID(container.Id),
                // Docker gives an ID here once the tag has moved to a newer image.
                imageName: container.Image.map { $0.hasPrefix("sha256:") ? DockerImage.shortID($0) : $0 } ?? "unknown image",
                createdAt: date(container.Created),
                sizeBytes: bytes(container.SizeRw)
            )
        }

        let volumes = (raw.Volumes ?? []).map { volume in
            let size = volume.UsageData?.Size ?? -1
            return DockerVolume(
                name: volume.Name,
                isAnonymous: volume.Labels?["com.docker.volume.anonymous"] != nil,
                sizeBytes: size < 0 ? nil : UInt64(size),
                isInUse: volume.UsageData?.RefCount != 0
            )
        }

        // Shared cache belongs to an image as well, and is already part of the layers.
        let ownCache = cache.filter { $0.Shared != true }
        return DockerUsage(
            unusedImages: unused.sorted { ($0.ownBytes, $1.title) > ($1.ownBytes, $0.title) },
            stoppedContainers: stopped.sorted { ($0.sizeBytes, $1.name) > ($1.sizeBytes, $0.name) },
            volumes: volumes.sorted { ($0.sizeBytes ?? 0, $1.title) > ($1.sizeBytes ?? 0, $0.title) },
            buildCacheBytes: ownCache.filter { $0.InUse != true }.reduce(0) { $0 + bytes($1.Size) },
            totalBytes: bytes(raw.LayersSize)
                + containers.reduce(0) { $0 + bytes($1.SizeRw) }
                + ownCache.reduce(0) { $0 + bytes($1.Size) },
            imageIDs: Set(images.map(\.Id)),
            containerIDs: Set(containers.map(\.Id))
        )
    }

    /// Docker leaves a size out, or sends -1, when it doesn't know it.
    private static func bytes(_ value: Int64?) -> UInt64 { UInt64(max(0, value ?? 0)) }
    /// Some build tools leave the time at zero.
    private static func date(_ seconds: Int64?) -> Date? {
        seconds.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
    }
}

// MARK: - Docker's own format, named as Docker names it

private struct Info: Decodable {
    let OperatingSystem: String?
    let DriverStatus: [[String]]?
}

private struct Usage: Decodable {
    struct Image: Decodable {
        let Id: String
        let RepoTags: [String]?
        let RepoDigests: [String]?
        let Created: Int64?
        let Size: Int64?
        let SharedSize: Int64?
        let Containers: Int64?
    }

    struct Container: Decodable {
        let Id: String
        let Names: [String]?
        let Image: String?
        let ImageID: String?
        let State: String
        let Created: Int64?
        let SizeRw: Int64?
    }

    struct Volume: Decodable {
        struct Usage: Decodable {
            let Size: Int64?
            let RefCount: Int64?
        }
        let Name: String
        let Labels: [String: String]?
        let UsageData: Usage?
    }

    struct Cache: Decodable {
        let Size: Int64?
        let InUse: Bool?
        let Shared: Bool?
    }

    let LayersSize: Int64?
    let Images: [Image]?
    let Containers: [Container]?
    let Volumes: [Volume]?
    let BuildCache: [Cache]?
}
