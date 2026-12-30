import SwiftUI

private enum ResourceFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case inactive = "Inactive"

    var id: String { rawValue }
}

struct ImagesView: View {
    @Environment(AppState.self) private var appState
    @State private var filter: ResourceFilter = .all

    private var filteredImages: [DockerImageInfo] {
        let base: [DockerImageInfo]
        switch filter {
        case .all:
            base = appState.images
        case .inactive:
            base = appState.images.filter { !appState.isImageActive($0) }
        }

        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter {
            $0.primaryTag.localizedCaseInsensitiveContains(query)
                || $0.shortID.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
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
                ContentUnavailableView("Colima is Stopped", systemImage: "power.circle")
            } else if filteredImages.isEmpty {
                ContentUnavailableView(
                    filter == .inactive ? "No Inactive Images" : "No Images",
                    systemImage: "opticaldisc"
                )
            } else {
                List(filteredImages) { image in
                    let isActive = appState.isImageActive(image)
                    HStack(spacing: 10) {
                        Circle()
                            .fill(isActive ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(image.primaryTag)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text(image.shortID)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(image.sizeFormatted)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            Task { await appState.removeImage(image) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Images")
        .navigationSubtitle("\(filteredImages.count) images")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Filter", selection: $filter) {
                    ForEach(ResourceFilter.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await appState.pruneImages() }
                } label: {
                    Text("Prune Unused")
                        .padding(.horizontal, 8)
                }
                .disabled(!appState.isDockerAvailable || appState.isPerformingAction)
            }
        }
    }
}

struct VolumesView: View {
    @Environment(AppState.self) private var appState
    @State private var filter: ResourceFilter = .all

    private var filteredVolumes: [DockerVolumeInfo] {
        let base: [DockerVolumeInfo]
        switch filter {
        case .all:
            base = appState.volumes
        case .inactive:
            base = appState.volumes.filter { !appState.isVolumeActive($0) }
        }

        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return base }
        return base.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.driver.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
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
                ContentUnavailableView("Colima is Stopped", systemImage: "power.circle")
            } else if filteredVolumes.isEmpty {
                ContentUnavailableView(
                    filter == .inactive ? "No Inactive Volumes" : "No Volumes",
                    systemImage: "externaldrive"
                )
            } else {
                List(filteredVolumes) { volume in
                    let isActive = appState.isVolumeActive(volume)
                    HStack(spacing: 10) {
                        Circle()
                            .fill(isActive ? Color.green : Color.secondary.opacity(0.4))
                            .frame(width: 8, height: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(volume.name)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                            Text(volume.driver)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            Task { await appState.removeVolume(volume) }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Volumes")
        .navigationSubtitle("\(filteredVolumes.count) volumes")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Filter", selection: $filter) {
                    ForEach(ResourceFilter.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await appState.pruneVolumes() }
                } label: {
                    Text("Prune Unused")
                        .padding(.horizontal, 8)
                }
                .disabled(!appState.isDockerAvailable || appState.isPerformingAction)
            }
        }
    }
}
