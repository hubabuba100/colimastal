import Foundation

enum ContainerFileError: LocalizedError, Sendable {
    case commandFailed(String)
    case invalidPath(String)
    case containerNotRunning

    var errorDescription: String? {
        switch self {
        case .commandFailed(let msg):
            return msg.trimmingCharacters(in: .whitespacesAndNewlines)
        case .invalidPath(let path):
            return "Invalid container path: \(path)"
        case .containerNotRunning:
            return "Container must be running to browse or modify directories."
        }
    }
}

/// Manages file browsing, import/export, creation, deletion, and editing inside Docker containers.
struct ContainerFileService: Sendable {
    static func normalizePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "/" }
        var components: [String] = []
        for part in trimmed.split(separator: "/") {
            if part == "." || part.isEmpty { continue }
            if part == ".." {
                if !components.isEmpty { components.removeLast() }
            } else {
                components.append(String(part))
            }
        }
        return "/" + components.joined(separator: "/")
    }

    static func joinPath(_ dir: String, name: String) -> String {
        let base = normalizePath(dir)
        let cleanName = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanName.isEmpty else { return base }
        return base == "/" ? "/\(cleanName)" : "\(base)/\(cleanName)"
    }

    static func parentDirectory(of path: String) -> String {
        let norm = normalizePath(path)
        guard norm != "/" else { return "/" }
        let parent = (norm as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    func listDirectory(containerID: String, path: String, socketPath: String) async throws -> [ContainerFileItem] {
        let normalized = Self.normalizePath(path)
        let target = normalized == "/" ? "/" : normalized + "/"
        let client = DockerSocketClient(socketPath: socketPath)

        // Use LC_ALL=C for consistent month/date formatting across locales
        let result = try await client.execCommand(
            containerID: containerID,
            command: ["sh", "-c", "LC_ALL=C ls -la \"$1\"", "sh", target]
        )

        if result.exitCode != 0 {
            let msg = result.stderr.isEmpty ? result.stdout : result.stderr
            throw ContainerFileError.commandFailed(
                msg.isEmpty ? "Failed to list directory \(normalized) (exit code \(result.exitCode))." : msg
            )
        }

        return Self.parseLSOutput(result.stdout, directoryPath: normalized)
    }

    func createDirectory(containerID: String, path: String, socketPath: String) async throws {
        let normalized = Self.normalizePath(path)
        let client = DockerSocketClient(socketPath: socketPath)
        let result = try await client.execCommand(
            containerID: containerID,
            command: ["mkdir", "-p", normalized]
        )
        if result.exitCode != 0 {
            let msg = result.stderr.isEmpty ? result.stdout : result.stderr
            throw ContainerFileError.commandFailed(
                msg.isEmpty ? "Failed to create folder \(normalized)." : msg
            )
        }
    }

    func createEmptyFile(containerID: String, path: String, socketPath: String) async throws {
        let normalized = Self.normalizePath(path)
        let parent = Self.parentDirectory(of: normalized)
        let name = (normalized as NSString).lastPathComponent
        guard !name.isEmpty, name != "/" else {
            throw ContainerFileError.invalidPath(path)
        }
        let tarData = try TarCodec.archiveSingleFile(name: name, data: Data(), mode: 0o644)
        let client = DockerSocketClient(socketPath: socketPath)
        try await client.putContainerArchive(id: containerID, destinationDir: parent, tarData: tarData)
    }

    func deleteItem(containerID: String, path: String, socketPath: String) async throws {
        let normalized = Self.normalizePath(path)
        guard normalized != "/" else {
            throw ContainerFileError.invalidPath("Cannot delete root directory '/'.")
        }
        let client = DockerSocketClient(socketPath: socketPath)
        let result = try await client.execCommand(
            containerID: containerID,
            command: ["rm", "-rf", normalized]
        )
        if result.exitCode != 0 {
            let msg = result.stderr.isEmpty ? result.stdout : result.stderr
            throw ContainerFileError.commandFailed(
                msg.isEmpty ? "Failed to delete \(normalized)." : msg
            )
        }
    }

    func renameItem(containerID: String, from oldPath: String, to newPath: String, socketPath: String) async throws {
        let normOld = Self.normalizePath(oldPath)
        let normNew = Self.normalizePath(newPath)
        guard normOld != "/", normNew != "/" else {
            throw ContainerFileError.invalidPath("Cannot rename root directory '/'.")
        }
        let client = DockerSocketClient(socketPath: socketPath)
        let result = try await client.execCommand(
            containerID: containerID,
            command: ["mv", normOld, normNew]
        )
        if result.exitCode != 0 {
            let msg = result.stderr.isEmpty ? result.stdout : result.stderr
            throw ContainerFileError.commandFailed(
                msg.isEmpty ? "Failed to rename \(normOld)." : msg
            )
        }
    }

    func downloadFile(containerID: String, path: String, socketPath: String) async throws -> TarFileEntry {
        let normalized = Self.normalizePath(path)
        let client = DockerSocketClient(socketPath: socketPath)
        let tarData = try await client.getContainerArchive(id: containerID, path: normalized)
        return try TarCodec.extractSingleFile(from: tarData)
    }

    func uploadFile(
        containerID: String,
        destinationDir: String,
        fileName: String,
        data: Data,
        mode: Int = 0o644,
        uid: Int = 0,
        gid: Int = 0,
        socketPath: String
    ) async throws {
        let normalizedDir = Self.normalizePath(destinationDir)
        let tarData = try TarCodec.archiveSingleFile(
            name: fileName,
            data: data,
            mode: mode,
            uid: uid,
            gid: gid
        )
        let client = DockerSocketClient(socketPath: socketPath)
        try await client.putContainerArchive(id: containerID, destinationDir: normalizedDir, tarData: tarData)
    }

    func exportItemToLocal(
        containerID: String,
        item: ContainerFileItem,
        localURL: URL,
        socketPath: String
    ) async throws {
        let client = DockerSocketClient(socketPath: socketPath)
        let tarData = try await client.getContainerArchive(id: containerID, path: item.path)
        if item.isDirectory {
            try tarData.write(to: localURL, options: .atomic)
        } else {
            let entry = try TarCodec.extractSingleFile(from: tarData)
            try entry.data.write(to: localURL, options: .atomic)
        }
    }

    func importLocalURLs(
        containerID: String,
        localURLs: [URL],
        destinationDir: String,
        socketPath: String
    ) async throws {
        let normalizedDir = Self.normalizePath(destinationDir)
        let client = DockerSocketClient(socketPath: socketPath)
        let fm = FileManager.default

        for url in localURLs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                let tarData = try createDirectoryTar(at: url)
                try await client.putContainerArchive(id: containerID, destinationDir: normalizedDir, tarData: tarData)
            } else {
                let fileData = try Data(contentsOf: url)
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
                let tarData = try TarCodec.archiveSingleFile(
                    name: url.lastPathComponent,
                    data: fileData,
                    mode: perms
                )
                try await client.putContainerArchive(id: containerID, destinationDir: normalizedDir, tarData: tarData)
            }
        }
    }

    private func createDirectoryTar(at directoryURL: URL) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = [
            "-cf", "-",
            "-C", directoryURL.deletingLastPathComponent().path,
            directoryURL.lastPathComponent
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let msg = String(data: errData, encoding: .utf8) ?? "tar failed"
            throw ContainerFileError.commandFailed(msg)
        }
        return outData
    }

    // MARK: - ls -la Parser

    /// Parses GNU, BusyBox, and BSD `ls -la` output into sorted `ContainerFileItem` entries.
    static func parseLSOutput(_ output: String, directoryPath: String) -> [ContainerFileItem] {
        var items: [ContainerFileItem] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("total ") {
                continue
            }

            guard let parsed = parseLSLine(line, directoryPath: directoryPath) else {
                continue
            }
            if parsed.name == "." || parsed.name == ".." {
                continue
            }
            items.append(parsed)
        }

        return items.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func parseLSLine(_ line: String, directoryPath: String) -> ContainerFileItem? {
        // Tokenize whitespace runs while preserving indices in the original string
        var tokens: [(text: String, range: Range<String.Index>)] = []
        var idx = line.startIndex
        while idx < line.endIndex {
            while idx < line.endIndex && line[idx].isWhitespace {
                idx = line.index(after: idx)
            }
            guard idx < line.endIndex else { break }
            let start = idx
            while idx < line.endIndex && !line[idx].isWhitespace {
                idx = line.index(after: idx)
            }
            tokens.append((String(line[start..<idx]), start..<idx))
        }

        // Minimum: perms, links, owner, group, size, date(2 or 3), name
        guard tokens.count >= 8 else { return nil }

        let perms = tokens[0].text
        guard let firstChar = perms.first,
              ["-", "d", "l", "c", "b", "p", "s"].contains(String(firstChar)) else {
            return nil
        }

        // Character/block devices have "major, minor" as 2 tokens instead of 1 size token
        let isDevice = (firstChar == "c" || firstChar == "b") && tokens[4].text.hasSuffix(",")
        let sizeIndex = isDevice ? 5 : 4
        let dateStartIndex = sizeIndex + 1
        guard tokens.count > dateStartIndex + 2 else { return nil }

        let size: Int64 = isDevice ? 0 : (Int64(tokens[sizeIndex].text) ?? 0)

        // Detect ISO date ("2026-11-30 14:22") vs traditional ("Nov 30 14:22" or "Nov 30  2025")
        let dateToken0 = tokens[dateStartIndex].text
        let dateTokenCount: Int
        if dateToken0.contains("-") && dateToken0.count == 10 {
            // ISO: YYYY-MM-DD HH:MM(:SS)? (or with timezone)
            dateTokenCount = 2
        } else {
            // Traditional: Mon DD HH:MM/YYYY
            dateTokenCount = 3
        }

        let nameTokenIndex = dateStartIndex + dateTokenCount
        guard tokens.count > nameTokenIndex else { return nil }

        let modifiedText = tokens[dateStartIndex..<nameTokenIndex]
            .map(\.text)
            .joined(separator: " ")

        let rawName = String(line[tokens[nameTokenIndex].range.lowerBound...])
            .trimmingCharacters(in: .newlines)

        var name = rawName
        var symlinkTarget: String?
        if firstChar == "l", let arrowRange = rawName.range(of: " -> ") {
            name = String(rawName[..<arrowRange.lowerBound])
            symlinkTarget = String(rawName[arrowRange.upperBound...])
        }

        let kind: ContainerFileItem.Kind
        switch firstChar {
        case "d": kind = .directory
        case "-": kind = .file
        case "l": kind = .symlink
        default: kind = .other
        }

        let fullPath = joinPath(directoryPath, name: name)
        return ContainerFileItem(
            id: fullPath,
            name: name,
            path: fullPath,
            kind: kind,
            permissions: perms,
            size: size,
            modifiedText: modifiedText,
            symlinkTarget: symlinkTarget
        )
    }
}
