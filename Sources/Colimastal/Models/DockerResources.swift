import Foundation

/// Docker image summary from Engine API `GET /images/json`.
struct DockerImageInfo: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let repoTags: [String]?
    let size: Int64
    let created: TimeInterval

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case repoTags = "RepoTags"
        case size = "Size"
        case created = "Created"
    }

    var primaryTag: String {
        if let tag = repoTags?.first(where: { $0 != "<none>:<none>" }) {
            return tag
        }
        return "<none>"
    }

    var shortID: String {
        id.replacingOccurrences(of: "sha256:", with: "").prefix(12).description
    }

    var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

/// Docker volume summary from Engine API `GET /volumes`.
struct DockerVolumeInfo: Identifiable, Hashable, Codable, Sendable {
    let name: String
    let driver: String
    let mountpoint: String?

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case driver = "Driver"
        case mountpoint = "Mountpoint"
    }

    var id: String { name }
}

struct DockerVolumesResponse: Codable, Sendable {
    let volumes: [DockerVolumeInfo]?

    enum CodingKeys: String, CodingKey {
        case volumes = "Volumes"
    }
}
