import SwiftUI
import UniformTypeIdentifiers

struct ContainerListView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var state = appState

        VStack(spacing: 0) {
            if let stack = appState.selectedComposeStack {
                composeStackHeader(stack)
                Divider()
            }

            if appState.isInitialLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Connecting to Colima…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !appState.isDockerAvailable {
                ContentUnavailableView {
                    Label("Colima is Stopped", systemImage: "power.circle")
                } description: {
                    Text("Start Colima to view and manage containers.")
                } actions: {
                    Button("Start Colima") {
                        Task { await appState.toggleColima() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.isColimaTransitioning)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if appState.filteredContainers.isEmpty {
                ContentUnavailableView {
                    Label("No Containers", systemImage: "shippingbox")
                } description: {
                    Text(appState.searchText.isEmpty
                         ? "No containers match the current view. Drop a compose.yml file here to start a stack."
                         : "No containers match \"\(appState.searchText)\".")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(appState.filteredContainers, selection: $state.selectedContainerID) { container in
                    ContainerRowView(container: container)
                        .tag(container.id)
                        .contextMenu {
                            containerContextMenu(for: container)
                        }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(navigationTitle)
        .navigationSubtitle(navigationSubtitle)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(6)
            }
        }
    }

    @ViewBuilder
    private func composeStackHeader(_ stack: ComposeStack) -> some View {
        let pending = appState.pendingComposeActions[stack.name]
        let health = appState.stackHealth(for: stack)

        HStack(spacing: 8) {
            Circle()
                .fill(stackHealthColor(health))
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(stack.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(containerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                Button {
                    Task { await appState.composeStart(stack: stack) }
                } label: {
                    toolbarActionLabel("Start", systemImage: "play.fill", isLoading: pending == .starting)
                }
                .help("Start Stack")

                Button {
                    Task { await appState.composeStop(stack: stack) }
                } label: {
                    toolbarActionLabel("Stop", systemImage: "stop.fill", isLoading: pending == .stopping)
                }
                .help("Stop Stack")

                Button {
                    Task { await appState.composeRestart(stack: stack) }
                } label: {
                    toolbarActionLabel("Restart", systemImage: "arrow.clockwise", isLoading: pending == .restarting)
                }
                .help("Restart Stack")

                Button {
                    Task { await appState.composeDown(stack: stack) }
                } label: {
                    toolbarActionLabel("Down", systemImage: "trash", isLoading: pending == .removing)
                }
                .help("Compose Down")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(pending != nil || appState.isPerformingAction)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func stackHealthColor(_ health: StackHealth) -> Color {
        switch health {
        case .allRunning: return .green
        case .partial: return .orange
        case .stopped: return .red
        }
    }

    @ViewBuilder
    private func toolbarActionLabel(_ title: String, systemImage: String, isLoading: Bool) -> some View {
        ZStack {
            Label(title, systemImage: systemImage)
                .opacity(isLoading ? 0 : 1)
            if isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var containerSubtitle: String {
        let count = appState.filteredContainers.count
        return count == 1 ? "1 container" : "\(count) containers"
    }

    private var navigationSubtitle: String {
        if case .composeStack = appState.sidebarSelection {
            return ""
        }
        return containerSubtitle
    }

    private var navigationTitle: String {
        switch appState.sidebarSelection {
        case .dashboard: return "Dashboard"
        case .allContainers, .none: return "All Containers"
        case .runningContainers: return "Running"
        case .stoppedContainers: return "Stopped"
        case .composeStack: return "Compose"
        case .images: return "Images"
        case .volumes: return "Volumes"
        }
    }

    @ViewBuilder
    private func containerContextMenu(for container: ContainerInfo) -> some View {
        if container.isRunning {
            Button("Stop") {
                Task { await appState.stopContainer(container) }
            }
            Button("Restart") {
                Task { await appState.restartContainer(container) }
            }
            Button("Open Shell") {
                appState.openShell(for: container)
            }
        } else {
            Button("Start") {
                Task { await appState.startContainer(container) }
            }
        }

        if let firstPort = container.publicPorts.first, let url = firstPort.localhostURL {
            Divider()
            Button("Open localhost:\(String(firstPort.publicPort ?? 0))") {
                openURL(url)
            }
        }

        Divider()
        Button("Remove", role: .destructive) {
            Task { await appState.removeContainer(container) }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil),
                  ["yml", "yaml"].contains(url.pathExtension.lowercased()) else {
                return
            }
            Task { @MainActor in
                await appState.composeUp(fileURL: url)
            }
        }
        return true
    }
}

private struct ContainerRowView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    let container: ContainerInfo

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(container.displayName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if case .composeStack = appState.sidebarSelection {
                        EmptyView()
                    } else if let project = container.composeProject {
                        Text(project)
                            .font(.caption2)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 100)
                    }
                }

                HStack(spacing: 6) {
                    Text(container.image)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)

                    Text(container.status)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 3)

            let pending = appState.pendingContainerActions[container.id]

            if !container.publicPorts.isEmpty || pending != nil || isHovering {
                VStack(alignment: .trailing, spacing: 2) {
                    if !container.publicPorts.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(container.publicPorts.prefix(2)) { port in
                                Button {
                                    if let url = port.localhostURL {
                                        openURL(url)
                                    }
                                } label: {
                                    Text(port.displayLabel)
                                        .font(.caption2.monospaced())
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }

                    if pending != nil || isHovering {
                        HStack(spacing: 6) {
                            if pending != nil {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Button {
                                    Task {
                                        if container.isRunning {
                                            await appState.stopContainer(container)
                                        } else {
                                            await appState.startContainer(container)
                                        }
                                    }
                                } label: {
                                    Image(systemName: container.isRunning ? "stop.fill" : "play.fill")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .help(container.isRunning ? "Stop" : "Start")

                                if container.isRunning {
                                    Button {
                                        appState.openShell(for: container)
                                    } label: {
                                        Image(systemName: "terminal")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Open Shell")
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(minHeight: 40)
        .padding(.vertical, 3)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    private var statusColor: Color {
        if container.isRunning { return .green }
        if container.isPaused { return .orange }
        return .secondary.opacity(0.4)
    }
}
