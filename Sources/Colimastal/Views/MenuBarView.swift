import SwiftUI

struct MenuBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(appState.isDockerAvailable ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)
                Text("Colima (\(appState.selectedProfileName))")
                    .font(.headline)
                Spacer()
                Button(appState.isDockerAvailable ? "Stop" : "Start") {
                    Task { await appState.toggleColima() }
                }
                .controlSize(.small)
                .disabled(appState.isColimaTransitioning)
            }

            Divider()

            let running = appState.containers.filter(\.isRunning)
            if running.isEmpty {
                Text(appState.isDockerAvailable ? "No running containers" : "Colima is stopped")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                Text("Running Containers (\(running.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(running.prefix(8)) { container in
                    HStack {
                        Text(container.displayName)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            Task { await appState.stopContainer(container) }
                        } label: {
                            Image(systemName: "stop.circle")
                        }
                        .buttonStyle(.plain)
                        .help("Stop \(container.displayName)")
                    }
                }
            }

            Divider()

            HStack {
                Button("Open Colimastal") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(width: 260)
    }
}
