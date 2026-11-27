import Foundation

/// A single demultiplexed log line from a container's stdout or stderr stream.
struct LogLine: Identifiable, Hashable, Sendable {
    enum Stream: String, Sendable {
        case stdout
        case stderr
        case system
    }

    let id: UUID
    let timestamp: String?
    let message: String
    let stream: Stream

    init(id: UUID = UUID(), timestamp: String? = nil, message: String, stream: Stream) {
        self.id = id
        self.timestamp = timestamp
        self.message = message
        self.stream = stream
    }

    /// Parses an optional RFC3339 timestamp prefix emitted when `timestamps=true`.
    static func parse(rawLine: String, stream: Stream) -> LogLine {
        // Docker prepends RFC3339Nano timestamp followed by a space, e.g.
        // "2026-11-27T18:43:05.123456789Z Hello world"
        if let spaceIdx = rawLine.firstIndex(of: " "),
           rawLine[..<spaceIdx].contains("T"),
           rawLine[..<spaceIdx].hasSuffix("Z") {
            let ts = String(rawLine[..<spaceIdx])
            let msg = String(rawLine[rawLine.index(after: spaceIdx)...])
            return LogLine(timestamp: formatCompactTimestamp(ts), message: msg, stream: stream)
        }
        return LogLine(timestamp: nil, message: rawLine, stream: stream)
    }

    private static func formatCompactTimestamp(_ iso: String) -> String {
        // Extract HH:MM:SS from "YYYY-MM-DDTHH:MM:SS.nnnnnnnnnZ"
        guard let tIdx = iso.firstIndex(of: "T") else { return iso }
        let afterT = iso[iso.index(after: tIdx)...]
        let hhmmss = afterT.prefix(8)
        return String(hhmmss)
    }
}
