import Foundation
import Network

enum DockerSocketError: LocalizedError, Sendable {
    case socketNotFound(String)
    case connectionFailed(String)
    case invalidResponse
    case httpError(statusCode: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .socketNotFound(let path):
            return "Docker socket not found at \(path). Is Colima running?"
        case .connectionFailed(let reason):
            return "Docker socket connection failed: \(reason)"
        case .invalidResponse:
            return "Received an invalid HTTP response from Docker Engine."
        case .httpError(let statusCode, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Docker API error (HTTP \(statusCode))" : trimmed
        }
    }
}

/// Decodes HTTP/1.1 `Transfer-Encoding: chunked` byte streams incrementally.
struct HTTPChunkedDecoder: Sendable {
    private var buffer = Data()
    private(set) var isFinished = false

    mutating func append(_ data: Data) -> Data {
        guard !isFinished else { return Data() }
        buffer.append(data)
        var output = Data()

        while true {
            guard let crlfRange = buffer.range(of: Data("\r\n".utf8)) else {
                break
            }
            let sizeLineData = buffer.subdata(in: buffer.startIndex..<crlfRange.lowerBound)
            guard let sizeLine = String(data: sizeLineData, encoding: .ascii)?
                .split(separator: ";").first?
                .trimmingCharacters(in: .whitespaces),
                  let chunkSize = Int(sizeLine, radix: 16) else {
                break
            }

            let payloadStart = crlfRange.upperBound
            if chunkSize == 0 {
                // Terminal chunk: 0\r\n\r\n
                if buffer.count >= payloadStart + 2 {
                    isFinished = true
                    buffer.removeAll()
                }
                break
            }

            let payloadEnd = payloadStart + chunkSize
            let frameEnd = payloadEnd + 2 // trailing \r\n
            guard buffer.count >= frameEnd else {
                break
            }

            output.append(buffer.subdata(in: payloadStart..<payloadEnd))
            buffer.removeSubrange(buffer.startIndex..<frameEnd)
        }

        return output
    }
}

/// Demultiplexes Docker's 8-byte framed log stream (stdout/stderr) or raw TTY stream into `LogLine`s.
struct DockerLogDemuxer: Sendable {
    private var frameBuffer = Data()
    private var textBuffers: [LogLine.Stream: String] = [:]
    private var mode: Mode = .undetermined

    enum Mode: Sendable {
        case undetermined
        case multiplexed
        case rawTTY
    }

    mutating func append(_ data: Data) -> [LogLine] {
        guard !data.isEmpty else { return [] }

        if mode == .undetermined {
            if data.count >= 8,
               (data[data.startIndex] == 1 || data[data.startIndex] == 2),
               data[data.startIndex + 1] == 0,
               data[data.startIndex + 2] == 0,
               data[data.startIndex + 3] == 0 {
                mode = .multiplexed
            } else {
                mode = .rawTTY
            }
        }

        switch mode {
        case .rawTTY:
            return appendText(data, to: .stdout)
        case .multiplexed, .undetermined:
            frameBuffer.append(data)
            var lines: [LogLine] = []

            while frameBuffer.count >= 8 {
                let headerStart = frameBuffer.startIndex
                let streamByte = frameBuffer[headerStart]
                let size = (Int(frameBuffer[headerStart + 4]) << 24)
                    | (Int(frameBuffer[headerStart + 5]) << 16)
                    | (Int(frameBuffer[headerStart + 6]) << 8)
                    | Int(frameBuffer[headerStart + 7])

                let totalFrameLength = 8 + size
                guard frameBuffer.count >= totalFrameLength else { break }

                let payload = frameBuffer.subdata(in: (headerStart + 8)..<(headerStart + totalFrameLength))
                frameBuffer.removeSubrange(headerStart..<(headerStart + totalFrameLength))

                let stream: LogLine.Stream = (streamByte == 2) ? .stderr : .stdout
                lines.append(contentsOf: appendText(payload, to: stream))
            }

            return lines
        }
    }

    mutating func flush() -> [LogLine] {
        var remaining: [LogLine] = []
        for (stream, text) in textBuffers where !text.isEmpty {
            remaining.append(LogLine.parse(rawLine: text, stream: stream))
        }
        textBuffers.removeAll()
        return remaining
    }

