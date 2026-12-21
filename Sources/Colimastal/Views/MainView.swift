import SwiftUI

struct MainView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        NavigationSplitView {
            SidebarView()
        } detail: {
            switch appState.sidebarSelection {
            case .dashboard:
                DashboardView()
            case .images:
                ImagesView()
            case .volumes:
                VolumesView()
            default:
                HSplitView {
                    ContainerListView()
                        .frame(minWidth: 240, idealWidth: 320, maxWidth: 440)

                    Group {
                        if let container = appState.selectedContainer {
                            ContainerDetailView(container: container)
                        } else {
                            ContentUnavailableView {
                                Label("Select a Container", systemImage: "shippingbox")
                            } description: {
                                Text("Choose a container to view live logs and controls.")
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(minWidth: 380, maxWidth: .infinity)
                }
            }
        }
        .searchable(text: $state.searchText, placement: .toolbar, prompt: "Filter")
        .overlay(alignment: .bottomTrailing) {
            if appState.sidebarSelection != .dashboard,
               appState.isActivityRunning || !appState.colimaLogs.isEmpty {
                ColimaLogPanel()
                    .frame(maxWidth: 480)
                    .padding(16)
            }
        }
        .alert("Error", isPresented: Binding(
            get: { appState.errorMessage != nil },
            set: { if !$0 { appState.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                appState.errorMessage = nil
            }
        } message: {
            Text(appState.errorMessage ?? "")
        }
        .onAppear {
            appState.startMonitoring()
        }
    }
}
