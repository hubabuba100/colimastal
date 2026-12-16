import Foundation
import Observation

/// Caches container log lines and per-container clear timestamps across view transitions.
@Observable
@MainActor
final class ContainerLogStore {
    let maxLines: Int
    private let maxCachedContainers: Int

    private var linesByContainer: [String: [LogLine]] = [:]
    @ObservationIgnored private var clearedSinceByContainer: [String: Int] = [:]
    @ObservationIgnored private var lastEventUnixTimeByContainer: [String: Int] = [:]
    @ObservationIgnored private var accessOrder: [String] = []

    init(maxLines: Int = 5_000, maxCachedContainers: Int = 10) {
        self.maxLines = maxLines
        self.maxCachedContainers = maxCachedContainers
    }

    func lines(for containerID: String) -> [LogLine] {
        linesByContainer[containerID] ?? []
    }

    func clearedSince(for containerID: String) -> Int? {
        clearedSinceByContainer[containerID]
    }

    /// Returns the Unix timestamp to pass as `since` when starting/resuming a stream,
    /// or `nil` when no prior logs or clear state exist for this container.
    func resumeSince(for containerID: String) -> Int? {
        switch (clearedSinceByContainer[containerID], lastEventUnixTimeByContainer[containerID]) {
        case let (cleared?, last?):
            return max(cleared, last)
        case let (cleared?, nil):
            return cleared
        case let (nil, last?):
            return last
        case (nil, nil):
            return nil
        }
    }

    func append(_ batch: [LogLine], for containerID: String, now: Date = Date()) {
        guard !batch.isEmpty else { return }
        touch(containerID)

        var current = linesByContainer[containerID] ?? []
        let toAppend = current.isEmpty
            ? batch
            : deduplicateLeadingOverlap(existing: current, incoming: batch)

        if !toAppend.isEmpty {
            current.append(contentsOf: toAppend)
            if current.count > maxLines {
                current.removeFirst(current.count - maxLines)
            }
            linesByContainer[containerID] = current
        }

        lastEventUnixTimeByContainer[containerID] = Int(now.timeIntervalSince1970)
    }

    func clear(containerID: String, now: Date = Date()) {
        touch(containerID)
        linesByContainer[containerID] = []
        let unixNow = Int(now.timeIntervalSince1970)
        clearedSinceByContainer[containerID] = unixNow
        lastEventUnixTimeByContainer[containerID] = unixNow
    }

    func resetAll() {
        linesByContainer.removeAll()
        clearedSinceByContainer.removeAll()
        lastEventUnixTimeByContainer.removeAll()
        accessOrder.removeAll()
    }

    private func touch(_ containerID: String) {
        if let idx = accessOrder.firstIndex(of: containerID) {
            accessOrder.remove(at: idx)
        }
        accessOrder.append(containerID)

        while accessOrder.count > maxCachedContainers {
            let evicted = accessOrder.removeFirst()
            linesByContainer.removeValue(forKey: evicted)
            lastEventUnixTimeByContainer.removeValue(forKey: evicted)
            // Keep clearedSinceByContainer so cleared history stays cleared if revisited.
        }
    }

    private func deduplicateLeadingOverlap(existing: [LogLine], incoming: [LogLine]) -> [LogLine] {
        let maxOverlap = min(existing.count, incoming.count, 50)
        guard maxOverlap > 0 else { return incoming }

        for overlap in stride(from: maxOverlap, through: 1, by: -1) {
            let existingSlice = existing[(existing.count - overlap)...]
            let incomingSlice = incoming[..<overlap]
            if zip(existingSlice, incomingSlice).allSatisfy({
                $0.timestamp == $1.timestamp && $0.message == $1.message && $0.stream == $1.stream
            }) {
                return Array(incoming.dropFirst(overlap))
            }
        }
        return incoming
    }
}
