import Foundation

/// Manages Colima VM profiles via the `colima` CLI.
struct ColimaService: Sendable {
    private let runner = CLIRunner.shared

    func listProfiles() async throws -> [ColimaProfile] {
        let output = try await runner.run(binary: "colima", arguments: ["list", "--json"])
        return Self.parseProfiles(from: output)
    }

    func start(profile: String, onLogLine: (@Sendable (String) -> Void)? = nil) async throws {
        var args = ["start"]
        if profile != "default" {
            args.append(contentsOf: ["--profile", profile])
        }
        _ = try await runner.runDetachedGroup(binary: "colima", arguments: args, onOutputLine: onLogLine)
    }

    func stop(profile: String, onLogLine: (@Sendable (String) -> Void)? = nil) async throws {
        var args = ["stop"]
        if profile != "default" {
            args.append(contentsOf: ["--profile", profile])
        }
        _ = try await runner.runDetachedGroup(binary: "colima", arguments: args, onOutputLine: onLogLine)
    }

    func restart(profile: String, onLogLine: (@Sendable (String) -> Void)? = nil) async throws {
        var args = ["restart"]
        if profile != "default" {
            args.append(contentsOf: ["--profile", profile])
        }
        _ = try await runner.runDetachedGroup(binary: "colima", arguments: args, onOutputLine: onLogLine)
    }

    /// Resolves the best available Docker Unix socket path for a given profile.
    static func resolveDockerSocketPath(for profileName: String = "default") -> String {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.colima/\(profileName)/docker.sock",
            "\(home)/.colima/default/docker.sock",
            "/var/run/docker.sock"
        ]
        for path in candidates where fm.fileExists(atPath: path) {
            return path
        }
        return candidates[0]
    }

    /// Parses both NDJSON (one object per line, Colima default) and JSON array formats.
    static func parseProfiles(from output: String) -> [ColimaProfile] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let decoder = JSONDecoder()
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let array = try? decoder.decode([ColimaProfile].self, from: data) {
            return array
        }

        var profiles: [ColimaProfile] = []
        for line in trimmed.split(whereSeparator: \.isNewline) {
            let lineStr = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lineStr.isEmpty, let data = lineStr.data(using: .utf8) else { continue }
            if let profile = try? decoder.decode(ColimaProfile.self, from: data) {
                profiles.append(profile)
            }
        }
        return profiles
    }
}