    private mutating func appendText(_ data: Data, to stream: LogLine.Stream) -> [LogLine] {
        let chunk = String(decoding: data, as: UTF8.self)
        var current = (textBuffers[stream] ?? "") + chunk
        var lines: [LogLine] = []

        while let newlineIdx = current.firstIndex(where: { $0 == "\n" || $0 == "\r\n" }) {
            let line = String(current[..<newlineIdx])
            lines.append(LogLine.parse(rawLine: line, stream: stream))
            current = String(current[current.index(after: newlineIdx)...])
        }

        textBuffers[stream] = current
        return lines
    }
}

/// Lightweight HTTP/1.1 client over the Docker Unix domain socket using `Network.framework`.
final class DockerSocketClient: Sendable {
    let socketPath: String

    init(socketPath: String) {
        self.socketPath = socketPath
    }

    // MARK: - Containers

    func listContainers(all: Bool = true) async throws -> [ContainerInfo] {
        let data = try await request(method: "GET", path: "/containers/json?all=\(all ? "true" : "false")")
        return try JSONDecoder().decode([ContainerInfo].self, from: data)
    }

    func startContainer(id: String) async throws {
        _ = try await request(method: "POST", path: "/containers/\(id)/start")
    }

    func stopContainer(id: String) async throws {
        _ = try await request(method: "POST", path: "/containers/\(id)/stop?t=5")
    }

    func restartContainer(id: String) async throws {
        _ = try await request(method: "POST", path: "/containers/\(id)/restart?t=5")
    }

    func removeContainer(id: String, force: Bool = true) async throws {
        _ = try await request(method: "DELETE", path: "/containers/\(id)?force=\(force ? "true" : "false")")
    }

    func fetchStats(containerID: String) async throws -> ContainerStats {
        let data = try await request(method: "GET", path: "/containers/\(containerID)/stats?stream=false")
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]

        let memStats = json["memory_stats"] as? [String: Any] ?? [:]
        let memUsage = (memStats["usage"] as? NSNumber)?.uint64Value ?? 0
        let memLimit = (memStats["limit"] as? NSNumber)?.uint64Value ?? 0

        let cpuStats = json["cpu_stats"] as? [String: Any] ?? [:]
        let preCpuStats = json["precpu_stats"] as? [String: Any] ?? [:]
        let cpuUsage = (cpuStats["cpu_usage"] as? [String: Any])?["total_usage"] as? NSNumber
        let preCpuUsage = (preCpuStats["cpu_usage"] as? [String: Any])?["total_usage"] as? NSNumber
        let sysCpu = cpuStats["system_cpu_usage"] as? NSNumber
        let preSysCpu = preCpuStats["system_cpu_usage"] as? NSNumber
        let onlineCPUs = (cpuStats["online_cpus"] as? NSNumber)?.doubleValue ?? 1.0

        var cpuPercent = 0.0
        if let cpu = cpuUsage?.doubleValue,
           let preCpu = preCpuUsage?.doubleValue,
           let sys = sysCpu?.doubleValue,
           let preSys = preSysCpu?.doubleValue {
            let cpuDelta = cpu - preCpu
            let sysDelta = sys - preSys
            if sysDelta > 0, cpuDelta > 0 {
                cpuPercent = (cpuDelta / sysDelta) * onlineCPUs * 100.0
            }
        }

