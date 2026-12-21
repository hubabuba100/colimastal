import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        List(selection: $state.sidebarSelection) {
            Label("Dashboard", systemImage: "square.grid.2x2")
                .tag(SidebarItem.dashboard)

            Section("Containers") {
                Label("All", systemImage: "shippingbox")
                    .badge(appState.containers.count)
                    .tag(SidebarItem.allContainers)

                Label("Running", systemImage: "play.circle")
                    .badge(appState.runningCount)
                    .tag(SidebarItem.runningContainers)

                Label("Stopped", systemImage: "stop.circle")
                    .badge(appState.stoppedCount)
                    .tag(SidebarItem.stoppedContainers)
            }

            Section("Compose") {
                if appState.composeStacks.isEmpty {
                    Text("No Compose stacks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.composeStacks) { stack in
                        Label {
                            Text(stack.name)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        } icon: {
                            Circle()
                                .fill(stackHealthColor(appState.stackHealth(for: stack)))
                                .frame(width: 8, height: 8)
                        }
                        .tag(SidebarItem.composeStack(stack.name))
                    }
                }
            }

            Section("Resources") {
                Label("Images", systemImage: "opticaldisc")
                    .badge(appState.images.count)
                    .tag(SidebarItem.images)

                Label("Volumes", systemImage: "externaldrive")
                    .badge(appState.volumes.count)
                    .tag(SidebarItem.volumes)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
    }

    private func stackHealthColor(_ health: StackHealth) -> Color {
        switch health {
        case .allRunning: return .green
        case .partial: return .orange
        case .stopped: return .red
        }
    }
}
