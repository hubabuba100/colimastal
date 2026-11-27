import SwiftUI

struct ContainerDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    let container: ContainerInfo

    var body: some View {
        VStack(spacing: 0) {
            headerView
            Divider()
            LiveLogsView(
                container: container,
                socketPath: appState.currentSocketPath
            )
        }
        .task(id: "\(container.id)-\(container.isRunning)") {
            while !Task.isCancelled && container.isRunning {
                await appState.refreshStats(for: container.id)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(container.displayName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text(container.image)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(container.shortID)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()

                let pending = appState.pendingContainerActions[container.id]

                ViewThatFits(in: .horizontal) {
                    actionButtons(pending: pending)
                        .labelStyle(.titleAndIcon)
                    actionButtons(pending: pending)
                        .labelStyle(.iconOnly)
                }
            }

            HStack(spacing: 14) {
                if let stats = appState.statsByContainerID[container.id], container.isRunning {
                    Label(String(format: "CPU %.1f%%", stats.cpuPercent), systemImage: "cpu")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Label(stats.memoryFormatted, systemImage: "memorychip")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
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
                                    .font(.caption.monospaced())
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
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
