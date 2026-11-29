import Foundation

/// Manages Docker Compose stacks via `docker compose` CLI.
struct ComposeService: Sendable {
    private let runner = CLIRunner.shared

    func listStacks() async throws -> [ComposeStack] {
        let output = try await runner.run(
            binary: "docker",
            arguments: ["compose", "ls", "--all", "--format", "json"]
        )
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return []
        }
        return try JSONDecoder().decode([ComposeStack].self, from: data)
    }

    func up(configFile: URL, onOutputLine: (@Sendable (String) -> Void)? = nil) async throws {
        _ = try await runner.runDetachedGroup(
            binary: "docker",
            arguments: [
                "compose",
                "-f", configFile.path,
                "--project-directory", configFile.deletingLastPathComponent().path,
                "up", "-d"
            ],
            onOutputLine: onOutputLine
        )
    }

    func up(stack: ComposeStack) async throws {
        var args = ["compose"]
        if let file = stack.primaryConfigFileURL {
            args.append(contentsOf: ["-f", file.path])
        } else {
            args.append(contentsOf: ["-p", stack.name])
        }
        args.append(contentsOf: ["up", "-d"])
        _ = try await runner.run(binary: "docker", arguments: args)
    }

    func start(stack: ComposeStack) async throws {
        var args = stackTargetArgs(for: stack)
        args.append("start")
        _ = try await runner.run(binary: "docker", arguments: args)
    }

    func stop(stack: ComposeStack) async throws {
        var args = stackTargetArgs(for: stack)
        args.append("stop")
        _ = try await runner.run(binary: "docker", arguments: args)
    }

    func down(stack: ComposeStack) async throws {
        var args = stackTargetArgs(for: stack)
        args.append("down")
        _ = try await runner.run(binary: "docker", arguments: args)
    }

    func restart(stack: ComposeStack) async throws {
        var args = stackTargetArgs(for: stack)
        args.append("restart")
        _ = try await runner.run(binary: "docker", arguments: args)
    }

    private func stackTargetArgs(for stack: ComposeStack) -> [String] {
        var args = ["compose"]
        if let file = stack.primaryConfigFileURL {
            args.append(contentsOf: ["-f", file.path])
        } else {
            args.append(contentsOf: ["-p", stack.name])
        }
        return args
    }
}
