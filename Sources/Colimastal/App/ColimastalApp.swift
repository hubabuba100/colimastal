import AppKit
import SwiftUI

@main
struct ColimastalApp: App {
    @State private var appState = AppState()

    init() {
        // Ensure SwiftPM-launched executable appears as a normal macOS foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("Colimastal", id: "main") {
            MainView()
                .environment(appState)
                .frame(minWidth: 920, minHeight: 580)
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1120, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Colima") {
                Button(appState.isDockerAvailable ? "Stop Colima" : "Start Colima") {
                    Task { await appState.toggleColima() }
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])

                Button("Restart Colima") {
                    Task { await appState.restartColima() }
                }
                .disabled(!appState.isDockerAvailable)

                Divider()

                Button("Refresh") {
                    Task { await appState.refreshAll() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(appState)
        } label: {
            Image(systemName: appState.isDockerAvailable ? "shippingbox.fill" : "shippingbox")
        }
        .menuBarExtraStyle(.window)
    }
}
