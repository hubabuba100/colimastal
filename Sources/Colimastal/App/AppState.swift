import AppKit
import Foundation
import Observation

enum SidebarItem: Hashable, Sendable {
    case dashboard
    case allContainers
    case runningContainers
    case stoppedContainers
    case composeStack(String)
    case images
    case volumes
}

enum ContainerActionKind: Sendable {
    case starting
    case stopping
    case restarting
    case removing
}

enum ComposeActionKind: Sendable {
    case starting
    case stopping
    case restarting
    case removing
}

@Observable
@MainActor
final class AppState {
    // MARK: - Colima & Activity State
    var profiles: [ColimaProfile] = []
    var selectedProfileName: String = "default"
    var isColimaTransitioning = false
    var isComposeStarting = false
    var colimaActionTitle: String?
    var colimaLogs: [String] = []

    var isActivityRunning: Bool {
        isColimaTransitioning || isComposeStarting
    }

    // MARK: - Docker State
    var containers: [ContainerInfo] = []
    var composeStacks: [ComposeStack] = []
    var images: [DockerImageInfo] = []
    var volumes: [DockerVolumeInfo] = []
    var statsByContainerID: [String: ContainerStats] = [:]

    // MARK: - Navigation & UI State
    var sidebarSelection: SidebarItem? = .dashboard {
        didSet {
            guard sidebarSelection != oldValue else { return }
            if let selectedContainerID,
               !filteredContainers.contains(where: { $0.id == selectedContainerID }) {
                self.selectedContainerID = nil
            }
        }
    }
    var selectedContainerID: String?
    var searchText: String = ""
    var isLoading = false
    var hasCompletedInitialLoad = false
    var isPerformingAction = false

    var isInitialLoading: Bool {
        !hasCompletedInitialLoad
    }
    var pendingContainerActions: [String: ContainerActionKind] = [:]
    var pendingComposeActions: [String: ComposeActionKind] = [:]
    var errorMessage: String?
    var statusBanner: String?

    // MARK: - Services
    private let colimaService = ColimaService()
    private let composeService = ComposeService()
    let logStore = ContainerLogStore()
    private var eventStreamTask: Task<Void, Never>?
    private var pollingTask: Task<Void, Never>?

    var activeProfile: ColimaProfile? {
        profiles.first(where: { $0.name == selectedProfileName }) ?? profiles.first
    }

    var isDockerAvailable: Bool {
        if let profile = activeProfile {
            return profile.isRunning
        }
        return FileManager.default.fileExists(atPath: currentSocketPath)
    }

    var currentSocketPath: String {
        ColimaService.resolveDockerSocketPath(for: selectedProfileName)
    }

    private var dockerClient: DockerSocketClient {
        DockerSocketClient(socketPath: currentSocketPath)
    }

    // MARK: - Filtered Collections

    var runningCount: Int {
        containers.filter(\.isRunning).count
    }

    var stoppedCount: Int {
        containers.filter { !$0.isRunning }.count
    }

