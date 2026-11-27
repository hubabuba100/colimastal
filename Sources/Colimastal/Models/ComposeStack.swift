import Foundation

enum StackHealth: Sendable {
    case allRunning
    case partial
    case stopped
}

/// Represents a Docker Compose project discovered via `docker compose ls --format json`
/// or inferred from container labels.
struct ComposeStack: Identifiable, Hashable, Codable, Sendable {
    let name: String
    let status: String
    let configFiles: String

    enum CodingKeys: String, CodingKey {
        case name = "Name"
        case status = "Status"
        case configFiles = "ConfigFiles"
    }

    var id: String { name }

    var isRunning: Bool {
        status.localizedCaseInsensitiveContains("running")
    }

    func health(matching containers: [ContainerInfo]) -> StackHealth {
        let stackContainers = containers.filter { $0.composeProject == name }
        if !stackContainers.isEmpty {
            let running = stackContainers.filter(\.isRunning).count
            if running == stackContainers.count { return .allRunning }
            if running > 0 { return .partial }
            return .stopped
        }

        // Fallback to parsing status like "running(2/3)" or "exited(2)"
        let lower = status.lowercased()
        if lower.contains("running") {
            if let open = lower.firstIndex(of: "("),
               let slash = lower[open...].firstIndex(of: "/"),
               let close = lower[slash...].firstIndex(of: ")") {
                let runningStr = lower[lower.index(after: open)..<slash]
                let totalStr = lower[lower.index(after: slash)..<close]
                if let r = Int(runningStr), let t = Int(totalStr), t > 0 {
                    if r >= t { return .allRunning }
                    if r > 0 { return .partial }
                    return .stopped
                }
            }
            return .allRunning
        }
        return .stopped
    }

    var primaryConfigFileURL: URL? {
        let firstPath = configFiles
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        guard let firstPath else { return nil }
        return URL(fileURLWithPath: firstPath)
    }
}
