import Foundation

/// Docker container port mapping from Engine API `/containers/json`.
struct ContainerPort: Hashable, Codable, Sendable, Identifiable {
    let ip: String?
    let privatePort: Int
    let publicPort: Int?
    let type: String?

    enum CodingKeys: String, CodingKey {
        case ip = "IP"
        case privatePort = "PrivatePort"
        case publicPort = "PublicPort"
        case type = "Type"
    }

    var id: String {
        "\(ip ?? ""):\(publicPort ?? 0)->\(privatePort)/\(type ?? "tcp")"
    }

    var displayLabel: String {
        if let publicPort {
            return "\(publicPort):\(privatePort)"
        }
        return "\(privatePort)/\(type ?? "tcp")"
    }

    var localhostURL: URL? {
        guard let publicPort else { return nil }
        return URL(string: "http://localhost:\(publicPort)")
    }
}

struct ContainerMount: Hashable, Codable, Sendable {
    let type: String?
    let name: String?

    enum CodingKeys: String, CodingKey {
        case type = "Type"
        case name = "Name"
    }
}

/// Docker container summary from Engine API `GET /containers/json?all=true`.
struct ContainerInfo: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let names: [String]
    let image: String
    let imageID: String?
    let command: String?
    let created: TimeInterval?
    let state: String
    let status: String
    let ports: [ContainerPort]
    let labels: [String: String]?
    let mounts: [ContainerMount]?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case names = "Names"
        case image = "Image"
        case imageID = "ImageID"
        case command = "Command"
        case created = "Created"
        case state = "State"
        case status = "Status"
        case ports = "Ports"
        case labels = "Labels"
        case mounts = "Mounts"
    }

    init(
        id: String,
        names: [String],
        image: String,
        imageID: String?,
        command: String?,
        created: TimeInterval?,
        state: String,
        status: String,
        ports: [ContainerPort],
        labels: [String: String]?,
        mounts: [ContainerMount]? = nil
    ) {
        self.id = id
        self.names = names
        self.image = image
        self.imageID = imageID
        self.command = command
        self.created = created
        self.state = state
        self.status = status
        self.ports = ports
        self.labels = labels
        self.mounts = mounts
    }

    var displayName: String {
        let raw = names.first ?? String(id.prefix(12))
        return raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
    }

    var shortID: String {
        String(id.prefix(12))
    }

    var isRunning: Bool {
        state.localizedCaseInsensitiveCompare("running") == .orderedSame
    }

    var isPaused: Bool {
        state.localizedCaseInsensitiveCompare("paused") == .orderedSame
    }

    var composeProject: String? {
        labels?["com.docker.compose.project"]
    }

    var composeService: String? {
        labels?["com.docker.compose.service"]
    }

    var composeConfigFiles: String? {
        labels?["com.docker.compose.project.config_files"]
    }

    var publicPorts: [ContainerPort] {
        var seen = Set<Int>()
        return ports.filter { port in
            guard let pub = port.publicPort else { return false }
            return seen.insert(pub).inserted
        }
    }
}

/// Lightweight live resource metrics for a running container.
struct ContainerStats: Sendable, Hashable {
    let cpuPercent: Double
    let memoryUsageBytes: UInt64
    let memoryLimitBytes: UInt64

    var memoryFormatted: String {
        ByteCountFormatter.string(fromByteCount: Int64(memoryUsageBytes), countStyle: .memory)
    }

    var memoryPercent: Double {
        guard memoryLimitBytes > 0 else { return 0 }
        return (Double(memoryUsageBytes) / Double(memoryLimitBytes)) * 100.0
    }
}
