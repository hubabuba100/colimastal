import Darwin
import Foundation

enum CLIError: LocalizedError, Sendable {
    case binaryNotFound(String)
    case executionFailed(command: String, exitCode: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .binaryNotFound(let name):
            return "Could not find '\(name)' in /opt/homebrew/bin, /usr/local/bin, or PATH."
        case .executionFailed(let command, let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Command '\(command)' failed with exit code \(exitCode)."
            }
            return "\(trimmed) (exit code \(exitCode))"
        }
    }
}

/// Executes external CLI tools (`colima`, `docker`) asynchronously with Homebrew-aware PATH resolution.
actor CLIRunner {
    static let shared = CLIRunner()

    private let searchPaths = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin"
    ]

    func resolveBinary(_ name: String) -> String? {
        let fm = FileManager.default
        for dir in searchPaths {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    func run(
        binary: String,
        arguments: [String],
        environment: [String: String]? = nil,
        workingDirectory: URL? = nil
    ) async throws -> String {
        guard let executablePath = resolveBinary(binary) else {
            throw CLIError.binaryNotFound(binary)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments
            if let workingDirectory {
                process.currentDirectoryURL = workingDirectory
            }

            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? "/usr/bin:/bin"
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
            if let environment {
                for (k, v) in environment {
                    env[k] = v
                }
            }
            process.environment = env

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            process.terminationHandler = { proc in
                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderr = String(data: stderrData, encoding: .utf8) ?? ""

                if proc.terminationStatus == 0 {
                    continuation.resume(returning: stdout)
                } else {
                    let cmd = ([binary] + arguments).joined(separator: " ")
                    continuation.resume(throwing: CLIError.executionFailed(
                        command: cmd,
                        exitCode: proc.terminationStatus,
                        stderr: stderr.isEmpty ? stdout : stderr
                    ))
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Launches a CLI command in its own process group (`POSIX_SPAWN_SETPGROUP`) with `/dev/null` stdin
    /// so background daemons it spawns (like Colima's `limactl` / `ssh` forwarder) survive app exit.
    func runDetachedGroup(
        binary: String,
        arguments: [String],
        onOutputLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard let executablePath = resolveBinary(binary) else {
            throw CLIError.binaryNotFound(binary)
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()

                var fileActions: posix_spawn_file_actions_t?
                posix_spawn_file_actions_init(&fileActions)
                posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
                posix_spawn_file_actions_adddup2(&fileActions, stdoutPipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
                posix_spawn_file_actions_adddup2(&fileActions, stderrPipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
                posix_spawn_file_actions_addclose(&fileActions, stdoutPipe.fileHandleForReading.fileDescriptor)
                posix_spawn_file_actions_addclose(&fileActions, stderrPipe.fileHandleForReading.fileDescriptor)

                var attr: posix_spawnattr_t?
                posix_spawnattr_init(&attr)
                posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
                posix_spawnattr_setpgroup(&attr, 0)

                var env = ProcessInfo.processInfo.environment
                let existingPath = env["PATH"] ?? "/usr/bin:/bin"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"

                let argvStrings = [executablePath] + arguments
                let cArgv = argvStrings.map { strdup($0) } + [nil]
                let envStrings = env.map { "\($0.key)=\($0.value)" }
                let cEnv = envStrings.map { strdup($0) } + [nil]

                defer {
                    posix_spawn_file_actions_destroy(&fileActions)
                    posix_spawnattr_destroy(&attr)
                    cArgv.forEach { if let p = $0 { free(p) } }
                    cEnv.forEach { if let p = $0 { free(p) } }
                }

                var pid: pid_t = 0
                let spawnResult = posix_spawn(&pid, executablePath, &fileActions, &attr, cArgv, cEnv)

                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()

                if spawnResult != 0 {
                    let msg = String(cString: strerror(spawnResult))
                    let cmd = ([binary] + arguments).joined(separator: " ")
                    continuation.resume(throwing: CLIError.executionFailed(
                        command: cmd,
                        exitCode: spawnResult,
                        stderr: msg
                    ))
                    return
                }

                let group = DispatchGroup()
                let stdoutAccumulator = StreamAccumulator(onLine: onOutputLine)
                let stderrAccumulator = StreamAccumulator(onLine: onOutputLine)

                let stdoutFD = stdoutPipe.fileHandleForReading.fileDescriptor
                let stderrFD = stderrPipe.fileHandleForReading.fileDescriptor

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    Self.drainFD(stdoutFD, into: stdoutAccumulator)
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    Self.drainFD(stderrFD, into: stderrAccumulator)
                    group.leave()
                }

                var status: Int32 = 0
                waitpid(pid, &status, 0)
                // Background daemons (e.g. limactl/ssh) may inherit stdout/stderr fds and keep
                // them open after `colima` exits; wait briefly for buffered output, then close.
                _ = group.wait(timeout: .now() + 0.15)
                try? stdoutPipe.fileHandleForReading.close()
                try? stderrPipe.fileHandleForReading.close()
                stdoutAccumulator.flush()
                stderrAccumulator.flush()

                let exitCode: Int32
                if (status & 0x7f) == 0 {
                    exitCode = (status >> 8) & 0xff
                } else {
                    exitCode = 1
                }

                let stdout = stdoutAccumulator.fullText
                let stderr = stderrAccumulator.fullText

                if exitCode == 0 {
                    continuation.resume(returning: stdout)
                } else {
                    let cmd = ([binary] + arguments).joined(separator: " ")
                    continuation.resume(throwing: CLIError.executionFailed(
                        command: cmd,
                        exitCode: exitCode,
                        stderr: stderr.isEmpty ? stdout : stderr
                    ))
                }
            }
        }
    }

    private static func drainFD(_ fd: Int32, into accumulator: StreamAccumulator) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let bytesRead = Darwin.read(fd, &buffer, buffer.count)
            if bytesRead > 0 {
                accumulator.append(Data(buffer[0..<bytesRead]))
            } else if bytesRead == -1 && errno == EINTR {
                continue
            } else {
                accumulator.flush()
                break
            }
        }
    }
}

private final class StreamAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var collected = Data()
    private var lineBuffer = ""
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)?) {
        self.onLine = onLine
    }

    func append(_ data: Data) {
        lock.lock()
        collected.append(data)
        if let onLine {
            let text = String(decoding: data, as: UTF8.self)
            lineBuffer.append(text)
            while let idx = lineBuffer.firstIndex(where: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
                let line = String(lineBuffer[..<idx]).trimmingCharacters(in: .whitespaces)
                lineBuffer = String(lineBuffer[lineBuffer.index(after: idx)...])
                if !line.isEmpty {
                    onLine(line)
                }
            }
        }
        lock.unlock()
    }

    func flush() {
        lock.lock()
        if let onLine {
            let rem = lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            lineBuffer.removeAll()
            if !rem.isEmpty {
                onLine(rem)
            }
        }
        lock.unlock()
    }

    var fullText: String {
        lock.lock()
        defer { lock.unlock() }
        return String(data: collected, encoding: .utf8) ?? ""
    }
}
