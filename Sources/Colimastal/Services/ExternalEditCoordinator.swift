import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class ExternalEditSession: Identifiable {
    let id: String
    let containerID: String
    let containerName: String
    let containerPath: String
    let localURL: URL
    let fileMode: Int
    let fileUID: Int
    let fileGID: Int
    var lastSyncedAt: Date?
    var syncCount: Int = 0
    var isSyncing: Bool = false
    var lastError: String?

    init(
        id: String,
        containerID: String,
        containerName: String,
        containerPath: String,
        localURL: URL,
        fileMode: Int,
        fileUID: Int,
        fileGID: Int
    ) {
        self.id = id
        self.containerID = containerID
        self.containerName = containerName
        self.containerPath = containerPath
        self.localURL = localURL
        self.fileMode = fileMode
        self.fileUID = fileUID
        self.fileGID = fileGID
    }

    var fileName: String {
        (containerPath as NSString).lastPathComponent
    }
}

/// Downloads container files to a local cache, opens them in an external macOS editor,
/// and watches for saves (including atomic-rename saves) to sync changes back to the container.
@MainActor
@Observable
final class ExternalEditCoordinator {
    static let shared = ExternalEditCoordinator()

    private(set) var sessions: [ExternalEditSession] = []

    private var watchers: [String: FileWatchHandle] = [:]
    private var lastSyncedData: [String: Data] = [:]
    private var debounceTasks: [String: Task<Void, Never>] = [:]
    private let fileService = ContainerFileService()

    private init() {}

    func sessions(for containerID: String) -> [ExternalEditSession] {
        sessions.filter { $0.containerID == containerID }
    }

    func openInExternalEditor(
        container: ContainerInfo,
        item: ContainerFileItem,
        socketPath: String,
        applicationURL: URL? = nil
    ) async throws {
        let sessionKey = "\(container.id):\(item.path)"

        let entry = try await fileService.downloadFile(
            containerID: container.id,
            path: item.path,
            socketPath: socketPath
        )

        let localURL = try localEditURL(containerShortID: container.shortID, containerPath: item.path)
        try FileManager.default.createDirectory(
            at: localURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try entry.data.write(to: localURL, options: .atomic)

        // Replace existing watcher if re-opening the same file
        stopSession(id: sessionKey, removeFile: false)

        let session = ExternalEditSession(
            id: sessionKey,
            containerID: container.id,
            containerName: container.displayName,
            containerPath: item.path,
            localURL: localURL,
            fileMode: entry.mode,
            fileUID: entry.uid,
            fileGID: entry.gid
        )
        sessions.append(session)
        lastSyncedData[sessionKey] = entry.data

        startWatching(session: session, socketPath: socketPath)

        if let applicationURL {
            let config = NSWorkspace.OpenConfiguration()
            try await NSWorkspace.shared.open([localURL], withApplicationAt: applicationURL, configuration: config)
        } else {
            NSWorkspace.shared.open(localURL)
        }
    }

    func stopSession(id: String, removeFile: Bool = true) {
        debounceTasks[id]?.cancel()
        debounceTasks.removeValue(forKey: id)
        watchers[id]?.cancel()
        watchers.removeValue(forKey: id)
        lastSyncedData.removeValue(forKey: id)
        if let idx = sessions.firstIndex(where: { $0.id == id }) {
            let url = sessions[idx].localURL
            sessions.remove(at: idx)
            if removeFile {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func stopAllSessions(for containerID: String) {
        let ids = sessions.filter { $0.containerID == containerID }.map(\.id)
        for id in ids {
            stopSession(id: id)
        }
    }

    private func localEditURL(containerShortID: String, containerPath: String) throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let baseDir = caches
            .appendingPathComponent("Colimastal", isDirectory: true)
            .appendingPathComponent("ExternalEdits", isDirectory: true)
            .appendingPathComponent(containerShortID, isDirectory: true)

        let trimmed = containerPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let relative = trimmed.isEmpty ? "file" : trimmed
        return baseDir.appendingPathComponent(relative, isDirectory: false)
    }

    private func startWatching(session: ExternalEditSession, socketPath: String) {
        let sessionID = session.id
        let localURL = session.localURL
        let handle = FileWatchHandle(url: localURL) { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleSync(sessionID: sessionID, socketPath: socketPath)
            }
        }
        watchers[sessionID] = handle
    }

    private func scheduleSync(sessionID: String, socketPath: String) {
        debounceTasks[sessionID]?.cancel()
        debounceTasks[sessionID] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            await self.syncToContainer(sessionID: sessionID, socketPath: socketPath)
        }
    }

    private func syncToContainer(sessionID: String, socketPath: String) async {
        guard let session = sessions.first(where: { $0.id == sessionID }) else { return }
        guard let newData = try? Data(contentsOf: session.localURL) else { return }
        guard newData != lastSyncedData[sessionID] else { return }

        session.isSyncing = true
        session.lastError = nil
        defer { session.isSyncing = false }

        let parentDir = ContainerFileService.parentDirectory(of: session.containerPath)
        let fileName = (session.containerPath as NSString).lastPathComponent

        do {
            try await fileService.uploadFile(
                containerID: session.containerID,
                destinationDir: parentDir,
                fileName: fileName,
                data: newData,
                mode: session.fileMode,
                uid: session.fileUID,
                gid: session.fileGID,
                socketPath: socketPath
            )
            lastSyncedData[sessionID] = newData
            session.syncCount += 1
            session.lastSyncedAt = Date()
        } catch {
            session.lastError = error.localizedDescription
        }
    }
}

/// Watches both the target file descriptor and its parent directory so atomic-save editors
/// (write temp file + rename) are detected reliably.
private final class FileWatchHandle: @unchecked Sendable {
    private let url: URL
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.colimastal.filewatch")
    private var fileSource: DispatchSourceFileSystemObject?
    private var dirSource: DispatchSourceFileSystemObject?

    init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.onChange = onChange
        armFileWatcher()
        armDirectoryWatcher()
    }

    func cancel() {
        fileSource?.cancel()
        fileSource = nil
        dirSource?.cancel()
        dirSource = nil
    }

    private func armFileWatcher() {
        fileSource?.cancel()
        fileSource = nil

        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            if flags.contains(.rename) || flags.contains(.delete) {
                // Re-arm on the replaced file after atomic rename
                self.queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.armFileWatcher()
                    self?.onChange()
                }
            } else {
                self.onChange()
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        source.resume()
        fileSource = source
    }

    private func armDirectoryWatcher() {
        let dirFD = open(url.deletingLastPathComponent().path, O_EVTONLY)
        guard dirFD >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: dirFD,
            eventMask: [.write],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if FileManager.default.fileExists(atPath: self.url.path) {
                self.armFileWatcher()
                self.onChange()
            }
        }
        source.setCancelHandler {
            close(dirFD)
        }
        source.resume()
        dirSource = source
    }

    deinit {
        cancel()
    }
}