        return ContainerStats(
            cpuPercent: cpuPercent,
            memoryUsageBytes: memUsage,
            memoryLimitBytes: memLimit
        )
    }

    // MARK: - Images & Volumes

    func listImages() async throws -> [DockerImageInfo] {
        let data = try await request(method: "GET", path: "/images/json")
        return try JSONDecoder().decode([DockerImageInfo].self, from: data)
    }

    func removeImage(id: String, force: Bool = false) async throws {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        _ = try await request(method: "DELETE", path: "/images/\(encoded)?force=\(force ? "true" : "false")")
    }

    func pruneImages() async throws {
        _ = try await request(method: "POST", path: "/images/prune")
    }

    func listVolumes() async throws -> [DockerVolumeInfo] {
        let data = try await request(method: "GET", path: "/volumes")
        let response = try JSONDecoder().decode(DockerVolumesResponse.self, from: data)
        return response.volumes ?? []
    }

    func removeVolume(name: String, force: Bool = false) async throws {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        _ = try await request(method: "DELETE", path: "/volumes/\(encoded)?force=\(force ? "true" : "false")")
    }

    func pruneVolumes() async throws {
        _ = try await request(method: "POST", path: "/volumes/prune")
    }

    // MARK: - Streaming Logs

    func streamLogs(
        containerID: String,
        tail: Int? = 300,
        since: Int? = nil,
        timestamps: Bool = true
    ) -> AsyncThrowingStream<[LogLine], Error> {
        var queryItems = [
            "follow=true",
            "stdout=true",
            "stderr=true",
            "timestamps=\(timestamps ? "true" : "false")"
        ]
        if let since {
            queryItems.append("since=\(since)")
        } else if let tail {
            queryItems.append("tail=\(tail)")
        }
        let path = "/containers/\(containerID)/logs?\(queryItems.joined(separator: "&"))"
        let socketPath = self.socketPath

        return AsyncThrowingStream { continuation in
            guard FileManager.default.fileExists(atPath: socketPath) else {
                continuation.finish(throwing: DockerSocketError.socketNotFound(socketPath))
                return
            }

            let connection = NWConnection(to: .unix(path: socketPath), using: .tcp)
            let queue = DispatchQueue(label: "com.colimastal.logs.\(containerID.prefix(8))")

            continuation.onTermination = { _ in
                connection.cancel()
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let req = "GET \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(req.utf8), completion: .contentProcessed { sendError in
                        if let sendError {
                            continuation.finish(throwing: sendError)
                            connection.cancel()
                            return
                        }
                        Self.readLogLoop(connection: connection, queue: queue, continuation: continuation)
                    })
                case .failed(let error):
                    continuation.finish(throwing: DockerSocketError.connectionFailed(error.localizedDescription))
                case .cancelled:
                    continuation.finish()
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private static func readLogLoop(
        connection: NWConnection,
        queue: DispatchQueue,
        continuation: AsyncThrowingStream<[LogLine], Error>.Continuation
    ) {
        let state = HTTPStreamState()
        let receiveNext: @Sendable () -> Void = {
            @Sendable func step() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let error {
                        state.flushPending(to: continuation)
                        continuation.finish(throwing: error)
                        connection.cancel()
                        return
                    }

                    if let data, !data.isEmpty {
                        let payloadToDemux = state.extractBody(data)
                        if !payloadToDemux.isEmpty {
                            let batch = state.demuxer.append(payloadToDemux)
                            if !batch.isEmpty {
                                state.enqueue(batch, queue: queue, continuation: continuation)
                            }
                        }
                    }

                    if isComplete || state.isChunkedFinished {
                        let flushed = state.demuxer.flush()
                        if !flushed.isEmpty {
                            state.pendingBatch.append(contentsOf: flushed)
                        }
                        state.flushPending(to: continuation)
                        continuation.finish()
                        connection.cancel()
                    } else {
                        step()
                    }
                }
            }
            step()
        }
        receiveNext()
    }

    // MARK: - Docker Events Stream

    func streamEvents() -> AsyncThrowingStream<String, Error> {
        let socketPath = self.socketPath
        return AsyncThrowingStream { continuation in
            guard FileManager.default.fileExists(atPath: socketPath) else {
                continuation.finish(throwing: DockerSocketError.socketNotFound(socketPath))
                return
            }

            let connection = NWConnection(to: .unix(path: socketPath), using: .tcp)
            let queue = DispatchQueue(label: "com.colimastal.events")

            continuation.onTermination = { _ in
                connection.cancel()
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let req = "GET /events HTTP/1.1\r\nHost: localhost\r\n\r\n"
                    connection.send(content: Data(req.utf8), completion: .contentProcessed { sendError in
                        if let sendError {
                            continuation.finish(throwing: sendError)
                            connection.cancel()
                            return
                        }
                        Self.readEventsLoop(connection: connection, continuation: continuation)
                    })
                case .failed(let error):
                    continuation.finish(throwing: DockerSocketError.connectionFailed(error.localizedDescription))
                case .cancelled:
                    continuation.finish()
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private static func readEventsLoop(
        connection: NWConnection,
        continuation: AsyncThrowingStream<String, Error>.Continuation
    ) {
        let state = HTTPStreamState()
        let receiveNext: @Sendable () -> Void = {
            @Sendable func step() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, error in
                    if let error {
                        continuation.finish(throwing: error)
                        connection.cancel()
                        return
                    }

                    if let data, !data.isEmpty {
                        let body = state.extractBody(data)
                        if !body.isEmpty, let str = String(data: body, encoding: .utf8) {
                            for line in str.split(whereSeparator: \.isNewline) {
                                continuation.yield(String(line))
                            }
                        }
                    }

                    if isComplete || state.isChunkedFinished {
                        continuation.finish()
                        connection.cancel()
                    } else {
                        step()
                    }
                }
            }
            step()
        }
        receiveNext()
    }

    // MARK: - Container Exec & Archive

    /// Runs a non-interactive command inside a running container and returns its exit code and demultiplexed output.
    func execCommand(containerID: String, command: [String]) async throws -> (exitCode: Int, stdout: String, stderr: String) {
        let createPayload: [String: Any] = [
            "AttachStdout": true,
            "AttachStderr": true,
            "Tty": false,
            "Cmd": command
        ]
        let createBody = try JSONSerialization.data(withJSONObject: createPayload)
        let createData = try await request(
            method: "POST",
            path: "/containers/\(containerID)/exec",
            headers: ["Content-Type": "application/json"],
            body: createBody
        )
        guard let createJSON = try JSONSerialization.jsonObject(with: createData) as? [String: Any],
              let execID = createJSON["Id"] as? String else {
            throw DockerSocketError.invalidResponse
        }

        let startPayload: [String: Any] = [
            "Detach": false,
            "Tty": false
        ]
        let startBody = try JSONSerialization.data(withJSONObject: startPayload)
        let streamData = try await request(
            method: "POST",
            path: "/exec/\(execID)/start",
            headers: ["Content-Type": "application/json"],
            body: startBody
        )

        let (stdout, stderr) = Self.demultiplexExecOutput(streamData)

        let inspectData = try await request(method: "GET", path: "/exec/\(execID)/json")
        let inspectJSON = try JSONSerialization.jsonObject(with: inspectData) as? [String: Any]
        let exitCode = (inspectJSON?["ExitCode"] as? NSNumber)?.intValue ?? 0

        return (exitCode, stdout, stderr)
    }

    func getContainerArchive(id: String, path: String) async throws -> Data {
        let encoded = Self.encodeQueryValue(path)
        return try await request(method: "GET", path: "/containers/\(id)/archive?path=\(encoded)")
    }

    func putContainerArchive(id: String, destinationDir: String, tarData: Data) async throws {
        let encoded = Self.encodeQueryValue(destinationDir)
        _ = try await request(
            method: "PUT",
            path: "/containers/\(id)/archive?path=\(encoded)",
            headers: ["Content-Type": "application/x-tar"],
            body: tarData
        )
    }

    private static func encodeQueryValue(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func demultiplexExecOutput(_ data: Data) -> (stdout: String, stderr: String) {
        guard !data.isEmpty else { return ("", "") }

        // Check if Docker 8-byte multiplexed header is present
        if data.count >= 8,
           (data[data.startIndex] == 1 || data[data.startIndex] == 2),
           data[data.startIndex + 1] == 0,
           data[data.startIndex + 2] == 0,
           data[data.startIndex + 3] == 0 {
            var stdoutData = Data()
            var stderrData = Data()
            var offset = data.startIndex
            while offset + 8 <= data.endIndex {
                let streamByte = data[offset]
                let size = (Int(data[offset + 4]) << 24)
                    | (Int(data[offset + 5]) << 16)
                    | (Int(data[offset + 6]) << 8)
                    | Int(data[offset + 7])
                let payloadStart = offset + 8
                let payloadEnd = payloadStart + size
                guard payloadEnd <= data.endIndex else { break }
                let slice = data[payloadStart..<payloadEnd]
                if streamByte == 2 {
                    stderrData.append(slice)
                } else {
                    stdoutData.append(slice)
                }
                offset = payloadEnd
            }
            return (
                String(decoding: stdoutData, as: UTF8.self),
                String(decoding: stderrData, as: UTF8.self)
            )
        }

        return (String(decoding: data, as: UTF8.self), "")
    }

    // MARK: - Generic HTTP Request

    private func request(
        method: String,
        path: String,
        headers: [String: String] = [:],
        body: Data? = nil
    ) async throws -> Data {
        guard FileManager.default.fileExists(atPath: socketPath) else {
            throw DockerSocketError.socketNotFound(socketPath)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let connection = NWConnection(to: .unix(path: socketPath), using: .tcp)
            let queue = DispatchQueue(label: "com.colimastal.http.\(UUID().uuidString.prefix(6))")

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let bodyData = body ?? Data()
                    var headerLines = [
                        "\(method) \(path) HTTP/1.1",
                        "Host: localhost",
                        "Connection: close",
                        "Content-Length: \(bodyData.count)"
                    ]
                    for (key, value) in headers {
                        headerLines.append("\(key): \(value)")
                    }
                    var reqData = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
                    if !bodyData.isEmpty {
                        reqData.append(bodyData)
                    }
                    connection.send(content: reqData, completion: .contentProcessed { sendError in
                        if let sendError {
                            continuation.resume(throwing: sendError)
                            connection.cancel()
                            return
                        }
                        Self.readFullHTTPResponse(connection: connection, continuation: continuation)
                    })
                case .failed(let error):
                    continuation.resume(throwing: DockerSocketError.connectionFailed(error.localizedDescription))
                default:
                    break
                }
            }

            connection.start(queue: queue)
        }
    }

    private static func readFullHTTPResponse(
        connection: NWConnection,
        continuation: CheckedContinuation<Data, Error>
    ) {
        let state = HTTPStreamState()
        let receiveNext: @Sendable () -> Void = {
            @Sendable func step() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let error {
                        continuation.resume(throwing: error)
                        connection.cancel()
                        return
                    }

                    if let data {
                        state.rawBuffer.append(data)
                    }

                    if isComplete {
                        connection.cancel()
                        do {
                            let body = try Self.parseHTTPResponse(state.rawBuffer)
                            continuation.resume(returning: body)
                        } catch {
                            continuation.resume(throwing: error)
                        }
                    } else {
                        step()
                    }
                }
            }
            step()
        }
        receiveNext()
    }

    private static func parseHTTPResponse(_ raw: Data) throws -> Data {
        guard let sep = raw.range(of: Data("\r\n\r\n".utf8)) else {
            throw DockerSocketError.invalidResponse
        }

        let headerData = raw.subdata(in: raw.startIndex..<sep.lowerBound)
        let headerString = String(data: headerData, encoding: .ascii) ?? ""
        let headerLines = headerString.components(separatedBy: "\r\n")
        let statusLine = headerLines.first ?? ""
        let statusCode = statusLine.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 500

        var bodyData = raw.subdata(in: sep.upperBound..<raw.endIndex)
        if headerString.lowercased().contains("transfer-encoding: chunked") {
            var decoder = HTTPChunkedDecoder()
            bodyData = decoder.append(bodyData)
        }

        guard (200...299).contains(statusCode) else {
            let message = extractDockerErrorMessage(from: bodyData)
            throw DockerSocketError.httpError(statusCode: statusCode, message: message)
        }

        return bodyData
    }

    private static func extractDockerErrorMessage(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let msg = json["message"] as? String {
            return msg
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// Holds mutable per-connection stream state; safe as `@unchecked Sendable` because
/// `NWConnection` invokes all callbacks serially on its dedicated `DispatchQueue`.
private final class HTTPStreamState: @unchecked Sendable {
    var headerParsed = false
    var isChunked = false
    var rawBuffer = Data()
    var chunkDecoder = HTTPChunkedDecoder()
    var demuxer = DockerLogDemuxer()
    var pendingBatch: [LogLine] = []
    var flushWorkItem: DispatchWorkItem?

    private let maxBatchSize = 500

    var isChunkedFinished: Bool {
        isChunked && chunkDecoder.isFinished
    }

    func enqueue(
        _ lines: [LogLine],
        queue: DispatchQueue,
        continuation: AsyncThrowingStream<[LogLine], Error>.Continuation
    ) {
        pendingBatch.append(contentsOf: lines)
        if pendingBatch.count >= maxBatchSize {
            flushPending(to: continuation)
            return
        }
        guard flushWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.flushPending(to: continuation)
        }
        flushWorkItem = item
        queue.asyncAfter(deadline: .now() + .milliseconds(40), execute: item)
    }

    func flushPending(to continuation: AsyncThrowingStream<[LogLine], Error>.Continuation) {
        flushWorkItem?.cancel()
        flushWorkItem = nil
        guard !pendingBatch.isEmpty else { return }
        let batch = pendingBatch
        pendingBatch.removeAll(keepingCapacity: true)
        continuation.yield(batch)
    }

    func extractBody(_ data: Data) -> Data {
        if !headerParsed {
            rawBuffer.append(data)
            guard let sep = rawBuffer.range(of: Data("\r\n\r\n".utf8)) else {
                return Data()
            }
            let headerData = rawBuffer.subdata(in: rawBuffer.startIndex..<sep.lowerBound)
            let headerStr = String(data: headerData, encoding: .ascii) ?? ""
            isChunked = headerStr.lowercased().contains("transfer-encoding: chunked")
            headerParsed = true

            let remainder = rawBuffer.subdata(in: sep.upperBound..<rawBuffer.endIndex)
            rawBuffer.removeAll()
            guard !remainder.isEmpty else { return Data() }
            return isChunked ? chunkDecoder.append(remainder) : remainder
        }
        return isChunked ? chunkDecoder.append(data) : data
    }
}
