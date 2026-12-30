import SwiftUI

struct ContainerDetailView: View {
    enum DetailTab: String, CaseIterable {
        case logs = "Logs"
        case files = "Files"
    }

    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    let container: ContainerInfo
    @State private var selectedTab: DetailTab = .logs
    @State private var isWideHeader = true

    var body: some View {
        VStack(spacing: 0) {
            headerView
            Divider()
            switch selectedTab {
            case .logs:
                LiveLogsView(
                    container: container,
                    socketPath: appState.currentSocketPath
                )
            case .files:
                ContainerFilesView(
                    container: container,
                    socketPath: appState.currentSocketPath
                )
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= 600
        } action: { _, isWide in
            isWideHeader = isWide
        }
        .task(id: "\(container.id)-\(container.isRunning)") {
            while !Task.isCancelled && container.isRunning {
                await appState.refreshStats(for: container.id)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var headerView: some View {
        let pending = appState.pendingContainerActions[container.id]

        return Group {
            if isWideHeader {
                HStack(alignment: .center, spacing: 12) {
                    containerInfoGroup
                        .frame(maxWidth: .infinity, alignment: .leading)

                    tabPicker

                    actionButtons(pending: pending)
                        .labelStyle(.iconOnly)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    containerInfoGroup

                    HStack(spacing: 12) {
                        tabPicker
                        actionButtons(pending: pending)
                            .labelStyle(.iconOnly)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var containerInfoGroup: some View {
        VStack(alignment: .leading, spacing: 3) {
            containerTitle
            imageAndID
            if hasStatsOrPorts {
                statsAndPorts
            }
        }
    }

    private var containerTitle: some View {
        Text(container.displayName)
            .font(.title3.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var imageAndID: some View {
        HStack(spacing: 6) {
            Text(container.image)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text("·")
                .foregroundStyle(.tertiary)
            Text(container.shortID)
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .fixedSize()
        }
    }

    private var hasStatsOrPorts: Bool {
        (container.isRunning && appState.statsByContainerID[container.id] != nil)
            || !container.publicPorts.isEmpty
    }

    private var statsAndPorts: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                if let stats = appState.statsByContainerID[container.id], container.isRunning {
                    Label(String(format: "CPU %.1f%%", stats.cpuPercent), systemImage: "cpu")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Label(stats.memoryFormatted, systemImage: "memorychip")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                if !container.publicPorts.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(container.publicPorts) { port in
                            Button {
                                if let url = port.localhostURL {
                                    openURL(url)
                                }
                            } label: {
                                Label("localhost:\(String(port.publicPort ?? 0))", systemImage: "arrow.up.right.square")
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .buttonStyle(.link)
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }
        }
    }

    private var tabPicker: some View {
        Picker("View", selection: $selectedTab) {
            ForEach(DetailTab.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: isWideHeader ? 140 : 120)
    }

    @ViewBuilder
    private func actionButtons(pending: ContainerActionKind?) -> some View {
        HStack(spacing: 6) {
            if container.isRunning {
                Button {
                    Task { await appState.stopContainer(container) }
                } label: {
                    if pending == .stopping {
                        Label { Text("Stop") } icon: {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        Label("Stop", systemImage: "stop.fill")
                    }
                }
                .controlSize(.small)
                .help("Stop")

                Button {
                    Task { await appState.restartContainer(container) }
                } label: {
                    if pending == .restarting {
                        Label { Text("Restart") } icon: {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        Label("Restart", systemImage: "arrow.clockwise")
                    }
                }
                .controlSize(.small)
                .help("Restart")

                Button {
                    appState.openShell(for: container)
                } label: {
                    Label("Shell", systemImage: "terminal")
                }
                .controlSize(.small)
                .help("Open Shell")
            } else {
                Button {
                    Task { await appState.startContainer(container) }
                } label: {
                    if pending == .starting {
                        Label { Text("Start") } icon: {
                            ProgressView().controlSize(.small)
                        }
                    } else {
                        Label("Start", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Start")
            }

            Button(role: .destructive) {
                Task { await appState.removeContainer(container) }
            } label: {
                if pending == .removing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "trash")
                }
            }
            .controlSize(.small)
            .help("Remove Container")
        }
        .disabled(pending != nil || appState.isPerformingAction)
    }
}
