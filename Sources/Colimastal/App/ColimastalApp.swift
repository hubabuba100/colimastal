import AppKit
import SwiftUI

@main
struct ColimastalApp: App {
    @State private var appState = AppState()
    @Environment(\.openWindow) private var openWindow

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
            CommandGroup(replacing: .appInfo) {
                Button("About Colimastal") {
                    openWindow(id: "about")
                }
            }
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
            Image(nsImage: Self.isometricDeskMenuBarIcon())
        }
        .menuBarExtraStyle(.window)

        Window("About Colimastal", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
    }

    /// Loads `MenuBarIcon.svg` from the app bundle as a template `NSImage` (with system symbol fallback).
    private static func isometricDeskMenuBarIcon() -> NSImage {
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            return image
        }
        let symbolImage = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
        return symbolImage ?? NSImage()
    }
}
