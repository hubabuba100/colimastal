import Foundation

/// Represents a Colima VM profile returned by `colima list --json`.
struct ColimaProfile: Identifiable, Hashable, Codable, Sendable {
    let name: String
    let status: String
    let arch: String?
    let cpus: Int?
    let memory: Int64?
    let disk: Int64?
    let runtime: String?
    let address: String?

    var id: String { name }

    var isRunning: Bool {
        status.localizedCaseInsensitiveCompare("Running") == .orderedSame
    }

    var memoryFormatted: String {
        guard let memory, memory > 0 else { return "—" }
        let gb = Double(memory) / 1_073_741_824.0
        return String(format: "%.0f GB", gb)
    }

    var diskFormatted: String {
        guard let disk, disk > 0 else { return "—" }
        let gb = Double(disk) / 1_073_741_824.0
        return String(format: "%.0f GB", gb)
    }

    var summaryText: String {
        var parts: [String] = []
        if let cpus { parts.append("\(cpus) CPU") }
        if memory != nil { parts.append(memoryFormatted) }
        if let runtime, !runtime.isEmpty { parts.append(runtime) }
        return parts.joined(separator: " · ")
    }

    /// Default Docker socket path for this Colima profile.
    var dockerSocketPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.colima/\(name)/docker.sock"
    }
}
