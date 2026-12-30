import SwiftUI

struct DashboardView: View {
    @Environment(AppState.self) private var appState

    private let columns = [
        GridItem(.adaptive(minimum: 180, maximum: 260), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                colimaCard

                if appState.isActivityRunning || !appState.colimaLogs.isEmpty {
                    ColimaLogPanel()
                }

                if appState.isInitialLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.regular)
                        Text("Connecting to Colima…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        metricCard(
                            title: "Containers",
                            value: "\(appState.runningCount)",
                            subtitle: "\(appState.containers.count) total · \(appState.stoppedCount) stopped",
                            systemImage: "shippingbox.fill",
                            tint: .green
                        ) {
                            appState.sidebarSelection = .allContainers
                        }

                        let healthyStacks = appState.composeStacks.filter {
                            appState.stackHealth(for: $0) == .allRunning
                        }.count
                        metricCard(
                            title: "Compose",
                            value: "\(appState.composeStacks.count)",
                            subtitle: "\(healthyStacks) fully running",
                            systemImage: "square.stack.3d.up.fill",
                            tint: .blue
                        ) {
                            if let first = appState.composeStacks.first {
                                appState.sidebarSelection = .composeStack(first.name)
                            }
                        }

                        metricCard(
                            title: "Images",
                            value: "\(appState.images.count)",
                            subtitle: "\(appState.totalImagesSizeFormatted) · \(appState.inactiveImagesCount) inactive",
                            systemImage: "opticaldisc",
                            tint: .purple
                        ) {
                            appState.sidebarSelection = .images
                        }

                        metricCard(
                            title: "Volumes",
                            value: "\(appState.volumes.count)",
                            subtitle: "\(appState.inactiveVolumesCount) inactive",
                            systemImage: "externaldrive.fill",
                            tint: .orange
                        ) {
                            appState.sidebarSelection = .volumes
                        }
                    }

                    runningContainersSection
                }
            }
            .padding(20)
        }
        .navigationTitle("Dashboard")
        .navigationSubtitle(
            appState.isInitialLoading
                ? "Connecting…"
                : (appState.isDockerAvailable ? "Colima Running" : "Colima Stopped")
        )
    }

    private var colimaCard: some View {
        let profile = appState.activeProfile
        let isRunning = profile?.isRunning ?? false
        let isConnecting = appState.isInitialLoading

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if isConnecting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Circle()
                        .fill(isRunning ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 9, height: 9)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Colima · \(profile?.name ?? appState.selectedProfileName)")
                        .font(.headline)
                    Text(isConnecting ? "Connecting to Colima…" : (isRunning ? "Running" : "Stopped"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        Task { await appState.toggleColima() }
                    } label: {
                        Label(isRunning ? "Stop" : "Start", systemImage: isRunning ? "stop.fill" : "play.fill")
                    }
                    .controlSize(.small)
                    .disabled(isConnecting || appState.isColimaTransitioning)

                    if isRunning {
                        Button {
                            Task { await appState.restartColima() }
                        } label: {
                            Label("Restart", systemImage: "arrow.clockwise")
                        }
                        .controlSize(.small)
                        .disabled(appState.isColimaTransitioning)
                    }
                }
            }

            if let profile {
                Divider()
                HStack(spacing: 20) {
                    specItem("CPUs", value: profile.cpus.map(String.init) ?? "—")
                    specItem("Memory", value: profile.memoryFormatted)
                    specItem("Disk", value: profile.diskFormatted)
                    specItem("Arch", value: profile.arch ?? "—")
                    specItem("Runtime", value: profile.runtime ?? "—")
                    if let address = profile.address, !address.isEmpty {
                        specItem("IP", value: address)
                    }
                }
            }
        }
        .padding(16)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func specItem(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.medium))
        }
    }

    private func metricCard(
        title: String,
        value: String,
        subtitle: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                Text(value)
                    .font(.title.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var runningContainersSection: some View {
        let running = appState.containers.filter(\.isRunning)

        return VStack(alignment: .leading, spacing: 10) {
            Text("Running Containers")
                .font(.headline)

            if !appState.isDockerAvailable {
                Text("Start Colima to see running containers.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if running.isEmpty {
                Text("No containers are currently running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(running) { container in
                        Button {
                            appState.sidebarSelection = .allContainers
                            appState.selectedContainerID = container.id
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                                Text(container.displayName)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Text(container.image)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Text(container.status)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .liquidGlass(in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