    var filteredContainers: [ContainerInfo] {
        let base: [ContainerInfo]
        switch sidebarSelection {
        case .allContainers, .none:
            base = containers
        case .runningContainers:
            base = containers.filter(\.isRunning)
        case .stoppedContainers:
            base = containers.filter { !$0.isRunning }
        case .composeStack(let projectName):
            base = containers.filter { $0.composeProject == projectName }
        case .dashboard, .images, .volumes:
            base = []
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }

        return base.filter { c in
            c.displayName.localizedCaseInsensitiveContains(query)
                || c.image.localizedCaseInsensitiveContains(query)
                || c.shortID.localizedCaseInsensitiveContains(query)
                || (c.composeService?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var selectedContainer: ContainerInfo? {
        guard let selectedContainerID else { return nil }
        return containers.first(where: { $0.id == selectedContainerID })
    }

    var selectedComposeStack: ComposeStack? {
        guard case .composeStack(let name) = sidebarSelection else { return nil }
        return composeStacks.first(where: { $0.name == name })
    }

    func stackHealth(for stack: ComposeStack) -> StackHealth {
        stack.health(matching: containers)
    }

    private var activeImageIDs: Set<String> {
        Set(containers.compactMap(\.imageID))
    }

    private var activeImageRefs: Set<String> {
        Set(containers.map(\.image))
    }

    func isImageActive(_ image: DockerImageInfo) -> Bool {
        if activeImageIDs.contains(image.id) { return true }
        if let tags = image.repoTags, tags.contains(where: { activeImageRefs.contains($0) }) {
            return true
        }
        return false
    }

    private var activeVolumeNames: Set<String> {
        Set(
            containers
                .flatMap { $0.mounts ?? [] }
                .filter { $0.type == "volume" }
                .compactMap(\.name)
        )
    }

    func isVolumeActive(_ volume: DockerVolumeInfo) -> Bool {
        activeVolumeNames.contains(volume.name)
    }

    var inactiveImagesCount: Int {
        images.filter { !isImageActive($0) }.count
    }

    var inactiveVolumesCount: Int {
        volumes.filter { !isVolumeActive($0) }.count
    }

    var totalImagesSizeFormatted: String {
        let total = images.reduce(Int64(0)) { $0 + $1.size }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    // MARK: - Lifecycle

    func startMonitoring() {
        guard pollingTask == nil else { return }
        Task { await refreshAll() }

        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { break }
                await self?.refreshAll(silent: true)
            }
        }
    }

    func stopMonitoring() {
        pollingTask?.cancel()
        pollingTask = nil
        eventStreamTask?.cancel()
        eventStreamTask = nil
    }

    func refreshAll(silent: Bool = false) async {
        if silent && isColimaTransitioning { return }
        if !silent { isLoading = true }
        defer {
            if !silent { isLoading = false }
            hasCompletedInitialLoad = true
        }

        do {
            let fetchedProfiles = try await colimaService.listProfiles()
            profiles = fetchedProfiles
            if !fetchedProfiles.contains(where: { $0.name == selectedProfileName }),
               let first = fetchedProfiles.first {
                selectedProfileName = first.name
            }
        } catch {
            if !silent && profiles.isEmpty {
                errorMessage = error.localizedDescription
            }
        }

        guard isDockerAvailable else {
            containers = []
            composeStacks = []
            images = []
            volumes = []
            eventStreamTask?.cancel()
            eventStreamTask = nil
            return
        }

        ensureEventStreamRunning()

        async let containersTask = fetchContainers(suppressTransientSocketError: true)
        async let stacksTask = fetchComposeStacks()
        async let imagesTask = fetchImages()
        async let volumesTask = fetchVolumes()

        _ = await (containersTask, stacksTask, imagesTask, volumesTask)
    }

    private func ensureEventStreamRunning() {
        guard eventStreamTask == nil else { return }
        let client = dockerClient
        eventStreamTask = Task { [weak self] in
            do {
                for try await _ in client.streamEvents() {
                    if Task.isCancelled { break }
                    await self?.fetchContainers(suppressTransientSocketError: true)
                    await self?.fetchComposeStacks()
                }
            } catch {
                // Stream ended or socket closed; polling will re-establish if available.
            }
            await MainActor.run {
                self?.eventStreamTask = nil
            }
        }
    }

    private func fetchContainers(suppressTransientSocketError: Bool = false) async {
        do {
            let list = try await dockerClient.listContainers(all: true)
            containers = list.sorted { lhs, rhs in
                if lhs.isRunning != rhs.isRunning {
                    return lhs.isRunning && !rhs.isRunning
                }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
            if let selectedContainerID, !containers.contains(where: { $0.id == selectedContainerID }) {
                self.selectedContainerID = nil
            }
        } catch {
            if suppressTransientSocketError,
               case DockerSocketError.socketNotFound = error {
                return
            }
            if suppressTransientSocketError,
               case DockerSocketError.connectionFailed = error {
                return
            }
            if errorMessage == nil {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func fetchComposeStacks() async {
        var merged: [String: ComposeStack] = [:]

        if let cliStacks = try? await composeService.listStacks() {
            for stack in cliStacks {
                merged[stack.name] = stack
            }
        }

        // Also infer any compose stacks from running/stopped container labels.
        let grouped = Dictionary(grouping: containers.compactMap { c -> (String, ContainerInfo)? in
            guard let project = c.composeProject else { return nil }
            return (project, c)
        }, by: \.0)

        for (project, items) in grouped where merged[project] == nil {
            let running = items.filter(\.1.isRunning).count
            let total = items.count
            let status = running > 0 ? "running(\(running)/\(total))" : "exited(\(total))"
            let configFiles = items.first?.1.composeConfigFiles ?? ""
            merged[project] = ComposeStack(name: project, status: status, configFiles: configFiles)
        }

        composeStacks = merged.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func fetchImages() async {
        if let list = try? await dockerClient.listImages() {
            images = list.sorted { $0.created > $1.created }
        }
    }

    private func fetchVolumes() async {
        if let list = try? await dockerClient.listVolumes() {
            volumes = list.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    func refreshStats(for containerID: String) async {
        guard let container = containers.first(where: { $0.id == containerID }),
              container.isRunning else {
            statsByContainerID.removeValue(forKey: containerID)
            return
        }
        if let stats = try? await dockerClient.fetchStats(containerID: containerID) {
            statsByContainerID[containerID] = stats
        }
    }

    // MARK: - Colima Actions

    func dismissColimaLogs() {
        guard !isActivityRunning else { return }
        colimaLogs.removeAll()
        colimaActionTitle = nil
    }

    func toggleColima() async {
        guard !isColimaTransitioning else { return }
        isColimaTransitioning = true
        colimaLogs.removeAll()
        defer { isColimaTransitioning = false }

        let logHandler: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor in
                self?.colimaLogs.append(line)
            }
        }

        do {
            if activeProfile?.isRunning == true {
                colimaActionTitle = "Stopping Colima (\(selectedProfileName))…"
                eventStreamTask?.cancel()
                eventStreamTask = nil
                try await colimaService.stop(profile: selectedProfileName, onLogLine: logHandler)
                colimaActionTitle = "Colima Stopped"
            } else {
                colimaActionTitle = "Starting Colima (\(selectedProfileName))…"
                try await colimaService.start(profile: selectedProfileName, onLogLine: logHandler)
                colimaLogs.append("Waiting for Docker daemon…")
                await waitForDockerSocket()
                colimaActionTitle = "Colima Running"
            }
            await refreshAll(silent: true)
        } catch {
            colimaActionTitle = "Colima Error"
            colimaLogs.append(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    func restartColima() async {
        guard !isColimaTransitioning else { return }
        isColimaTransitioning = true
        colimaLogs.removeAll()
        defer { isColimaTransitioning = false }

        let logHandler: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor in
                self?.colimaLogs.append(line)
            }
        }

        do {
            colimaActionTitle = "Restarting Colima (\(selectedProfileName))…"
            eventStreamTask?.cancel()
            eventStreamTask = nil
            try await colimaService.restart(profile: selectedProfileName, onLogLine: logHandler)
            colimaLogs.append("Waiting for Docker daemon…")
            await waitForDockerSocket()
            colimaActionTitle = "Colima Running"
            await refreshAll(silent: true)
        } catch {
            colimaActionTitle = "Colima Error"
            colimaLogs.append(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    private func waitForDockerSocket(timeoutSeconds: Int = 25) async {
        for _ in 0..<(timeoutSeconds * 2) {
            if Task.isCancelled { return }
            let path = currentSocketPath
            if FileManager.default.fileExists(atPath: path),
               (try? await DockerSocketClient(socketPath: path).listContainers(all: true)) != nil {
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    // MARK: - Container Actions

    func startContainer(_ container: ContainerInfo) async {
        await performContainerAction(.starting, for: container.id) {
            try await self.dockerClient.startContainer(id: container.id)
            await self.fetchContainers()
        }
    }

    func stopContainer(_ container: ContainerInfo) async {
        ExternalEditCoordinator.shared.stopAllSessions(for: container.id)
        await performContainerAction(.stopping, for: container.id) {
            try await self.dockerClient.stopContainer(id: container.id)
            await self.fetchContainers()
        }
    }

    func restartContainer(_ container: ContainerInfo) async {
        await performContainerAction(.restarting, for: container.id) {
            try await self.dockerClient.restartContainer(id: container.id)
            await self.fetchContainers()
        }
    }

    func removeContainer(_ container: ContainerInfo) async {
        ExternalEditCoordinator.shared.stopAllSessions(for: container.id)
        await performContainerAction(.removing, for: container.id) {
            try await self.dockerClient.removeContainer(id: container.id, force: true)
            if self.selectedContainerID == container.id {
                self.selectedContainerID = nil
            }
            await self.fetchContainers()
        }
    }

    private func performContainerAction(
        _ kind: ContainerActionKind,
        for containerID: String,
        _ work: @escaping () async throws -> Void
    ) async {
        pendingContainerActions[containerID] = kind
        defer { pendingContainerActions.removeValue(forKey: containerID) }
        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openShell(for container: ContainerInfo) {
        let safeID = container.id.filter { $0.isLetter || $0.isNumber }
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("colimastal-shell-\(container.shortID).command")

        let scriptContent = """
        #!/bin/sh
        export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
        rm -f "$0"
        exec docker exec -it \(safeID) /bin/sh -c 'command -v bash >/dev/null && exec bash || exec sh'
        """

        do {
            try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            NSWorkspace.shared.open(scriptURL)
        } catch {
            errorMessage = "Could not open Terminal: \(error.localizedDescription)"
        }
    }

    // MARK: - Compose Actions

    func composeUp(fileURL: URL) async {
        let standardized = fileURL.standardizedFileURL
        let folderName = fileURL.deletingLastPathComponent().lastPathComponent

        if let existing = composeStacks.first(where: {
            $0.primaryConfigFileURL?.standardizedFileURL == standardized
                || $0.name.caseInsensitiveCompare(folderName) == .orderedSame
        }) {
            errorMessage = "Compose stack \"\(existing.name)\" is already in the app."
            return
        }

        guard !isComposeStarting else { return }
        isComposeStarting = true
        colimaLogs.removeAll()
        colimaActionTitle = "Starting \(folderName)…"
        defer { isComposeStarting = false }

        let logHandler: @Sendable (String) -> Void = { [weak self] line in
            Task { @MainActor in
                self?.colimaLogs.append(line)
            }
        }

        do {
            try await composeService.up(configFile: fileURL, onOutputLine: logHandler)
            colimaActionTitle = "\(folderName) Ready"
            await refreshAll(silent: true)
            if let added = composeStacks.first(where: {
                $0.primaryConfigFileURL?.standardizedFileURL == standardized
                    || $0.name.caseInsensitiveCompare(folderName) == .orderedSame
            }) {
                sidebarSelection = .composeStack(added.name)
            }
        } catch {
            let friendly = Self.formatComposeError(error)
            colimaActionTitle = "Compose Failed"
            colimaLogs.append(friendly)
            errorMessage = friendly
        }
    }

    private static func formatComposeError(_ error: Error) -> String {
        let raw = error.localizedDescription
        if raw.localizedCaseInsensitiveContains("is already in use")
            || raw.localizedCaseInsensitiveContains("Conflict.") {
            return "A container from this Compose stack already exists or is already running."
        }
        let lines = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let lastLine = lines.last, lines.count > 2 {
            return lastLine
        }
        return raw
    }

    func composeStart(stack: ComposeStack) async {
        await performComposeAction(.starting, for: stack.name) {
            try await self.composeService.start(stack: stack)
            await self.refreshAll(silent: true)
        }
    }

    func composeStop(stack: ComposeStack) async {
        await performComposeAction(.stopping, for: stack.name) {
            try await self.composeService.stop(stack: stack)
            await self.refreshAll(silent: true)
        }
    }

    func composeDown(stack: ComposeStack) async {
        await performComposeAction(.removing, for: stack.name) {
            try await self.composeService.down(stack: stack)
            await self.refreshAll(silent: true)
        }
    }

    func composeRestart(stack: ComposeStack) async {
        await performComposeAction(.restarting, for: stack.name) {
            try await self.composeService.restart(stack: stack)
            await self.refreshAll(silent: true)
        }
    }

    private func performComposeAction(
        _ kind: ComposeActionKind,
        for stackName: String,
        _ work: @escaping () async throws -> Void
    ) async {
        pendingComposeActions[stackName] = kind
        defer { pendingComposeActions.removeValue(forKey: stackName) }
        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Images & Volumes Actions

    func removeImage(_ image: DockerImageInfo) async {
        await performAction {
            try await self.dockerClient.removeImage(id: image.id, force: true)
            await self.fetchImages()
        }
    }

    func pruneImages() async {
        await performAction(banner: "Pruning unused images…") {
            try await self.dockerClient.pruneImages()
            await self.fetchImages()
        }
    }

    func removeVolume(_ volume: DockerVolumeInfo) async {
        await performAction {
            try await self.dockerClient.removeVolume(name: volume.name, force: true)
            await self.fetchVolumes()
        }
    }

    func pruneVolumes() async {
        await performAction(banner: "Pruning unused volumes…") {
            try await self.dockerClient.pruneVolumes()
            await self.fetchVolumes()
        }
    }

    // MARK: - Helper

    private func performAction(banner: String? = nil, _ work: @escaping () async throws -> Void) async {
        isPerformingAction = true
        if let banner { statusBanner = banner }
        defer {
            isPerformingAction = false
            if banner != nil { statusBanner = nil }
        }
        do {
            try await work()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
